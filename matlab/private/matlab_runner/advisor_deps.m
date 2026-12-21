function advisor_deps(modelRel, workspaceRoot, outRel, symbol, label, projectRel, ...
                      depth, configRel, checkIds)
%advisor_deps - Write what a Model Advisor run reads as a loadable Starlark list
%   advisor_deps(modelRel, workspaceRoot, outRel, SYMBOL, LABEL) runs Model Advisor over
%   the model at workspaceRoot/modelRel and writes workspaceRoot/outRel as a Starlark
%   module assigning SYMBOL a sorted list of labels, ready to be reviewed into a
%   `simulink_modeladvisor_test`'s `data`. LABEL is the Bazel label of the target that
%   produced it, named in the emitted header as the way to regenerate.
%
%   advisor_deps(..., LABEL, projectRel, DEPTH, configRel, checkIds) opens the project at
%   workspaceRoot/projectRel first, and selects what runs the same three ways
%   simulink_modeladvisor_test does: a configuration file at workspaceRoot/configRel, an
%   explicit checkIds cell array, or — with neither — every check the install offers.
%   DEPTH is 'run', the only rung this mode has.
%
%   IT IS A MODE OF ITS OWN even though model_deps takes a model too, because Model
%   Advisor reads a side of the workspace nothing else touches: `sl_customization.m`,
%   which registers custom checks, and the callback of every custom check it registers.
%   Those files are not reachable FROM the model, so no analysis of the model at any depth
%   names them. Only running the checks does.
%
%   ONE RUNG. There is no `static` here: a static closure of the model would omit exactly
%   the files this mode exists to find. `depth = "static"` on one of these targets fails
%   with that explanation rather than a bare invalid-value message.
%
%   THE SELECTION MUST MATCH THE TEST TARGET'S. A check's callback loads when that check
%   runs and not otherwise, so a list produced from four checks covers four checks' files.
%   Point this at the same `config` — or the same `check_ids` — as the
%   simulink_modeladvisor_test it feeds, or the `data` will be short.
%
%   ONLY SIMULINK IS PREFLIGHTED. Whether the checks a target names are available is a
%   question about check IDs, not about a license: Model Advisor answers it precisely with
%   "The following Check IDs are invalid", and a check ID is install-specific in a way a
%   product name is not. Preflighting Simulink Check would refuse targets that would have
%   run, and still not catch a target naming an ID that install does not have.
%
%   THE RUN WRITES, so it happens in a scratch directory under TMPDIR that depsCommon
%   owns: Model Advisor puts an `slprj/` AND its HTML report in the current directory,
%   which here is a folder in the user's working copy. run_modeladvisor_check.m does the
%   same.
%
%   A WARNING OR A FAILING CHECK IS NOT A FAILED ANALYSIS. This asks what the run READ,
%   not what it concluded; only a run that could not execute at all is an error.
%
%   THE `observed` REPORT CORRECTS THIS LIST. A simulink_modeladvisor_test with an
%   `observed` attribute records the workspace files its run actually read and compares
%   them on every run, so this is the bootstrap and `observed` is the standing guard.
%
%   IT RUNS AGAINST THE SOURCE TREE, not a build sandbox: the files it is looking for are
%   by definition the ones nobody has declared yet, so nothing stages them where a build
%   action could see them. That is why this is a `bazel run` helper and not a build rule,
%   and why whoever runs it reads `git status` as well as the emitted file — opening a
%   project here runs its startup code in the user's working copy.
%
%   advisor_deps('--selftest') asserts this file's own local helpers and returns, touching
%   no model, running no check and needing no license: it returns before the preflight.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        modelRel
        workspaceRoot = ''
        outRel = ''
        symbol = ''
        label = ''
        projectRel = ''
        depth = 'run'
        configRel = ''
        checkIds = {}
    end
    % Every argument after the first has a default only so that `--selftest` can come
    % alone; a real call still needs the first five.
    if nargin == 1 && ischar(modelRel) && strcmp(modelRel, '--selftest')
        selfTest();
        return;
    end
    narginchk(5, 9);
    % An empty value means the default too.
    if isempty(depth)
        depth = 'run';
    end
    depth = validateDepth(depth, label);
    configRel = char(configRel);
    checkIds = normalizeCheckIds(checkIds);
    if ~isempty(configRel) && ~isempty(checkIds)
        % Also refused in deps.bzl, at analysis time. Both, because the two have different
        % callers: the rule catches a BUILD file, this catches a hand-run — and silently
        % preferring one over the other would emit a list for a selection nobody asked for.
        error('rules_matlab:advisorDeps:configAndCheckIds', ...
            ['%s: config and check_ids are mutually exclusive - a configuration file ' ...
             'already names the checks it runs.'], label);
    end

    % Simulink and nothing else - see the note above. The probe is a package-qualified
    % CLASS name, which `exist` does resolve; a package-qualified FUNCTION name such as
    % `ModelAdvisor.run` would not, and would report Simulink missing everywhere.
    depsCommon.requireProduct(label, depth, 'Simulink', 'Simulink', ...
        'Simulink.ModelAdvisor', '');

    root = depsCommon.resolveRoot(workspaceRoot);
    modelAbs = [root '/' depsCommon.slashes(modelRel)];
    if ~isfile(modelAbs)
        error('rules_matlab:advisorDeps:noModel', ...
            'No model to check at "%s".', modelAbs);
    end
    [modelDir, modelName] = fileparts(modelAbs);

    configAbs = '';
    if ~isempty(configRel)
        configAbs = [root '/' depsCommon.slashes(configRel)];
        if ~isfile(configAbs)
            error('rules_matlab:advisorDeps:noConfig', ...
                'No Model Advisor configuration file at "%s".', configAbs);
        end
    end

    % Resolved while ROOT is still the anchor, because projectRel arrives
    % workspace-relative exactly as modelRel does. Opened before anything is loaded: a
    % project puts its folders on the MATLAB path and runs its startup code, which is how a
    % model in a project finds its dictionaries and libraries — and, for this mode
    % especially, how an `sl_customization.m` in the project gets registered at all.
    projectAbs = '';
    if ~isempty(projectRel)
        projectAbs = [root '/' depsCommon.slashes(projectRel)];
        if ~isfile(projectAbs)
            error('rules_matlab:advisorDeps:noProject', ...
                'No project file at "%s".', projectAbs);
        end
        openMatlabProject(projectAbs);
    end

    % The model's folder on the path but NOT the current directory, which is how
    % run_modeladvisor_check.m arranges the same run: the rung below moves to a scratch
    % directory, and the addpath is what keeps the model loadable from there.
    addpath(modelDir);

    [files, selectionKind, ran] = advisorRung(modelAbs, modelName, configAbs, checkIds, ...
                                              label, root);

    % Three paths are ATTRIBUTES of the target rather than candidates for its list: the
    % model, the project's `.prj` and the configuration file. Each one is already named by
    % the target that will consume this list, and a `.prj` in `data` would also be declared
    % WITHOUT its resources/ tree, which is the failure openMatlabProject spells out.
    skipSilently = {modelAbs};
    if isempty(projectAbs)
        resourcesDir = '';
    else
        skipSilently{end + 1} = projectAbs;
        resourcesDir = depsCommon.definitionTree(projectAbs);
    end
    if ~isempty(configAbs)
        skipSilently{end + 1} = configAbs;
    end

    labels = depsCommon.toLabels(files, root, skipSilently, resourcesDir);
    [title, caveat] = listHeader(modelName, depth, selectionKind, ran);
    depsCommon.write(root, outRel, labels, symbol, title, label, caveat);
end

function depth = validateDepth(depth, label)
% DEPTH as a char, or an error explaining why this mode has one rung.
%
% THE SHALLOWER RUNGS GET THEIR OWN MESSAGE. "static" on one of these is not a typo, it is
% a reasonable-looking request for a cheaper answer, and the reason it is refused is the
% whole argument for this mode existing. A bare "not a valid value" would leave someone
% assuming the ladder had simply not been implemented yet.
%
% DUPLICATED FROM deps.bzl DELIBERATELY: the rule validates a BUILD file at analysis time,
% this validates a hand-run at run time.
    if isstring(depth) && isscalar(depth)
        depth = char(depth);
    end
    if ~ischar(depth)
        error('rules_matlab:advisorDeps:badDepth', ...
            '%s: depth must be a char row vector, not a %s.', label, class(depth));
    end
    if strcmp(depth, 'run')
        return;
    end
    if ismember(depth, {'static', 'compile', 'codegen'})
        error('rules_matlab:advisorDeps:badDepth', ...
            ['%s: depth = "%s" is not available on an advisor target. A static closure ' ...
             'of the model omits `sl_customization.m` and every custom check callback - ' ...
             'the files this mode exists to find, because the check side of a run is not ' ...
             'reachable from the model at all. An advisor target has one rung, "run", ' ...
             'and it is the default: drop the attribute.'], label, depth);
    end
    error('rules_matlab:advisorDeps:badDepth', ...
        ['%s: depth = "%s" is not a rung of an advisor target''s ladder. It has "run", ' ...
         'and only "run".'], label, depth);
end

function ids = normalizeCheckIds(ids)
% checkIds as a cellstr of char, whatever shape it arrived in.
%
% The rule emits a MATLAB cell literal, so a cell of char is what normally turns up. A
% hand-run passes a string array or one char, and the empty case has three spellings; all
% of them mean "no explicit selection", which is what makes the difference between running
% a config and running everything.
    if isempty(ids)
        ids = {};
        return;
    end
    if isstring(ids)
        ids = cellstr(ids);
    elseif ischar(ids)
        ids = {ids};
    elseif ~iscell(ids)
        error('rules_matlab:advisorDeps:badCheckIds', ...
            'check_ids must be a cell array of char, not a %s.', class(ids));
    end
    ids = reshape(ids, 1, []);
    for i = 1:numel(ids)
        ids{i} = char(string(ids{i}));
    end
end

function [files, selectionKind, ran] = advisorRung(modelAbs, modelName, configAbs, ...
                                                   checkIds, label, root)
% Run the checks and return the workspace files that opened. SELECTIONKIND is how they
% were chosen and RAN a human description of how many, both for the emitted header.
%
% A FUNCTION OF ITS OWN so that its cleanups are ORDERED with respect to the caller's:
% MATLAB clears a function's locals as it returns, so the scratch directory is gone and
% the current directory is back before the caller resumes. Left inline they would be
% cleared in an order nothing guarantees, and one of the orders leaves the process sitting
% in a directory that has just been deleted.
    stagedDir = fileparts(depsCommon.slashes(mfilename('fullpath')));

    origDir = pwd;
    scratch = depsCommon.enterScratch();
    cleanupScratch = onCleanup(@() depsCommon.leaveScratch(origDir, scratch));

    % SCRATCH is in SKIPDIRS as well as being outside the workspace, which already excludes
    % it. Belt and braces: TMPDIR is the caller's environment, and one that happened to sit
    % inside the workspace would otherwise put this run's own `slprj/` and HTML report into
    % the `data` it emits.
    skipDirs = {stagedDir, scratch};

    % By absolute path, not by name: the project's path may carry another model of this
    % name, and the target named one file. It loads under its own base name, which is what
    % ModelAdvisor.run is given below.
    load_system(modelAbs);
    cleanupModel = onCleanup(@() closeSilently(modelName));

    % The same three-way selection, the same API and the same arguments as
    % run_modeladvisor_check.m: ModelAdvisor.run takes a CELL ARRAY of model names, and
    % either a cell array of check IDs or 'Configuration' and a file. There is no "run the
    % default configuration" call - a bare ModelAdvisor.run({model}) errors
    % CmdAPICheckIDListMissing - which is why the third way has to enumerate.
    if ~isempty(configAbs)
        selectionKind = 'config';
        [~, cn, ce] = fileparts(configAbs);
        ran = sprintf('the checks in %s%s', cn, ce);
        runner = @() ModelAdvisor.run({modelName}, 'Configuration', configAbs, ...
                                      'DisplayResults', 'None');
    else
        if isempty(checkIds)
            selectionKind = 'all';
            mo = Simulink.ModelAdvisor.getModelAdvisor(modelName);
            checkIds = mo.getCheckAll();
            if isempty(checkIds)
                error('rules_matlab:advisorDeps:noChecksAvailable', ...
                    '%s: no Model Advisor checks are available for "%s".', ...
                    label, modelName);
            end
            ran = sprintf('every check this install offers (%d of them)', numel(checkIds));
        else
            selectionKind = 'check_ids';
            ran = sprintf('%d check(s) named by the target', numel(checkIds));
        end
        runner = @() ModelAdvisor.run({modelName}, checkIds, 'DisplayResults', 'None');
    end

    try
        runner();
    catch err
        % The results themselves are not read. A check's verdict is the
        % simulink_modeladvisor_test's business; what this rung wants is the side effect of
        % having run at all, which is that every file the checks touched is now open.
        error('rules_matlab:advisorDeps:advisorRunFailed', ...
            ['%s: could not run Model Advisor on "%s":\n  %s\n' ...
             'An invalid check ID names a check this install does not have; a model or ' ...
             'library found BY NAME needs the project open, so check that this target ' ...
             'passes `project`.'], label, modelName, getReport(err, 'extended'));
    end
    fprintf(['matlab_deps: ran %s on %s. A violation is still a file that was read, so ' ...
             'the verdict is not what this list depends on.\n'], ran, modelName);

    files = depsCommon.observedFiles(root, skipDirs);
end

function closeSilently(modelName)
    try
        close_system(modelName, 0);
    catch
        % Best effort. The 0 discards changes rather than prompting - a check can leave a
        % model dirty, and a `-batch` MATLAB has nobody to ask.
    end
end

function [title, caveat] = listHeader(modelName, depth, selectionKind, ran)
% The emitted file's own account of what it is and what it is missing.
%
% IT LIVES HERE RATHER THAN IN depsCommon because the three subjects' caveats are not
% variations on one sentence. A model list is corrected by the first build's facts; a test
% list is corrected by nothing; this one is corrected by the `observed` report of the
% simulink_modeladvisor_test it feeds. A reader given the wrong one goes looking in the
% wrong place.
%
% THE SELECTION IS IN THE CAVEAT, and it is the most important line in it. This list covers
% the checks that ran, so a reader has to be able to see WHICH, and to compare that with
% what the test target runs.
    title = sprintf( ...
        'Files read by Model Advisor on %s at depth "%s". GENERATED FILE - review, then commit.', ...
        modelName, depth);
    caveat = [ ...
        depsCommon.depthLines(depth); ...
        {''}; ...
        {sprintf('IT COVERS THE CHECKS THAT RAN, which here was %s', ran); ...
         sprintf('(selection: %s). A check''s callback loads when that check runs and', ...
                 selectionKind); ...
         'not otherwise, so this list is only a `data` for a simulink_modeladvisor_test'; ...
         'that runs THE SAME selection. Point both at the same `config`, or give both the'; ...
         'same `check_ids`.'}; ...
        {''}; ...
        {'This is a `data` list, and it is what only a RUN can produce: an'; ...
         '`sl_customization.m` and a custom check''s callback are not reachable from'; ...
         'the model, so no static analysis of it would ever name them. On a model whose'; ...
         'checks are all built-in there is less here than that suggests - the built-in'; ...
         'callbacks live under matlabroot and have no labels - and the difference'; ...
         'appears the moment a check is custom.'}; ...
        {''}; ...
        {'Give the simulink_modeladvisor_test an `observed` attribute to keep this'; ...
         'honest: that report records the workspace files each run actually reads and'; ...
         'compares them every time, so an under-declared `data` stops being invisible.'}];
end

function selfTest()
% Assertions over this file's pure helpers. Errors propagate, which is the whole verdict:
% the test rule reads the exit code and nothing else.
%
% What is covered is what runs with no license and no model: the depth validator, whose
% refusal of "static" carries the argument for this mode existing, the check-ID
% normalizer, and the header. Everything that touches Model Advisor needs a real model and
% is covered by running the tool - see the advisor targets in the examples module.

    % validateDepth. "run" is the only rung, and the two failures are DIFFERENT failures:
    % a rung of another mode's ladder gets the explanation, and a value that is not a rung
    % anywhere gets the short message. Conflating them would drop the explanation, which is
    % the only reason anyone would accept one rung.
    assert(strcmp(validateDepth('run', '//x:y'), 'run'), ...
        'rules_matlab:advisorDeps:selfTest', 'validateDepth rejected the only rung.');
    assert(strcmp(validateDepth("run", '//x:y'), 'run'), ...
        'rules_matlab:advisorDeps:selfTest', 'validateDepth did not accept a string.');
    for shallower = {'static', 'compile', 'codegen'}
        try
            validateDepth(shallower{1}, '//x:y');
            error('rules_matlab:advisorDeps:selfTest', ...
                'validateDepth accepted "%s", which this mode does not have.', ...
                shallower{1});
        catch err
            assert(strcmp(err.identifier, 'rules_matlab:advisorDeps:badDepth'), ...
                'rules_matlab:advisorDeps:selfTest', ...
                'a bad depth must fail as :badDepth, got %s.', err.identifier);
            assert(contains(err.message, 'sl_customization'), ...
                'rules_matlab:advisorDeps:selfTest', ...
                ['refusing "%s" must say WHY - that a static closure omits the files ' ...
                 'this mode exists to find.'], shallower{1});
        end
    end
    try
        validateDepth('nonesuch', '//x:y');
        error('rules_matlab:advisorDeps:selfTest', ...
            'validateDepth accepted a value that is no mode''s rung.');
    catch err
        assert(strcmp(err.identifier, 'rules_matlab:advisorDeps:badDepth'), ...
            'rules_matlab:advisorDeps:selfTest', ...
            'a bad depth must fail as :badDepth, got %s.', err.identifier);
    end

    % normalizeCheckIds. The empty rows are what matter: all three spellings have to reduce
    % to {}, because "no explicit selection" is what makes the run enumerate every check
    % rather than run nothing at all.
    for blank = {{}, '', string.empty, [], cell(0, 1)}
        assert(isequal(normalizeCheckIds(blank{1}), {}), ...
            'rules_matlab:advisorDeps:selfTest', ...
            'an empty check_ids must reduce to {}, or the selection changes meaning.');
    end
    assert(isequal(normalizeCheckIds({'a', 'b'}), {'a', 'b'}), ...
        'rules_matlab:advisorDeps:selfTest', 'normalizeCheckIds mangled a cell of char.');
    assert(isequal(normalizeCheckIds('a'), {'a'}), ...
        'rules_matlab:advisorDeps:selfTest', 'normalizeCheckIds dropped a lone char.');
    assert(isequal(normalizeCheckIds(["a", "b"]), {'a', 'b'}), ...
        'rules_matlab:advisorDeps:selfTest', 'normalizeCheckIds did not accept strings.');
    % A column arrives from a hand-run; the row shape is what the rest of this file and
    % ModelAdvisor.run expect.
    assert(isequal(normalizeCheckIds({'a'; 'b'}), {'a', 'b'}), ...
        'rules_matlab:advisorDeps:selfTest', 'normalizeCheckIds did not flatten a column.');

    % The header. Asserted on the words a reader acts on, not on the prose. `srcs` must NOT
    % appear: simulink_modeladvisor_test has no such attribute, and sending a reader there
    % sends them to the wrong rule.
    [title, caveat] = listHeader('MyModel', 'run', 'check_ids', '2 check(s)');
    assert(contains(title, 'MyModel'), 'rules_matlab:advisorDeps:selfTest', ...
        'the title must name the model the list is for.');
    text = strjoin(caveat, newline);
    assert(contains(text, 'DEPTH REACHED: run'), 'rules_matlab:advisorDeps:selfTest', ...
        'the caveat must record the rung it reached.');
    assert(contains(text, 'data'), 'rules_matlab:advisorDeps:selfTest', ...
        'the caveat must say which attribute this list is for.');
    assert(~contains(text, 'srcs'), 'rules_matlab:advisorDeps:selfTest', ...
        'the caveat must not send a reader of an advisor list to `srcs`.');
    % The selection is the line that stops a short list looking complete, so both halves of
    % it have to survive into the file.
    assert(contains(text, 'check_ids') && contains(text, '2 check(s)'), ...
        'rules_matlab:advisorDeps:selfTest', ...
        'the caveat must say WHICH checks this list covers.');
    assert(contains(text, 'observed'), 'rules_matlab:advisorDeps:selfTest', ...
        'the caveat must name the report that keeps this list honest.');
    % Neither of the other two subjects' caveats: a reader sent to build facts goes looking
    % for a file no test rule writes, and one told this is a FRAGMENT goes looking for names
    % that a run resolved.
    assert(~contains(text, 'build facts'), 'rules_matlab:advisorDeps:selfTest', ...
        'the advisor caveat has picked up the model''s; they are not interchangeable.');
    assert(~contains(text, 'FRAGMENT'), 'rules_matlab:advisorDeps:selfTest', ...
        'the advisor caveat has picked up the test file''s; they are not interchangeable.');
    % Every selection kind reaches the reader, because `all` is the one that silently
    % changes on a toolbox upgrade and so is the one most worth naming.
    for kind = {'config', 'check_ids', 'all'}
        [~, c] = listHeader('MyModel', 'run', kind{1}, 'some checks');
        assert(contains(strjoin(c, newline), kind{1}), ...
            'rules_matlab:advisorDeps:selfTest', ...
            'the caveat did not record the "%s" selection.', kind{1});
    end

    disp('advisor_deps: selftest passed');
end
