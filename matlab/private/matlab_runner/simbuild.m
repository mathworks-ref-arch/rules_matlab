function simbuild(modelPath, outSlxcPath, stagedSpec, projectPath, setupScript, modelDirs)
%simbuild - Build a model's model-reference simulation target into a Simulink cache file
%   simbuild(modelPath, outSlxcPath) builds the MODEL-REFERENCE SIMULATION TARGET of
%   the model at modelPath — the compiled MEX (<model>_msf.mexw64 / _msf.mexa64) that a
%   PARENT model needs in place before it can simulate a Model block set to Accelerator
%   mode — and copies the Simulink cache file the build leaves behind to outSlxcPath.
%   outSlxcPath is the declared output of one simulink_build target, and its BASENAME is
%   <model>.slxc because that is the name Simulink looks a cache file up by.
%
%   WHAT A .slxc IS. One file per model, at the ROOT of Simulink's CacheFolder, holding
%   the compiled artifacts of one or more build targets. It is a TRANSPORT: asked for a
%   target whose outputs are MISSING, Simulink unpacks them from the cache file instead
%   of building them — "Unpacked code generation artifacts for 'X' from
%   ...\slcache\X.slxc". That is the whole of its value here. A simulink_test action
%   starts with an empty cache folder, so every such action builds the same simulation
%   target again from scratch; staging this file into the cache folder the action uses
%   turns that build into an unpack.
%
%   WHAT A .slxc IS NOT. It is not part of Simulink's rebuild checksum. Those live in
%   the OUTPUT tree — <model>_<target>_rtw/tmwinternal/binfo.mat and
%   rtwtypeschksum.mat — which is why a cache file can never make a stale build look
%   current: with the outputs present Simulink reports the model up to date whether or
%   not a .slxc is there, and with the outputs absent the .slxc is consulted. It only
%   ever substitutes for something that is not present, so it is a speed-up and never a
%   change in what gets built.
%
%   WHY ONLY THE SIMULATION TARGET IS WORTH PACKING. slxcinfo reports a cache file's
%   contents as a table, Model | Release | Platform | Target | Compiler, one row per
%   payload. The row that matters is Target = "Model reference simulation target". A
%   model that builds no simulation target writes a .slxc too, but it holds only
%   Target = "Variable usage information", Platform = "all" — a payload that saves a
%   consumer nothing while still costing it time to open and consult. The referencing
%   mode does NOT predict which case you are in: a model referenced only in Normal mode
%   still builds a simulation target. So this runner ASSERTS the simulation-target row is
%   there and fails loudly when it is not, rather than letting a target ship a file worth
%   nothing.
%
%   THE CACHE FILE IS RELEASE-, PLATFORM- AND COMPILER-SPECIFIC. All three are part of
%   what slxcinfo reports for the payload (Platform = "win64", Compiler = "Microsoft
%   Visual C++ 2022 (C) v17.0"), and Simulink checks them before it unpacks: a .slxc
%   built on one operating system does not serve an action on another, and neither does
%   one built against a different compiler — it is silently ignored and the target is
%   rebuilt. It IS relocatable across cache-folder PATHS: a file produced under one
%   absolute CacheFolder restores under a different one, which is what lets it be a
%   Bazel output at all. What was packed is therefore PRINTED below, because that log
%   line is the only way a reader can see why a cached .slxc did not serve elsewhere.
%
%   simbuild(modelPath, outSlxcPath, stagedSpec) names this target's dependencies'
%   cache files as a ';'-separated list of paths, dependency-first. Each is copied into
%   the cache folder before the build, so a model whose own references are already
%   packed unpacks them rather than rebuilding them, and a model shared by several
%   targets has its simulation target built once.
%
%   simbuild(..., stagedSpec, projectPath) opens a MATLAB project first. projectPath is
%   the project's .prj or matlab.toml; the project is the folder containing it. Opening it puts
%   the project's folders on the MATLAB path, so the model resolves its data dictionary,
%   its block libraries and the configuration set behind a Simulink.ConfigSetRef as it
%   does in the desktop — lookups that otherwise fail as WARNINGS, leaving a target
%   built from a model loaded against defaults.
%
%   simbuild(..., setupScript, modelDirs) also adds modelDirs, folders joined with ';',
%   to the MATLAB path: those of the files the action received that are found by name
%   (models, libraries, dictionaries, S-functions, scripts, MAT-files) outside the
%   model's own folder. Pass setupScript as '' to skip it.
%
%   ORDER IS LOAD-BEARING, and it is the whole point of this runner's shape. A project
%   carries its own "Simulink cache folder" and "code generation folder" settings and
%   APPLIES them as it opens, replacing whatever Simulink.fileGenControl held. So the
%   project is opened BEFORE the folders are pinned: the other order sends the cache
%   file to the project's own folder — inside the staged inputs — and leaves Bazel
%   nothing to copy to the declared output.
%
%   A C COMPILER IS REQUIRED. slbuild(model, 'ModelReferenceSimTarget') needs no Coder
%   license, but the artifact it produces is a MEX file, so it does invoke a C compiler.
%   Where there is none the native failure names the missing OUTPUT instead of the
%   missing TOOL and reads like a build that silently produced nothing; the catch below
%   quotes it and says what to check.
%
%   This is the launcher -> MATLAB seam the simulink_build rule drives, on the same
%   contract as run_simulink_codegen.m: a hermetic action with one MATLAB statement as
%   argv[1], inside the digest-pinned MATLAB image on the container and remote-execution
%   paths, with the model and this runner reachable from the working directory.
%
%   Contract (kept stable so the Bazel side never changes):
%     * read exactly modelPath (+ whatever it references) and the staged cache files —
%       the rule declares those as `srcs` and as `deps`' outputs;
%     * write outSlxcPath, and nothing else outside this action's scratch;
%     * exit nonzero on any failure so the Bazel action fails loudly.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        modelPath
        outSlxcPath
        stagedSpec = ''
        projectPath = ''
        setupScript = ''
        modelDirs = ''
    end

    % EVERY path is anchored to the directory this runner started in, here, before
    % anything can change directory. Bazel hands over execroot-relative paths and
    % opening a project makes the project root the current directory (openMatlabProject
    % puts it back, but the build itself may move again), so a path resolved later
    % resolves against the wrong root — the declared output most of all, which would
    % then be written somewhere Bazel never looks.
    %
    % A string resolution rather than run_simulink_codegen.m's dir()-based absDir: none
    % of these paths exists yet. The output's parent may be empty and the cache folder
    % is created further down, so there is nothing for dir() to report a `.folder` for.
    modelPath = absPath(modelPath);
    outSlxcPath = absPath(outSlxcPath);
    stagedPaths = stagedCacheFiles(stagedSpec);
    if ~isempty(projectPath)
        projectPath = absPath(projectPath);
    end
    if ~isempty(setupScript)
        setupScript = absPath(setupScript);
    end
    otherDirs = {};
    if ~isempty(modelDirs)
        otherDirs = cellfun(@absPath, strsplit(modelDirs, ';'), 'UniformOutput', false);
    end

    if ~isfile(modelPath)
        error('rules_matlab:simbuild:missingModel', ...
            ['The model "%s" is not present in this action''s inputs.\n' ...
             'It must be named by the `model` attribute of the simulink_build ' ...
             'target.'], modelPath);
    end

    [modelDir, modelName] = fileparts(modelPath);

    % The project comes FIRST, before Simulink.fileGenControl below: a project applies
    % its own cache and code generation folder settings as it opens, and this runner's
    % have to be the ones that survive. It also comes before the addpath, because the
    % model's folder is normally one of the project's own path folders and adding it
    % first makes opening the project warn that it found its folders already there.
    if ~isempty(projectPath)
        openMatlabProject(projectPath);
    end

    % The folders of the other files this action received that are found by name: a
    % referenced model, a library or a data dictionary in another package, or a script a
    % callback calls, is found only with its folder on the path.
    % Before the model's own, which stays on top.
    if ~isempty(otherDirs)
        addpath(otherDirs{:});
    end

    % Make the model reachable on the MATLAB path by name, which is how load_system and
    % slbuild are addressed below. Redundant when a project put the folder there
    % already, and a no-op in that case.
    if ~isempty(modelDir)
        addpath(modelDir);
    end

    % The cache folder is per-action scratch, DERIVED FROM THE OUTPUT PATH ITSELF rather
    % than from the directory that holds it. The declared output lives in a
    % target-named subdirectory, so two targets packing the SAME model are siblings
    % inside one parent, and keying scratch off that parent would give both actions the
    % same folder. Without a sandbox (the Windows local strategy) they then race — one
    % rewrites build scaffolding while the other has it open.
    %
    % It is also wiped at the start of every run, which is a correctness measure and not
    % tidiness. Bazel deletes a declared output before it re-executes an action but
    % leaves an undeclared sibling standing, and a .slxc left there is exactly the file
    % that lets Simulink restore MISSING outputs — so a later run would unpack from, and
    % then re-pack, a file nothing tracks, and the declared output's contents would trace
    % back to it instead of to this action's inputs. Nothing is lost by wiping: the
    % simulation target is what this action exists to build.
    %
    % CodeGenFolder is pointed at the same scratch root as CacheFolder. The sim-target
    % build writes slprj/ there, and none of it is a deliverable of this target — only
    % the cache file is — so it must not land in the source tree or beside the output.
    %
    % 'createDir' is load-bearing, not a convenience: a CacheFolder that is configured
    % but does not exist is a hard error out of Simulink.fileGenControl ("Simulation
    % cache folder ... does not exist"), not a silent fallback to a default. After the
    % rmdir below, nothing else creates it.
    workRoot = [outSlxcPath, '_work'];
    if isfolder(workRoot)
        rmdir(workRoot, 's');
    end
    pinFolders(fullfile(workRoot, 'slcache'), false);

    % From here on, the folder as Simulink spells it (junctions resolved, case fixed), so
    % the setup check below compares like with like.
    cacheFolder = Simulink.fileGenControl('get', 'CacheFolder');

    stageDependencies(cacheFolder, stagedPaths);

    % After the pin and after staging, before the model loads. A setup may load the model
    % itself, and that load has to see the staged cache files already there.
    if ~isempty(setupScript)
        runSetup(setupScript, cacheFolder);
    end

    fprintf('simbuild: building the model reference simulation target for %s\n', ...
        modelName);

    load_system(modelName);
    cleanup = onCleanup(@() closeSilently(modelName));

    % A load callback can move both folders, as a project can. Pin them again, keeping
    % the callback's folders on the path, where the model may expect its files.
    pinFolders(cacheFolder, true);

    try
        % Exactly this target, not slbuild(model): the simulation target is the MEX a
        % parent needs to simulate an Accelerator-mode Model block, and it is a
        % different build from either code generation target.
        slbuild(modelName, 'ModelReferenceSimTarget');
    catch buildErr
        error('rules_matlab:simbuild:buildFailed', ...
            ['Could not build the model reference simulation target for "%s":\n' ...
             '  %s\n' ...
             'The likeliest cause is a missing or unconfigured C COMPILER. This ' ...
             'target needs no Coder license, but the artifact is a MEX file, so ' ...
             'slbuild invokes a C compiler to produce it. With none configured the ' ...
             'native failure reads\n' ...
             '    %s_msf.%s did not exist.  Failed to build.\n' ...
             'which names the missing OUTPUT and not the missing TOOL, and so reads ' ...
             'like a build that ran and silently produced nothing.\n' ...
             'Run `mex -setup` in the same MATLAB this action runs to see whether a ' ...
             'compiler is selected. A container image with no C compiler installed ' ...
             'cannot build this artifact for any model, so on that platform the ' ...
             'simulink_build target has to go rather than be fixed.'], ...
            modelName, getReport(buildErr, 'extended'), modelName, mexext());
    end

    slxcPath = fullfile(cacheFolder, [modelName '.slxc']);
    if ~isfile(slxcPath)
        error('rules_matlab:simbuild:noSlxc', ...
            ['The build reported success but wrote no cache file at\n' ...
             '  %s\n' ...
             'A .slxc is written at the ROOT of the configured CacheFolder, named ' ...
             'after the model. Its absence means the folder pinned above was not the ' ...
             'one the build used — check whether a project reset it after ' ...
             'Simulink.fileGenControl ran.'], slxcPath);
    end

    assertSimTargetPacked(slxcPath, modelName);

    % Only THIS model's cache file is copied out. The staged dependencies sit in the
    % same folder under their own names, so copying by name — rather than the folder —
    % is what keeps another target's output from leaking into this one's.
    outDir = fileparts(outSlxcPath);
    if ~isempty(outDir) && exist(outDir, 'dir') ~= 7
        [ok, msg] = mkdir(outDir);
        if ~ok
            error('rules_matlab:simbuild:mkdirFailed', ...
                'Could not create "%s": %s', outDir, msg);
        end
    end

    [ok, msg] = copyfile(slxcPath, outSlxcPath);
    if ~ok
        error('rules_matlab:simbuild:copyFailed', ...
            ['Could not copy the cache file to the declared output:\n' ...
             '  from: %s\n  to:   %s\n  %s'], slxcPath, outSlxcPath, msg);
    end
    % fileattrib, not filePermissions: the newer function does not exist in the older
    % releases this ruleset supports. Made writable because a consumer stages this file
    % into its own cache folder and Simulink rewrites a .slxc in place after a build,
    % and because a read-only file inside a Bazel output is what makes Windows fail to
    % clean it up, several steps later and looking like something else entirely.
    fileattrib(outSlxcPath, '+w');
end

function runSetup(setupScript, cacheFolder)
% Run the rule-written `setup` script, then check it left the cache folder alone.
%
% evalin('base', ...) rather than run() or feval(): a script's assignments land in the
% workspace it is invoked from, and run() would also cd into the script's folder.

    [setupDir, setupName] = fileparts(setupScript);

    % Every path this runner holds was anchored before anything could cd, and a setup
    % that opens a project of its own has no guard.
    here = pwd;
    restoreDir = onCleanup(@() cd(here)); %#ok<NASGU>

    if ~isempty(setupDir)
        addpath(setupDir);
    end

    % Cleared first so what comes back belongs to this setup. Reprinted under a banner
    % because `matlab -batch` exits 0 on a warning.
    lastwarn('');
    try
        evalin('base', setupName);
    catch ME
        error('rules_matlab:simbuild:setupFailed', ...
            ['The `setup` script "%s" failed:\n  %s\n' ...
             'It runs before the model loads, so nothing was built.'], ...
            setupScript, getReport(ME, 'extended'));
    end
    warnMsg = lastwarn();
    if ~isempty(warnMsg)
        fprintf('### `setup` ("%s") warned: %s\n', setupScript, warnMsg);
    end

    % Checked, though the pin after load_system would undo it: the rule owns both folders,
    % so a setup that moves them fails by name instead of being overridden silently.
    pinned = Simulink.fileGenControl('get', 'CacheFolder');
    if ~strcmp(pinned, cacheFolder)
        error('rules_matlab:simbuild:setupMovedCacheFolder', ...
            ['The `setup` script "%s", or a model it loaded, changed the Simulink ' ...
             'cache folder to\n  %s\nbut this action packs its output from\n  %s\n' ...
             'Remove that Simulink.fileGenControl call: the rule owns both folders.'], ...
            setupScript, pinned, cacheFolder);
    end
end

function pinFolders(cacheFolder, keepPreviousPath)
% Point both folders at the per-action scratch folder.
    Simulink.fileGenControl('set', ...
        'CacheFolder', cacheFolder, ...
        'CodeGenFolder', cacheFolder, ...
        'keepPreviousPath', keepPreviousPath, ...
        'createDir', true);
end

function paths = stagedCacheFiles(stagedSpec)
% Split stagedSpec into absolute paths, dropping empty entries.
%
% Resolved here, with everything else, because this runs before any chance of a
% directory change; the staging itself happens after the cache folder exists.
    paths = {};
    if isempty(stagedSpec)
        return;
    end

    % A ';' cannot occur in a Bazel exec path, so splitting needs no escaping.
    parts = strsplit(stagedSpec, ';');
    for i = 1:numel(parts)
        p = strtrim(parts{i});
        if isempty(p)
            continue;
        end
        paths{end + 1} = absPath(p); %#ok<AGROW>
    end
end

function stageDependencies(cacheFolder, stagedPaths)
% Copy each dependency's .slxc into the cache folder, under its own name.
%
% Into the folder ROOT and keeping the basename, because that is where and how Simulink
% looks a cache file up: <model>.slxc directly under CacheFolder. A file put anywhere
% else is simply not found, and the only symptom is that the dependency's simulation
% target gets rebuilt — a silent loss of the whole saving.
%
% COPIED, NOT LINKED, and made writable afterwards. Bazel presents an action's inputs
% read-only, and Simulink REWRITES a .slxc in place after a build — this build's own
% unpack-and-repack pass included. Through a symlink, or against a read-only file, that
% write either corrupts a dependency's declared output or fails the build for a reason
% that has nothing to do with the model.
    for i = 1:numel(stagedPaths)
        src = stagedPaths{i};
        if ~isfile(src)
            error('rules_matlab:simbuild:missingDependency', ...
                ['The cache file "%s" is not present in this action''s inputs.\n' ...
                 'It should have been staged by Bazel from a simulink_build target ' ...
                 'named in `deps`.'], src);
        end

        [~, name, ext] = fileparts(src);
        dst = fullfile(cacheFolder, [name ext]);

        [ok, msg] = copyfile(src, dst);
        if ~ok
            error('rules_matlab:simbuild:stageFailed', ...
                ['Could not stage a dependency''s cache file:\n' ...
                 '  from: %s\n  to:   %s\n  %s'], src, dst, msg);
        end
        % fileattrib, not filePermissions: the newer function does not exist in the
        % older releases this ruleset supports, and Code Analyzer's "not recommended"
        % hint does not know that.
        fileattrib(dst, '+w');
    end
end

function assertSimTargetPacked(slxcPath, modelName)
% Fail unless the cache file actually holds a model reference simulation target, and
% print every payload it does hold.
%
% The assertion exists because a .slxc is written for any model that builds anything at
% all, and only one payload is worth transporting. A model that builds no simulation
% target packs "Variable usage information" and nothing else: staging that into a
% consumer's cache folder saves no work and still costs the consumer the time to open and
% consult it, so the target would be a net loss dressed up as a cache hit. Which models
% those are is not predictable from the mode a parent references them in, which is why
% this is a runtime assertion and not an attribute the rule could validate.
    simTarget = 'Model reference simulation target';

    % Called FOR ITS VALUE. slxcinfo(name) with a trailing semicolon and no output only
    % prints the table to the command window and yields nothing, so the payloads could
    % not be inspected at all — the check would silently pass on every model.
    info = slxcinfo(slxcPath);

    if ~ismember('Target', info.Properties.VariableNames)
        error('rules_matlab:simbuild:unexpectedSlxcInfo', ...
            ['slxcinfo("%s") reported no `Target` column, so which build targets ' ...
             'the cache file holds cannot be determined. Columns reported: %s.'], ...
            slxcPath, strjoin(info.Properties.VariableNames, ', '));
    end

    targets = columnText(info, 'Target');
    releases = columnText(info, 'Release');
    platforms = columnText(info, 'Platform');
    compilers = columnText(info, 'Compiler');

    % Printed before the verdict, so a failure shows what WAS there rather than only
    % what was missing.
    fprintf(['simbuild: %s.slxc holds %d payload(s), ' ...
             'Release | Platform | Target | Compiler:\n'], ...
        modelName, numel(targets));
    for i = 1:numel(targets)
        fprintf('simbuild:   %s | %s | %s | %s\n', ...
            orDash(releases{i}), orDash(platforms{i}), orDash(targets{i}), ...
            orDash(compilers{i}));
    end

    if any(strcmp(targets, simTarget))
        return;
    end

    error('rules_matlab:simbuild:noSimTarget', ...
        ['The cache file for "%s" holds no "%s" payload; it holds only: %s.\n' ...
         'This model builds no model reference simulation target, so there is nothing ' ...
         'for a consumer to restore. ' ...
         'The payload that is left ("Variable usage information") restores nothing a ' ...
         'consumer would otherwise have to build, while still costing it the time to ' ...
         'open and consult the file, so a simulink_build target here would ship a ' ...
         'file worth nothing and make the actions that stage it slower.\n' ...
         'Remove the simulink_build target for this model instead of working around ' ...
         'this error.'], modelName, simTarget, strjoin(targets, ', '));
end

function vals = columnText(info, name)
% One slxcinfo column as a cell array of char, one entry per row, '' where the column
% is not reported.
%
% Tolerant on purpose, twice over. Which columns slxcinfo reports varies by release, and
% a column this function only uses to build a LOG LINE must not turn a successful build
% into an error. And the values arrive as a string array, a cellstr or a char matrix
% depending on release, while strcmp against a char literal needs one shape — so every
% column is normalized here rather than at each use.
    n = height(info);
    if ~ismember(name, info.Properties.VariableNames)
        vals = repmat({''}, 1, n);
        return;
    end

    col = info.(name);
    if ischar(col)
        vals = cellstr(col);
    else
        vals = cellstr(string(col));
    end

    % A row vector whatever orientation the column had, so strjoin and the indexed
    % printing in the caller do not depend on it.
    vals = reshape(vals, 1, []);
end

function s = orDash(s)
% A visible placeholder for an empty value, so every log line keeps its four columns.
% An empty Compiler is normal rather than a fault: the "Variable usage information"
% payload is platform-independent bookkeeping and no compiler produced it.
    if isempty(s)
        s = '-';
    end
end

function p = absPath(p)
% Resolve a possibly-relative path to absolute against the current directory, without
% requiring it to exist. A LOCAL function on purpose: a project on the MATLAB path may
% carry a file of any common name, and a local function cannot be shadowed by one.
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

function closeSilently(modelName)
    try
        close_system(modelName, 0);
    catch
        % best-effort; the action's sandbox is discarded regardless
    end
end
