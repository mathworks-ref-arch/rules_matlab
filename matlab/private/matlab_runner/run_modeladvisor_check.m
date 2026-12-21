function run_modeladvisor_check(modelPath, checkIds, configFile, projectPath, observedPath, setupScript, modelDirs)
%run_modeladvisor_check - Run Model Advisor checks on a model under Bazel
%   run_modeladvisor_check(modelPath, checkIds) runs the Model Advisor checks named in
%   checkIds (a cell array of check-ID strings) against the model at modelPath. With
%   checkIds EMPTY and no configFile, EVERY check available for the model is run — the
%   list is enumerated at runtime via Simulink.ModelAdvisor/getCheckAll, since there is no
%   "run the default config" call: bare ModelAdvisor.run({model}) errors
%   CmdAPICheckIDListMissing.
%
%   run_modeladvisor_check(modelPath, checkIds, configFile) runs the checks in the Model
%   Advisor configuration file configFile instead
%   (ModelAdvisor.run(Systems,'Configuration',file)). configFile and a non-empty checkIds
%   are mutually exclusive (the rule also guards this at analysis time).
%
%   run_modeladvisor_check(modelPath, checkIds, configFile, projectPath) opens the MATLAB
%   project defined by the .prj at projectPath before loading the model, so a model in a
%   project resolves its data dictionaries, configuration sets and libraries. Pass
%   configFile as '' to skip it.
%
%   run_modeladvisor_check(..., projectPath, observedPath) additionally compares what this
%   run OBSERVED against the committed report at observedPath and fails the test when the
%   two disagree. Pass '' to skip the comparison.
%
%   run_modeladvisor_check(..., observedPath, setupScript) runs the rule-written `setup`
%   script setupScript in the base workspace after the project opens and before the
%   model loads. It runs from the runfiles root, where `$(location ...)` paths resolve,
%   and must leave the cache and code generation folders where this runner put them.
%
%   run_modeladvisor_check(..., setupScript, modelDirs) also adds modelDirs, folders
%   joined with ';', to the MATLAB path: those of the files in `data` found by name
%   (models, libraries, dictionaries, S-functions, scripts, MAT-files) outside the
%   model's own folder. Pass setupScript as '' to skip it.
%
%   THE OBSERVATION REPORT is the only mechanism here that can catch an under-declared
%   `data`. The verdict below goes red on a hard check FAILURE and on nothing else, so a
%   check that could not run because the file it needed was never staged is counted as
%   SKIPPED and the test stays GREEN. Every run records the status of every check it ran,
%   and comparing that against a committed copy turns "a check silently stopped running"
%   into a red test naming the check. Generate the report from an UNSANDBOXED run, where
%   every file in the source tree is reachable; verify it from a SANDBOXED one, where only
%   `data` is.
%
%   WHAT IS COMPARED is the per-check status list, the check selection, and the MATLAB
%   release. WHAT IS RECORDED BUT NOT COMPARED is the list of workspace files this run was
%   observed to load: it legitimately differs between platforms and releases, down to the
%   order alone, so it is here to be READ when writing `data`, not to be enforced.
%
%   This is the launcher -> MATLAB seam the simulink_modeladvisor_test rule drives (same
%   contract as the other runners: invoked in a hermetic action with one MATLAB statement
%   as argv[1]). The rule assembles, at wrapper runtime,
%       addpath('<runner_dir>'); run_modeladvisor_check('<model>', {'id1',..}, '<cfg>')
%   resolving modelPath (and configFile) from runfiles so they are reachable on either OS.
%
%   Verdict (kept stable so the Bazel side never changes):
%     * the gate is RED only on a hard check FAILURE (Status "Failed") — an actual
%       error. Warnings are REPORTED but do NOT fail the gate, and checks that did
%       not apply ("Not Run" / "Incomplete") are counted as SKIPPED;
%     * always print a one-line tally (passed / warning / skipped / error);
%     * write JUnit to XML_OUTPUT_FILE when set, with the ERROR count as failures;
%     * exit nonzero (via error()) iff there is at least one error, so the Bazel
%       test target goes red only then.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        modelPath
        checkIds
        configFile = ''
        projectPath = ''
        observedPath = ''
        setupScript = ''
        modelDirs = ''
    end

    % Use isfile, not `exist(...,'file') == 2`: for a Simulink model (.slx/.mdl)
    % exist returns 4 (a model on the path), not 2, so the == 2 form wrongly
    % rejects every real model. isfile is true for any existing file regardless
    % of how MATLAB classifies it.
    if ~isfile(modelPath)
        error('rules_matlab:simulink_modeladvisor_test:missingModel', ...
            'Model not found: %s', modelPath);
    end
    if ~iscell(checkIds)
        error('rules_matlab:simulink_modeladvisor_test:badChecks', ...
            'checkIds must be a cell array of check-ID strings.');
    end
    configFile = char(configFile);
    if ~isempty(configFile) && ~isempty(checkIds)
        error('rules_matlab:simulink_modeladvisor_test:configAndChecks', ...
            ['A Model Advisor configuration file and an explicit check_ids ' ...
             'list are mutually exclusive; set one, not both.']);
    end

    % Resolve inputs to ABSOLUTE paths before changing directory below: the
    % caller passes runfiles-root-relative paths (cwd = runfiles root at entry),
    % so a later cd would strand a relative modelDir on the path or a relative
    % configFile. abspath() anchors them to the entry cwd once, up front.
    modelPath = abspath(modelPath);
    if ~isempty(configFile)
        configFile = abspath(configFile);
    end
    observedPath = char(observedPath);
    if ~isempty(observedPath)
        observedPath = abspath(observedPath);
    end
    % The rule only ever passes its generated .m here, so anything else is an argument
    % that landed in the wrong slot.
    setupScript = char(setupScript);
    if ~isempty(setupScript)
        if ~endsWith(setupScript, '.m') || ~isfile(setupScript)
            error('rules_matlab:simulink_modeladvisor_test:badSetup', ...
                'The `setup` script must be an existing .m file: %s', setupScript);
        end
        setupScript = abspath(setupScript);
    end
    otherDirs = {};
    if ~isempty(modelDirs)
        otherDirs = cellfun(@abspath, strsplit(modelDirs, ';'), 'UniformOutput', false);
    end

    % The ENTRY directory is the runfiles root, and it is the anchor every observed
    % file is reported relative to. Captured before the cd below, because after it
    % `pwd` is a scratch dir under TMPDIR with no relationship to the staged tree.
    runfilesRoot = pwd;

    % The project, if there is one, comes FIRST: it puts the project's folders on
    % the MATLAB path and runs its startup code, which is how a model in a project
    % resolves its data dictionaries, configuration sets and libraries.
    if ~isempty(projectPath)
        openMatlabProject(abspath(projectPath));
    end

    % The folders of the other files in `data` that are found by name: a library or a
    % data dictionary in another package is found only with its folder on the path.
    % Before the model's own, which stays on top.
    if ~isempty(otherDirs)
        addpath(otherDirs{:});
    end

    [~, modelName, ~] = fileparts(modelPath);
    modelDir = fileparts(modelPath);
    if ~isempty(modelDir)
        addpath(modelDir);
    end

    % Contain Simulink's build/working output. TWO mechanisms are needed, because
    % neither one reaches what the other does.
    %
    % THE cd CONTAINS WHAT IS WRITTEN RELATIVE TO THE CURRENT DIRECTORY: Model
    % Advisor's HTML report, and — when no cache folder is configured — the slprj/
    % working dir (cache + ModelAdvisorData). Under Bazel sandboxing the entry cwd is
    % a throwaway dir, but on host execution (native Windows / an installed MATLAB)
    % cwd is the runfiles root, which maps back into the SOURCE TREE — so a run would
    % litter slprj/ into the user's repo. ReportPath only relocates the report, not
    % slprj, so instead cd into a per-run scratch dir under TMPDIR (the launcher sets
    % a short, per-action one), where both land and are discarded on exit. The model
    % is already on the path (addpath above), so it still loads from the scratch cwd.
    %
    % Simulink.fileGenControl CONTAINS WHAT A PROJECT REDIRECTS, which the cd cannot
    % touch. A MATLAB project carries its own "Simulink cache folder" and "code
    % generation folder" settings and APPLIES them when it opens, as paths INSIDE the
    % project; a relative-to-cwd default is then no longer in play, so with a `project`
    % set, cd'ing elsewhere moves nothing. That is not a tidiness problem: running
    % checks COMPILES the model (the full check list certainly does), which produces a
    % model-reference simulation target MEX and .slxc cache files — dozens of files,
    % written into the STAGED PROJECT TREE, every one of them an undeclared output
    % inside an input directory. So both folders are pinned here too, and this has to
    % run AFTER openMatlabProject above: in the other order the project's settings are
    % applied last and win.
    %
    % A SUBFOLDER of the scratch dir, not the scratch dir itself and never TMPDIR
    % itself: Simulink rejects a CacheFolder that CONTAINS the system temporary folder
    % ("System temporary folder ... is a subfolder of 'CacheFolder', which is not
    % supported"). 'createDir' is load-bearing for the same reason it is in
    % run_simulink_codegen.m — a CacheFolder that is configured but absent is a hard
    % error out of Simulink.fileGenControl, not a silent fallback to a default.
    tmpRoot = getenv('TMPDIR');
    if isempty(tmpRoot) || ~isfolder(tmpRoot)
        tmpRoot = tempdir;
    end
    % Read the folders BEFORE the cd and before the set below, because they are put
    % back on the way out and an unconfigured one reads back as the CURRENT directory:
    % taken after the cd, the value restored would be the scratch dir this runner is
    % itself about to delete.
    priorFolders = currentFileGenFolders();
    scratchDir = tempname(tmpRoot);
    mkdir(scratchDir);
    origDir = pwd;
    cd(scratchDir);
    cleanupDir = onCleanup(@() restoreDir(origDir, scratchDir, priorFolders));
    buildDir = fullfile(scratchDir, 'slcache');
    Simulink.fileGenControl('set', 'CacheFolder', buildDir, ...
        'CodeGenFolder', buildDir, 'createDir', true);

    % After the pin, so a setup that moves the folders fails by name; before the load,
    % so the model sees what it binds.
    if ~isempty(setupScript)
        runSetup(setupScript, runfilesRoot, currentFileGenFolders());
    end

    load_system(modelName);
    cleanup = onCleanup(@() closeSilently(modelName));

    % A load callback can move both folders, as a project can. Pin them again, keeping
    % the callback's folders on the path, where the model may expect its files.
    Simulink.fileGenControl('set', 'CacheFolder', buildDir, ...
        'CodeGenFolder', buildDir, 'keepPreviousPath', true, 'createDir', true);
    pinnedFolders = currentFileGenFolders();

    % Three ways to select what runs. The real API is ModelAdvisor.run(Systems,
    % CheckIDList) / ModelAdvisor.run(Systems,'Configuration',file), where Systems
    % is a CELL ARRAY of model names (char) and CheckIDList a cell array of
    % check-ID strings. Each returns a cell array of ModelAdvisor.SystemResult.
    % 'DisplayResults','None' keeps the console quiet — the tally below is the
    % report Bazel consumes.
    if ~isempty(configFile)
        if ~isfile(configFile)
            error('rules_matlab:simulink_modeladvisor_test:missingConfig', ...
                'Model Advisor configuration file not found: %s', configFile);
        end
        selectionKind = 'config';
        results = ModelAdvisor.run({modelName}, 'Configuration', configFile, ...
            'DisplayResults', 'None');
    else
        % Recorded BEFORE the getCheckAll below overwrites checkIds, because the
        % report has to distinguish "the two checks this target names" from "whatever
        % this install happens to ship" — a list that grows on a toolbox upgrade is a
        % legitimate reason for the report to need refreshing, and an explicit list
        % that changed is a reason to look at the BUILD file instead.
        if isempty(checkIds)
            selectionKind = 'all';
        else
            selectionKind = 'check_ids';
        end
        if isempty(checkIds)
            % Run EVERY available check: enumerate the model's full check list.
            % getCheckAll returns a cell array of char check IDs directly.
            mo = Simulink.ModelAdvisor.getModelAdvisor(modelName);
            checkIds = mo.getCheckAll();
            if isempty(checkIds)
                error('rules_matlab:simulink_modeladvisor_test:noChecksAvailable', ...
                    'No Model Advisor checks are available for %s.', modelName);
            end
        end
        results = ModelAdvisor.run({modelName}, checkIds, 'DisplayResults', 'None');
    end

    % A callback that runs while the checks compile the model, such as a referenced
    % model's load, is past the pin above. Warned, not failed: the results stand.
    warnIfFoldersMoved(pinnedFolders);

    [numErr, numWarn, numSkip, numPass, total, checks] = tallyResults(results);

    fprintf(['Model Advisor on %s: %d passed, %d warning(s), %d skipped, ' ...
             '%d error(s) across %d check(s).\n'], ...
        modelName, numPass, numWarn, numSkip, numErr, total);

    xmlOut = getenv('XML_OUTPUT_FILE');
    if ~isempty(xmlOut)
        try
            writeJUnit(xmlOut, modelName, total, numErr);
        catch reportErr
            warning('rules_matlab:simulink_modeladvisor_test:reportFailed', ...
                'Could not write JUnit report to %s: %s', xmlOut, ...
                getReport(reportErr, 'extended'));
        end
    end

    % The observation, assembled once and then used for both purposes: written out for
    % a human to read (or to become the next committed copy) and compared against the
    % committed copy when the target names one. Built AFTER the run and after the
    % JUnit write, so neither the report nor a failure to write it can affect the
    % verdict Bazel already has a file for.
    report = buildReport(modelName, selectionKind, checkIds, configFile, checks, ...
        struct('passed', numPass, 'warning', numWarn, 'skipped', numSkip, ...
               'error', numErr, 'total', total), ...
        observedInputs(runfilesRoot));
    writeReport(report);

    driftMsg = '';
    if ~isempty(observedPath)
        driftMsg = compareObserved(observedPath, report);
    end

    % Red on a hard check failure — unchanged — and now also on observation drift.
    % BOTH are reported in one message when both fired: a check that starts failing
    % is also a status change, so splitting them would send a caller round the loop
    % twice, once to fix the model and once to learn the report needs refreshing.
    if numErr > 0 || ~isempty(driftMsg)
        parts = {};
        if numErr > 0
            parts{end + 1} = sprintf('%d check(s) reported an error.', numErr);
        end
        if ~isempty(driftMsg)
            parts{end + 1} = driftMsg;
        end
        % The identifier stays `:errors` whenever a check failed, so anything already
        % matching on it keeps working; drift on its own gets its own identifier.
        if numErr > 0
            id = 'rules_matlab:simulink_modeladvisor_test:errors';
        else
            id = 'rules_matlab:simulink_modeladvisor_test:observedDrift';
        end
        error(id, 'Model Advisor on %s: %s', modelName, strjoin(parts, newline));
    end
end

function [numErr, numWarn, numSkip, numPass, total, records] = tallyResults(results)
% Count error/warn/skip/pass across the Model Advisor result objects, reading
% status defensively (each checked system carries a ModelAdvisor.SystemResult).
%
% RECORDS is the same information per check rather than summed: a struct array of
% `system`, `id` and `status`, sorted by key, for the observation report. It holds
% the BUCKET the status fell into ('passed' | 'warning' | 'failed' | 'skipped')
% rather than the raw word, so a release that respells "Not Run" does not read as
% drift while a check that stopped running still does. Those four buckets are also
% exactly what the verdict distinguishes, so the report can never disagree with it.
    numErr = 0; numWarn = 0; numSkip = 0; numPass = 0; total = 0;
    records = struct('system', {}, 'id', {}, 'status', {});
    if ~iscell(results)
        results = {results};
    end
    for k = 1:numel(results)
        checks = advisorChecks(results{k});
        systemName = advisorSystem(results{k}, k);
        for c = 1:numel(checks)
            if iscell(checks)
                item = checks{c};
            else
                item = checks(c);
            end
            total = total + 1;
            % Normalize the status word: lowercase, whitespace removed, so
            % "Not Run" -> "notrun", "Failed" -> "failed", etc.
            status = regexprep(lower(strtrim(advisorStatus(item))), '\s', '');
            switch status
                case {'pass', 'passed'}
                    numPass = numPass + 1;
                    bucket = 'passed';
                case {'warn', 'warning'}
                    numWarn = numWarn + 1;
                    bucket = 'warning';
                case {'fail', 'failed'}
                    numErr = numErr + 1;
                    bucket = 'failed';
                otherwise
                    % notrun, incomplete, not-applicable, or any status that is
                    % not pass/warn/fail: the check produced no blocking finding.
                    % Count as skipped (reported, never red) — the gate errors
                    % only on a hard failure.
                    numSkip = numSkip + 1;
                    bucket = 'skipped';
            end
            records(end + 1, 1) = struct( ...
                'system', systemName, ...
                'id', advisorCheckId(item, c), ...
                'status', bucket); %#ok<AGROW>
        end
    end

    % SORTED, for the same reason build_facts.m sorts its input list: this becomes
    % a committed file compared byte-for-byte, and the order ModelAdvisor.run reports
    % checks in is not something to depend on across platforms or releases.
    if ~isempty(records)
        [~, order] = sort(lower(strcat({records.system}, '::', {records.id})));
        records = records(order);
    end
end

function checks = advisorChecks(r)
% Each ModelAdvisor.SystemResult carries its per-check results under
% CheckResults (an array — or, in some releases, a cell — of
% ModelAdvisor.CheckResult). Older field spellings are probed defensively so the
% runner survives a release that renames it.
    if isprop(r, 'CheckResults') || isfield(r, 'CheckResults')
        checks = r.CheckResults;
    elseif isprop(r, 'CheckResultObjs') || isfield(r, 'CheckResultObjs')
        checks = r.CheckResultObjs;
    elseif isprop(r, 'checkResult') || isfield(r, 'checkResult')
        checks = r.checkResult;
    else
        checks = r;
    end
end

function status = advisorStatus(check)
% Normalize a single check's status to a word. R2026a's ModelAdvisor.CheckResult
% exposes Status as 'Passed' | 'Warning' | 'Failed' (also seen: 'Not Run' /
% 'Incomplete'); older spellings are probed too. Default 'unknown' so an
% unreadable status is counted as skipped, never as a spurious pass or error.
    status = 'unknown';
    for f = {'Status', 'status', 'Result', 'result'}
        name = f{1};
        if isprop(check, name) || (isstruct(check) && isfield(check, name))
            status = char(string(check.(name)));
            return;
        end
    end
end

function id = advisorCheckId(check, index)
% The check's ID, probed defensively across property spellings, then its title, then
% its position. Position is LAST because a positional key is order-dependent, and the
% report it ends up in is a committed file compared byte-for-byte — the least stable
% thing available is the least it should be keyed on.
    for f = {'CheckID', 'checkID', 'ID', 'id'}
        v = readText(check, f{1});
        if ~isempty(v)
            id = v;
            return;
        end
    end
    for f = {'Title', 'title'}
        v = readText(check, f{1});
        if ~isempty(v)
            id = v;
            return;
        end
    end
    id = sprintf('unidentified:%d', index);
end

function name = advisorSystem(result, index)
% Which system a result is for. One target checks one model, so this is normally the
% model name and constant. It is in the key anyway because ModelAdvisor.run takes a
% LIST of systems and a model with subsystems can come back with several results, in
% which the check IDs repeat and the system is the only thing separating them.
    for f = {'System', 'system'}
        v = readText(result, f{1});
        if ~isempty(v)
            name = v;
            return;
        end
    end
    name = sprintf('system:%d', index);
end

function v = readText(obj, name)
% OBJ.NAME as trimmed char when it exists and is a single string, else ''. One helper
% for both probes above, and it refuses a non-scalar rather than concatenating it into
% a key that would look plausible and be wrong.
    v = '';
    if ~(isprop(obj, name) || (isstruct(obj) && isfield(obj, name)))
        return;
    end
    raw = obj.(name);
    if ischar(raw) || (isstring(raw) && isscalar(raw))
        v = strtrim(char(raw));
    end
end

function report = buildReport(modelName, selectionKind, checkIds, configFile, checks, tally, inputs)
% The observation as one struct, ready for jsonencode.
%
% Assembled field by field rather than with struct(): struct() given a cell value
% builds a struct ARRAY, which is not what any of these fields mean.
    report = struct();
    report.schema = 1;
    report.model = modelName;
    report.release = ['R' version('-release')];
    report.selection = selectionKind;
    if strcmp(selectionKind, 'config')
        % The BASENAME, not the path: the path is a sandbox path, different on every
        % run and on every machine, so committing it would guarantee drift.
        [~, cn, ce] = fileparts(configFile);
        report.config = [cn ce];
    else
        % For an explicit list this is the BUILD file's list; for `all` it is whatever
        % getCheckAll enumerated, which is the more interesting of the two — a toolbox
        % upgrade that adds a check shows up here rather than as a mystery in `tally`.
        report.check_ids = reshape(sort(cellstr(checkIds)), 1, []);
    end
    report.tally = tally;
    % A STRUCT ARRAY here, cell-wrapped only at encode time. The in-memory report is
    % what compareObserved reads, and it should not have to know about a shape that
    % exists purely to make jsonencode emit a JSON array.
    report.checks = reshape(checks, 1, []);
    report.observed_inputs = reshape(inputs, 1, []);
end

function files = observedInputs(runfilesRoot)
% The workspace files MATLAB HAS LOADED, as paths relative to the staged tree.
%
% Recorded, never enforced — see THE OBSERVATION REPORT in the header. It answers the
% question `data` is written to satisfy: what did this run actually reach for?
%
% TWO COLLECTORS, merged, exactly as build_facts.m merges two for code generation
% and for the same reason: neither one is a superset of the other. `inmem` reports
% loaded FUNCTIONS, so it is the only thing that sees sl_customization.m or a custom
% check's callback — files no amount of analysing the model would ever name, because
% the check side of a run is not reachable from the model. It is also blind to .slx,
% .sldd and .mat, which is most of what a Model Advisor run reads, so the Simulink
% side is collected separately.
%
% NO BEFORE/AFTER DIFF. A -batch MATLAB starts empty, and everything it loads from the
% installation is filtered out below, so whatever is left under the staged tree was
% loaded by this run. A baseline snapshot would add an ordering dependency for nothing.
%
% Three filters, matching build_facts.m's capturedFiles: entries that are not paths (inmem
% names built-ins with no file behind them), the installation, and this ruleset's own
% runner directory. Anything resolving under neither root is dropped SILENTLY rather
% than raised — MATLAB loads plenty that has nothing to do with the model, and failing
% a test over its housekeeping would be indefensible.
    files = {};
    loaded = [inmemFiles(), simulinkFiles()];
    if isempty(loaded)
        return;
    end

    % ROOTS, most specific first, so the resulting path reads the way a `data` entry
    % is written: package-relative, with no runfiles machinery in it.
    %
    % The REPO DIRECTORIES INSIDE the runfiles root come first. A runfiles tree is
    % <root>/<apparent repo>/<package>/<file>, and the apparent repo name is not
    % something anyone writes in a BUILD file — it also changes when the module is
    % consumed under a different name, which would put a host-dependent string into a
    % committed file. Stripping it is what makes an observed path look like a label.
    %
    % Then the BARE runfiles root, for anything the loop above did not cover.
    %
    % Then the SOURCE TREE. Under `bazel test` on Linux, MATLAB resolves the runfiles
    % symlink and reports the file's source path — that still matches under the roots
    % above, by suffix. BUILD_WORKSPACE_DIRECTORY catches the interesting remainder: a
    % file that exists in the source tree but was never staged, which is the entry a
    % `data` list is missing.
    rfRoot = slashes(runfilesRoot);
    roots = {};
    entries = dir(rfRoot);
    for e = 1:numel(entries)
        if entries(e).isdir && ~any(strcmp(entries(e).name, {'.', '..'}))
            roots{end + 1} = [rfRoot '/' entries(e).name];   %#ok<AGROW>
        end
    end
    roots{end + 1} = rfRoot;
    ws = getenv('BUILD_WORKSPACE_DIRECTORY');
    if ~isempty(ws)
        roots{end + 1} = slashes(ws);
    end

    runnerDir = lower(slashes(fileparts(mfilename('fullpath'))));
    mlRoot = lower(slashes(matlabroot));
    for i = 1:numel(loaded)
        q = slashes(char(loaded{i}));
        if isempty(q) || ~contains(q, '/')
            continue;
        end
        lq = lower(q);
        if startsWith(lq, [mlRoot '/']) || startsWith(lq, [runnerDir '/'])
            continue;
        end
        for r = 1:numel(roots)
            rel = relativeTo(q, roots{r});
            if ~isempty(rel)
                files{end + 1} = rel;   %#ok<AGROW>
                break;
            end
        end
    end
    files = unique(files);   % also sorts: this list is read as a diff
end

function paths = inmemFiles()
% Every FUNCTION file MATLAB has loaded: .m, .p, .mlx, MEX. Also names built-ins with
% no file behind them, which the caller's filters drop.
    paths = {};
    try
        loaded = inmem('-completenames');
    catch
        % Losing a collector costs labels, never a verdict.
        return;
    end
    if isstring(loaded)
        paths = cellstr(loaded);
    elseif iscell(loaded)
        paths = loaded;
    end
    paths = reshape(paths, 1, []);
end

function paths = simulinkFiles()
% Every loaded block diagram and every open data dictionary, by file path.
%
% This is the half `inmem` cannot see, and for Model Advisor it is the important half:
% the model itself, every library and referenced model the load pulled in, and every
% .sldd behind them. A missing entry in `data` is much more likely to be one of these
% than a .m file.
%
% Loaded, not referenced: a library the model never resolved does not appear, which is
% the point — the list describes what this run reached for, not what it might have.
    paths = {};
    try
        handles = Simulink.allBlockDiagrams();
    catch
        handles = [];
    end
    for i = 1:numel(handles)
        try
            f = get_param(handles(i), 'FileName');
        catch
            continue;
        end
        if ischar(f) && ~isempty(f)
            paths{end + 1} = f;   %#ok<AGROW>
        end
    end
    try
        dicts = Simulink.data.dictionary.getOpenDictionaryPaths();
        if isstring(dicts)
            dicts = cellstr(dicts);
        end
        if iscell(dicts)
            paths = [paths, reshape(dicts, 1, [])];
        end
    catch
        % Older releases, or no dictionary support: nothing to add.
    end
    paths = reshape(paths, 1, []);
end

function rel = relativeTo(q, root)
% Q as a path relative to ROOT, or '' when it does not resolve there.
%
% NOT a prefix strip. On Linux MATLAB resolves the runfiles symlink and reports the
% file's SOURCE path, which is not under the runfiles root at all; on Windows the tree
% holds real copies and the path already is. So this looks for the longest trailing run
% of segments naming an existing file under ROOT — the same suffix on both lanes,
% because a runfiles tree mirrors the workspace layout. LONGEST FIRST, or a bare
% filename that also happens to exist at the root would win over the real one.
    rel = '';
    if isempty(root)
        return;
    end
    parts = strsplit(slashes(q), '/');
    for k = 2:numel(parts)
        candidate = strjoin(parts(k:end), '/');
        if isfile([root '/' candidate])
            rel = candidate;
            return;
        end
    end
end

function p = slashes(p)
% Forward slashes, no trailing separator, so a prefix test can safely append one.
    p = regexprep(strrep(char(p), '\', '/'), '/+$', '');
end

function writeReport(report)
% Write the observation where the caller can reach it. Two destinations, in order:
%
%   MATLAB_ADVISOR_OBSERVED_OUT   an absolute path the caller chose. An escape hatch
%       for a direct MATLAB invocation, and for a caller who would rather name the
%       destination than copy from the one below.
%   TEST_UNDECLARED_OUTPUTS_DIR   Bazel's own per-test artifact directory, set for
%       every `bazel test` AND for `bazel run` on a test target (which goes through
%       the same test wrapper). That is what makes this the primary route rather than
%       the env var: the file appears at a predictable path with nothing to configure,
%       so generating the first committed copy and refreshing a stale one are the same
%       one-line copy out of bazel-testlogs.
%
% Neither set means a direct invocation with no environment; that says so once and
% writes nothing. A failure to write is a WARNING, because the report is an aid and
% losing it must not turn an otherwise green run red.
    dest = getenv('MATLAB_ADVISOR_OBSERVED_OUT');
    if isempty(dest)
        outDir = getenv('TEST_UNDECLARED_OUTPUTS_DIR');
        if ~isempty(outDir)
            dest = fullfile(outDir, 'modeladvisor_observed.json');
        end
    end
    if isempty(dest)
        fprintf(['Model Advisor: no observation report written (neither ' ...
                 'MATLAB_ADVISOR_OBSERVED_OUT nor TEST_UNDECLARED_OUTPUTS_DIR ' ...
                 'is set).\n']);
        return;
    end
    try
        parent = fileparts(dest);
        if ~isempty(parent) && ~isfolder(parent)
            mkdir(parent);
        end
        fid = fopen(dest, 'w');
        if fid < 0
            error('rules_matlab:simulink_modeladvisor_test:openObserved', ...
                'Could not open %s for writing.', dest);
        end
        closer = onCleanup(@() fclose(fid));
        fprintf(fid, '%s\n', encodeReport(report));
        fprintf('Model Advisor: observation report written to %s\n', dest);
    catch err
        warning('rules_matlab:simulink_modeladvisor_test:observedWriteFailed', ...
            'Could not write the observation report to %s: %s', dest, ...
            getReport(err, 'extended'));
    end
end

function s = encodeReport(report)
% Pretty-printed where the release supports it: this becomes a committed file reviewed
% as a git diff, and one long line reviews as nothing.
%
% num2cell so `checks` always encodes as a JSON ARRAY. jsonencode turns a 1x1 struct
% into a bare object, so a target running ONE check would otherwise produce a
% differently shaped file from one running two.
    report.checks = num2cell(reshape(report.checks, 1, []));
    try
        s = jsonencode(report, 'PrettyPrint', true);
    catch
        s = jsonencode(report);
    end
end

function msg = compareObserved(observedPath, report)
% REPORT against the committed copy at observedPath: '' when they agree, a
% ready-to-print explanation when they do not.
%
% Returns a message rather than erroring so the caller can report a check failure and
% drift in one go.
%
% COMPARED: the release, the check selection, and every check's bucket.
% NOT COMPARED: the observed input list — see THE OBSERVATION REPORT in the header for
% why enforcing that would produce a gate that fails on a change of host.
    msg = '';
    if ~isfile(observedPath)
        msg = sprintf('the committed observation report is missing: %s\n%s', ...
            observedPath, refreshHint());
        return;
    end
    try
        committed = jsondecode(fileread(observedPath));
    catch err
        msg = sprintf(['the committed observation report could not be read: %s\n' ...
                       '  %s\n%s'], ...
                      observedPath, getReport(err, 'extended'), refreshHint());
        return;
    end

    diffs = {};

    % The release goes FIRST and is named specifically, because a release change
    % explains every difference under it and refreshing is the expected response
    % rather than a sign that anything is wrong.
    was = fieldText(committed, 'release');
    if ~isempty(was) && ~strcmp(was, report.release)
        diffs{end + 1} = sprintf(['  recorded under MATLAB %s, ran under %s (a ' ...
            'release change is expected to move check results)'], was, report.release);
    end

    was = fieldText(committed, 'selection');
    if ~isempty(was) && ~strcmp(was, report.selection)
        diffs{end + 1} = sprintf('  check selection: %s -> %s', was, report.selection);
    end

    [changed, starved] = checkDiffs(committed, report);
    diffs = [diffs, changed];

    if isempty(diffs)
        return;
    end

    % Capped for the same reason facts_gate.bzl caps its differing lines: past a
    % handful, the refreshed file and `git diff` are the better tool and this is a
    % symptom rather than a review.
    shown = diffs;
    extra = 0;
    if numel(shown) > 10
        extra = numel(shown) - 10;
        shown = shown(1:10);
    end

    lines = {sprintf(['the observation report differs from the committed copy ' ...
                      '(%s):'], observedPath)};
    lines = [lines, shown];
    if extra > 0
        lines{end + 1} = sprintf('  ... and %d more', extra);
    end
    if starved > 0
        lines{end + 1} = sprintf([ ...
            '%d check(s) stopped producing a finding. That is what an ' ...
            'under-declared `data` looks\nlike from here: the file a check needed ' ...
            'was never staged, Model Advisor could not\nrun it, and the verdict ' ...
            'counts it as skipped, which is why it takes this report\nrather than ' ...
            'the exit code to notice.'], starved);
    end
    lines{end + 1} = refreshHint();
    msg = strjoin(lines, newline);
end

function [changed, starved] = checkDiffs(committed, report)
% Per-check differences as printable lines, plus how many checks STOPPED producing a
% finding — the signature of a starved run, and the reason this comparison exists.
    changed = {};
    starved = 0;
    if ~isfield(committed, 'checks')
        return;
    end
    wasMap = checkMap(committed.checks);
    nowMap = checkMap(report.checks);
    allKeys = unique([keys(wasMap), keys(nowMap)]);
    for i = 1:numel(allKeys)
        k = allKeys{i};
        if ~isKey(nowMap, k)
            changed{end + 1} = sprintf(['  %s: %s -> absent (the check did not ' ...
                'run at all)'], k, wasMap(k));   %#ok<AGROW>
            starved = starved + 1;
        elseif ~isKey(wasMap, k)
            changed{end + 1} = sprintf('  %s: absent -> %s (a new check)', ...
                k, nowMap(k));   %#ok<AGROW>
        elseif ~strcmp(wasMap(k), nowMap(k))
            changed{end + 1} = sprintf('  %s: %s -> %s', ...
                k, wasMap(k), nowMap(k));   %#ok<AGROW>
            if strcmp(nowMap(k), 'skipped')
                starved = starved + 1;
            end
        end
    end
end

function m = checkMap(checks)
% `system::id` -> bucket. Tolerates every shape jsondecode hands back: an Nx1 struct
% array for several checks, a SCALAR struct for exactly one, and [] for none.
%
% A CELL of structs is accepted too, and not for symmetry: an unexpected shape here
% returns an EMPTY map, which reads as "every check disappeared" and produces a
% confident, completely wrong failure. Observed once, from the JSON-array wrapper
% leaking out of encodeReport. Cheap to tolerate, expensive to debug.
    m = containers.Map('KeyType', 'char', 'ValueType', 'char');
    if iscell(checks) && ~isempty(checks)
        checks = [checks{:}];
    end
    if isempty(checks) || ~isstruct(checks)
        return;
    end
    for i = 1:numel(checks)
        m(sprintf('%s::%s', charOf(checks(i), 'system'), ...
                  charOf(checks(i), 'id'))) = charOf(checks(i), 'status');
    end
end

function v = charOf(s, name)
    v = '';
    if isfield(s, name)
        raw = s.(name);
        if ischar(raw) || (isstring(raw) && isscalar(raw))
            v = char(raw);
        end
    end
end

function v = fieldText(s, name)
    v = '';
    if isstruct(s) && isfield(s, name)
        raw = s.(name);
        if ischar(raw) || (isstring(raw) && isscalar(raw))
            v = char(raw);
        end
    end
end

function s = refreshHint()
% What to actually do about a difference.
%
% One route, deliberately: this run already wrote its own report, so refreshing is a
% copy rather than a regeneration. `bazel run` on the target writes the same file to
% the same place, which is how the FIRST copy gets made and how to refresh one without
% first making the test fail.
    s = sprintf([ ...
        'If the change is expected, copy the report this run just wrote over the\n' ...
        'committed one:\n' ...
        '    bazel-testlogs/<package>/<target>/test.outputs/' ...
        'modeladvisor_observed.json\n' ...
        '`bazel run` on this target writes the same file to the same place, so a\n' ...
        'refresh does not need a failing test first. Regenerate it UNSANDBOXED to\n' ...
        'record what the run can reach when nothing is withheld.']);
end

function writeJUnit(xmlOut, modelName, total, failures)
    fid = fopen(xmlOut, 'w');
    if fid < 0
        error('rules_matlab:simulink_modeladvisor_test:openReport', ...
            'Could not open %s for writing.', xmlOut);
    end
    closer = onCleanup(@() fclose(fid));
    fprintf(fid, '<testsuites><testsuite name="%s" tests="%d" failures="%d">', ...
        modelName, max(total, 1), failures);
    fprintf(fid, '<testcase name="modeladvisor"/></testsuite></testsuites>\n');
end

function p = abspath(p)
% Resolve a possibly-relative path to absolute against the current directory,
% without requiring the target to exist yet. (isfile/dir checks upstream already
% validate existence where needed.)
    p = char(p);
    if isempty(p)
        return;
    end
    % A drive-letter (C:\), UNC (\\), or leading-slash path is already absolute;
    % anything else is relative to the current working directory.
    isAbs = ~isempty(regexp(p, '^([A-Za-z]:[\\/]|[\\/]{2}|[\\/])', 'once'));
    if ~isAbs
        p = fullfile(pwd, p);
    end
end

function folders = currentFileGenFolders()
% The configured cache and code generation folders, as a struct with those two field
% names, or an EMPTY struct when they cannot be read. Used to put them back and to
% notice a move, so an unreadable setting means doing neither rather than a failure.
    folders = struct();
    try
        folders.CacheFolder = Simulink.fileGenControl('get', 'CacheFolder');
        folders.CodeGenFolder = Simulink.fileGenControl('get', 'CodeGenFolder');
    catch
        folders = struct();
    end
end

function warnIfFoldersMoved(pinned)
% Warn when a callback the run executed changed a folder pinned before it started.
    if ~isfield(pinned, 'CacheFolder')
        return;
    end
    after = currentFileGenFolders();
    if ~isfield(after, 'CacheFolder')
        return;
    end
    moved = {};
    for name = {'CacheFolder', 'CodeGenFolder'}
        if ~strcmp(after.(name{1}), pinned.(name{1}))
            moved{end + 1} = sprintf('  %s %s (was %s)', ...
                name{1}, after.(name{1}), pinned.(name{1})); %#ok<AGROW>
        end
    end
    if ~isempty(moved)
        warning('rules_matlab:simulink_modeladvisor_test:foldersMoved', ...
            ['A model callback changed Simulink''s folders during the checks:\n%s\n' ...
             'Whatever was built after the change went to the new folder.'], ...
            strjoin(moved, newline));
    end
end

function runSetup(setupScript, runfilesRoot, pinned)
% Run the rule-written `setup` script, then check it left the pinned folders alone.
%
% evalin('base', ...) rather than run() or feval(): a script's assignments land in the
% workspace it is invoked from, and run() would also cd into the script's folder.
%
% From the RUNFILES ROOT, not the scratch dir: `$(location ...)` expands to a path
% relative to it. The scratch dir is restored afterwards.

    [setupDir, setupName] = fileparts(setupScript);

    here = pwd;
    restoreCwd = onCleanup(@() cd(here)); %#ok<NASGU>
    cd(runfilesRoot);

    if ~isempty(setupDir)
        addpath(setupDir);
    end

    % Cleared first so what comes back belongs to this setup. Reprinted under a banner
    % because a warning does not fail the run.
    lastwarn('');
    try
        evalin('base', setupName);
    catch ME
        error('rules_matlab:simulink_modeladvisor_test:setupFailed', ...
            ['The `setup` script "%s" failed:\n  %s\n' ...
             'It runs before the model loads, so no check ran.'], ...
            setupScript, getReport(ME, 'extended'));
    end
    warnMsg = lastwarn();
    if ~isempty(warnMsg)
        fprintf('### `setup` ("%s") warned: %s\n', setupScript, warnMsg);
    end

    % Checked, though the pin after load_system would undo it: the rule owns these
    % folders, so a setup that moves them fails by name instead of being overridden.
    if ~isfield(pinned, 'CacheFolder')
        return;
    end
    after = currentFileGenFolders();
    if ~isfield(after, 'CacheFolder')
        return;
    end
    for name = {'CacheFolder', 'CodeGenFolder'}
        if ~strcmp(after.(name{1}), pinned.(name{1}))
            error('rules_matlab:simulink_modeladvisor_test:setupMovedFolders', ...
                ['The `setup` script "%s" changed the Simulink %s to\n  %s\n' ...
                 'but this run must write to\n  %s\n' ...
                 'Remove that Simulink.fileGenControl call: the rule owns it.'], ...
                setupScript, name{1}, after.(name{1}), pinned.(name{1}));
        end
    end
end

function restoreDir(origDir, scratchDir, priorFolders)
% Return to the entry directory, point Simulink's cache and code generation folders back
% where they were, and best-effort remove the scratch tree.
%
% ORDER MATTERS TWICE. Leave scratchDir before deleting it (a cwd cannot be removed on
% Windows), and stop pointing Simulink at it before it goes away: a session whose
% CacheFolder does not exist hard-errors on its NEXT Simulink call ("Simulation cache
% folder ... does not exist"). Under `bazel test` that is invisible because MATLAB exits
% here, but this runner is also callable directly in a desktop session, where it would
% leave the session broken with no clue as to why.
    try
        cd(origDir);
    catch
        % best-effort
    end
    try
        if isfield(priorFolders, 'CacheFolder')
            % 'createDir' again, for the same reason as at the call site: the folder a
            % project configured is normally inside the project and still there, but a
            % restore must not be the thing that raises.
            Simulink.fileGenControl('set', ...
                'CacheFolder', priorFolders.CacheFolder, ...
                'CodeGenFolder', priorFolders.CodeGenFolder, ...
                'createDir', true);
        end
    catch
        % best-effort; nothing downstream of here depends on the old value
    end
    try
        if isfolder(scratchDir)
            rmdir(scratchDir, 's');
        end
    catch
        % best-effort; under Bazel the enclosing sandbox/TMPDIR is discarded anyway
    end
end

function closeSilently(modelName)
    try
        close_system(modelName, 0);
    catch
        % best-effort; the action's sandbox is discarded regardless
    end
end
