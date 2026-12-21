function model_deps(modelRel, workspaceRoot, outRel, symbol, label, projectRel, depth, setupName, codeTarget)
%model_deps - Write a model's dependencies as a loadable Starlark list
%   model_deps(modelRel, workspaceRoot, outRel, SYMBOL, LABEL) analyses the model at
%   workspaceRoot/modelRel with dependencies.fileDependencyAnalysis and writes
%   workspaceRoot/outRel as a Starlark module assigning SYMBOL a sorted list of labels,
%   ready to be loaded as a `srcs` value. LABEL is the Bazel label of the target that
%   produced it, named in the emitted header as the way to regenerate.
%
%   model_deps(..., LABEL, projectRel) opens the MATLAB project whose .prj is at
%   workspaceRoot/projectRel first and analyses the model with it open. A model in a
%   project finds its data dictionary, its configuration set and its block libraries BY
%   NAME on the project's path, and a lookup that misses is a WARNING — so without the
%   project this writes a SHORT list instead of failing. projectRel is '' or absent for a
%   model in no project.
%
%   model_deps(..., projectRel, DEPTH) stops at the rung DEPTH names: 'static' runs
%   nothing, 'compile' adds an update-diagram compile, and 'codegen' adds a full
%   `slbuild`. DEPTH is 'compile' when absent or empty.
%
%   model_deps(..., DEPTH, setupName, codeTarget) picks the `slbuild` of the codegen
%   rung, as simulink_codegen does: 'top_model' builds the model, 'model_reference'
%   builds it with 'ModelReferenceCoderTarget'. '' or absent means 'top_model'. A
%   non-empty codeTarget at any other depth is an error.
%
%   A DEPTH IS A CEILING AND THE RUNGS ARE UNIONED. The static closure reports the files
%   behind EVERY variant of a variant subsystem; a compile reports only the variant that
%   was active. Neither contains the other, so a deeper depth runs the shallower rungs
%   too and merges their answers — going up can only add a file.
%
%   `compile` resolves what the model actually binds: the dictionary entry a mask
%   expression names, the library block a variant selects, the callback that runs on
%   load. `codegen` adds the code-generation side's own MATLAB code — an S-function's
%   `rtwmakecfg.m`, a target's `*_make_rtw_hook.m`, whatever a PostCodeGenCommand runs.
%
%   OBSERVATION SEES ONLY WHAT MATLAB LOADS. depsCommon.observedFiles reports loaded
%   FUNCTIONS, block diagrams and data dictionaries, so no rung past `static` adds a
%   `.tlc`. `static` reports a `.tlc` the configuration names, and a `.tlc` that one of
%   those %include's. Code generation's own `inputs` list reports the rest, and the emitted
%   header says so at every depth.
%
%   EVERY RUNG PAST `static` WRITES, so they run from a scratch directory under TMPDIR
%   that depsCommon owns and removes: a compile leaves an `slprj/` in the current
%   directory and `slbuild` leaves generated code beside it, and here the current
%   directory is a folder in the user's working copy.
%
%   A MISSING LICENSE FAILS THE TARGET, before the analysis rather than in the middle of
%   it, and never falls back to a shallower rung. Simulink is needed at every depth,
%   Simulink Coder at `codegen`, and Embedded Coder at `codegen` only when the model's
%   SystemTargetFile is ert.tlc — which is why that check waits for the model to load and
%   the other two do not.
%
%   OPENING A PROJECT HERE TOUCHES THE SOURCE TREE, unlike the sandboxed runners that
%   share openMatlabProject. This one runs in the user's working copy: the project's
%   startup code runs there, its cache folder is a real folder in it, and MATLAB may
%   rewrite the project's own bookkeeping under resources/. Read `git status` afterwards,
%   not only the emitted file.
%
%   IT RUNS AGAINST THE SOURCE TREE, not a build sandbox: the files it is looking for are
%   by definition the ones nobody has declared yet, so nothing stages them where a build
%   action could see them. That is why this is a `bazel run` helper and not a build rule.
%
%   IT IS A STARTING POINT, NOT AN ANSWER, AT EVERY DEPTH. At `static`, a script a
%   callback reaches through a filename it BUILDS AT RUN TIME is invisible, and so is
%   data reached the same way. Past `static` a run observes the files THIS configuration
%   reached, so a different variant, target or parameter set can still read a file that is
%   not here. The emitted header says which applies; code generation's own `inputs` list
%   records what was actually read, indirection included.
%
%   Files outside the workspace are SKIPPED, with a line on stdout naming each one:
%   nothing outside the workspace has a label. A file inside the workspace but in no Bazel
%   package is skipped the same way. depsCommon owns that filtering.
%
%   model_deps('--selftest') asserts this file's own local helpers and returns, touching
%   no model and writing nothing. It returns before the license preflight and before
%   anything could open a project, so it runs with no model, no project and no Simulink.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        modelRel
        workspaceRoot = ''
        outRel = ''
        symbol = ''
        label = ''
        projectRel = ''
        depth = 'compile'
        setupName = ''
        codeTarget = ''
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
        depth = 'compile';
    end
    depth = validateDepth(depth, label);
    codeTarget = validateCodeTarget(codeTarget, depth, label);

    % Licensing first, and in two stages. Simulink Coder is checked here because the
    % question needs nothing but a license server; Embedded Coder cannot be answered
    % yet, because whether it is needed AT ALL is a property of the model. Doing this
    % half up front is what keeps a licensing failure from arriving after a minute of
    % compiling.
    depsCommon.requireProduct(label, depth, 'Simulink', 'Simulink', 'load_system', ...
        [' Every depth of a model target needs it - the static analysis reads the ' ...
         'model too.']);
    if strcmp(depth, 'codegen')
        depsCommon.requireProduct(label, depth, 'Simulink Coder', 'Real-Time_Workshop', ...
            'slbuild', ...
            [' Set depth = "compile" instead - the list will be shorter, and its ' ...
             'header will say so.']);
    end

    root = depsCommon.resolveRoot(workspaceRoot);
    modelAbs = [root '/' depsCommon.slashes(modelRel)];
    if ~isfile(modelAbs)
        error('rules_matlab:modelDeps:noModel', 'No model to analyse at "%s".', modelAbs);
    end
    [modelDir, modelName] = fileparts(modelAbs);

    % The project, when the model belongs to one, is opened HERE: after the model path
    % is resolved and before the cd and the addpath below. Three reasons, worst
    % breakage first:
    %
    %   * PROJECTABS is built while ROOT is still the anchor, because projectRel arrives
    %     workspace-relative exactly as modelRel does. Resolve it after the cd and it
    %     names a path under the model's folder instead.
    %   * a project applies its own path folders as it opens, and putting the model's
    %     folder there first makes it report that it found its own folders already
    %     present — the same warning run_simulink_codegen.m goes out of its way to avoid.
    %   * openMatlabProject makes the project root the current directory and puts it
    %     back as it returns, so opening it before the cd leaves one directory to
    %     restore rather than two nested ones.
    %
    % The project stays open across the cd: a cd does not touch the MATLAB path, and
    % nothing a project puts in place is derived from the current directory.
    projectAbs = '';
    if ~isempty(projectRel)
        projectAbs = [root '/' depsCommon.slashes(projectRel)];
        if ~isfile(projectAbs)
            % Checked here rather than left to openMatlabProject, whose message names
            % "this action's inputs" — the right diagnosis for the three sandboxed
            % runners and the wrong one for this, where nothing is staged and a path
            % that does not resolve is simply not in the source tree.
            error('rules_matlab:modelDeps:noProject', ...
                'No project file at "%s".', projectAbs);
        end
        openMatlabProject(projectAbs);
    end

    % Analyse from the model's own folder, with that folder on the path. This is the
    % context a Simulink user has when they open the model, and the analysis resolves
    % callback scripts relative to it — run it from anywhere else and a dependency
    % that is really there reads as missing.
    %
    % Kept even with a project open, and not redundant: a file can be IN a project
    % without its folder being on the project's path, which is a per-folder choice the
    % project's author makes. It is a no-op when the project put the folder there
    % already.
    restoreDir = cd(modelDir);
    cleanupDir = onCleanup(@() cd(restoreDir));
    addpath(modelDir);

    % Once, before the whole ladder: nothing between the rungs clears the base workspace,
    % so re-running it per rung would only repeat its side effects. The rule refuses it at
    % depth 'static', where nothing it binds could change what the analysis reports.
    if ~isempty(setupName)
        runSetup(setupName);
    end

    % Rung one, and it runs at every depth. Its failure is fatal even when a deeper rung
    % would have produced a list on its own: the two answers are unioned, so losing this
    % one silently drops the variants a run did not take.
    files = dependencyList(modelName);
    if ~strcmp(depth, 'static')
        files = [files, deeperRungs(modelAbs, modelName, depth, codeTarget, label, root)];
    end

    % Two paths are an ATTRIBUTE of the target rather than a candidate for its list: the
    % model itself, and the project's `.prj`. A .prj in `srcs` would also be declared
    % WITHOUT its resources/ tree, which is the one failure openMatlabProject spells out
    % at length.
    skipSilently = {modelAbs};
    if isempty(projectAbs)
        resourcesDir = '';
    else
        skipSilently{end + 1} = projectAbs;
        resourcesDir = depsCommon.definitionTree(projectAbs);
    end

    labels = depsCommon.toLabels(files, root, skipSilently, resourcesDir);
    [title, caveat] = listHeader(modelName, depth, ~isempty(setupName), codeTarget);
    depsCommon.write(root, outRel, labels, symbol, title, label, caveat);
end

function depth = validateDepth(depth, label)
% DEPTH as a char, or an error naming the rungs a model target has.
%
% DUPLICATED FROM deps.bzl DELIBERATELY. The rule validates at analysis time, which is
% where a mistake in a BUILD file should surface — before any MATLAB starts. This
% validates at run time, which is where a hand-run of this file surfaces one. Neither is
% redundant, because the two have different callers.
    if isstring(depth) && isscalar(depth)
        depth = char(depth);
    end
    if ~ischar(depth)
        error('rules_matlab:modelDeps:badDepth', ...
            '%s: depth must be a char row vector, not a %s.', label, class(depth));
    end
    if ~ismember(depth, {'static', 'compile', 'codegen'})
        error('rules_matlab:modelDeps:badDepth', ...
            ['%s: depth = "%s" is not a rung of a model target''s ladder. It has ' ...
             '"static" (nothing executed), "compile" (an update-diagram compile) or ' ...
             '"codegen" (a full slbuild).'], label, depth);
    end
end

function codeTarget = validateCodeTarget(codeTarget, depth, label)
% codeTarget as a char, '' when unset, or an error. Duplicated from deps.bzl for the
% same reason as validateDepth.
    if isstring(codeTarget) && isscalar(codeTarget)
        codeTarget = char(codeTarget);
    end
    if isempty(codeTarget)
        codeTarget = '';
        return;
    end
    if ~ischar(codeTarget) || ~ismember(codeTarget, {'top_model', 'model_reference'})
        error('rules_matlab:modelDeps:badCodeTarget', ...
            '%s: code_target must be "top_model" or "model_reference".', label);
    end
    if ~strcmp(depth, 'codegen')
        error('rules_matlab:modelDeps:badCodeTarget', ...
            ['%s: code_target does nothing at depth = "%s": only depth = "codegen" ' ...
             'runs slbuild.'], label, depth);
    end
end

function files = deeperRungs(modelAbs, modelName, depth, codeTarget, label, root)
% Everything past `static`: load the model, compile it, and at `codegen` build it,
% returning the workspace files each rung made MATLAB open.
%
% A FUNCTION OF ITS OWN so that its cleanups are ORDERED with respect to the caller's.
% Two onCleanup objects live here — one puts the current directory back and removes the
% scratch tree, the other closes the model — and MATLAB clears a function's locals as it
% returns, so both have finished before the caller resumes. Left in model_deps they would
% be cleared alongside its own `cd` restore in an order nothing guarantees, and one of the
% two orders leaves the process sitting in a directory that has just been deleted.
    stagedDir = fileparts(depsCommon.slashes(mfilename('fullpath')));

    origDir = pwd;
    scratch = depsCommon.enterScratch();
    cleanupScratch = onCleanup(@() depsCommon.leaveScratch(origDir, scratch));

    % SCRATCH is in SKIPDIRS as well as being outside the workspace, which already
    % excludes it. Belt and braces on purpose: TMPDIR is the caller's environment, and a
    % TMPDIR that happened to sit inside the workspace would otherwise put an `slprj/`
    % this tool created into the `srcs` it emits.
    skipDirs = {stagedDir, scratch};

    % By absolute path, not by name. The project's path may well carry another model of
    % this name — that is exactly the ambiguity a project exists to resolve — and the
    % target named one file.
    load_system(modelAbs);
    cleanupModel = onCleanup(@() closeSilently(modelName));

    files = compileRung(modelName, label, root, skipDirs);
    if strcmp(depth, 'codegen')
        files = [files, codegenRung(modelName, codeTarget, label, root, skipDirs)];
    end
end

function runSetup(setupName)
% Run the rule-written `setup` script, in the base workspace.
%
% evalin('base', ...) rather than run() or feval(): a script's assignments land in the
% workspace it is invoked from. The wrapper copied the script into a directory it has
% already addpath'd, so the NAME resolves.

    % The caller cd'd to the model's folder and restores only on its own exit, so a setup
    % that cd's away would leave dependencyList and deeperRungs anchored in the wrong
    % place. Put it back here instead.
    here = pwd;
    restoreDir = onCleanup(@() cd(here)); %#ok<NASGU>

    setupFile = which(setupName);
    if isempty(setupFile)
        error('rules_matlab:modelDeps:setupMissing', ...
            ['The `setup` script "%s" is not on the MATLAB path.\n' ...
             'It is staged by the wrapper this target generates; running the ' ...
             'generated script by hand skips that step.'], setupName);
    end

    % Cleared first so what comes back belongs to this setup. Reprinted under a banner
    % because `matlab -batch` exits 0 on a warning.
    lastwarn('');
    try
        evalin('base', setupName);
    catch ME
        error('rules_matlab:modelDeps:setupFailed', ...
            ['The `setup` script "%s" failed:\n  %s\n' ...
             'It runs before the model is read, so no list was written.'], ...
            setupFile, getReport(ME, 'extended'));
    end
    warnMsg = lastwarn();
    if ~isempty(warnMsg)
        fprintf('### `setup` ("%s") warned: %s\n', setupFile, warnMsg);
    end
end

function files = compileRung(modelName, label, root, skipDirs)
% An update-diagram compile, and back out of it again, then collect.
%
% THE PAIRING IS THE WHOLE RISK. A model left in a compiled state cannot be closed, so
% the matching 'term' goes in an onCleanup declared BEFORE the compile: an error anywhere
% in between would otherwise leave the session unable to clean up after itself, and what
% the user reads would be a complaint about closing a model rather than the failure that
% caused it. A 'term' on a model that never compiled is what termSilently swallows.
%
% THE COLLECTION IS INSIDE THIS FUNCTION, before the 'term', because what this rung
% contributes is what the compile opened. Nothing unloads on 'term', so collecting after
% it would give the same answer today — but that is a property of Simulink's bookkeeping
% and not something this file should depend on.
    cleanupTerm = onCleanup(@() termSilently(modelName));
    try
        feval(modelName, [], [], [], 'compile');
    catch err
        error('rules_matlab:modelDeps:compileFailed', ...
            ['%s: depth = "compile" could not compile "%s":\n  %s\n' ...
             'A model that has never been built can fail here for reasons that have ' ...
             'nothing to do with its file list. Set depth = "static" to get the list ' ...
             'without running anything - it will be shorter, and its header will say ' ...
             'so.'], label, modelName, getReport(err, 'extended'));
    end
    files = depsCommon.observedFiles(root, skipDirs);
end

function files = codegenRung(modelName, codeTarget, label, root, skipDirs)
% A full `slbuild`, and the two preconditions that can only be checked once the model is
% loaded.
%
% EMBEDDED CODER IS CHECKED HERE, not up front alongside Simulink Coder, because whether
% it is needed is a property of the model: an `ert.tlc` target needs it, a `grt.tlc`
% target does not. Answering that is a `get_param`. No probe is passed, because Embedded
% Coder has no one entry point whose absence is diagnostic the way `slbuild` is for
% Simulink Coder.
%
% GENCODEONLY IS CHECKED AND NOT SET, for the reason run_simulink_codegen.m gives at
% greater length: a model configured to build sends slbuild into make, which needs a C
% toolchain no depth of this rule is entitled to assume. Setting it would be worse HERE
% than there — this runs in the user's working copy, and the setting can live in a
% configuration set inside a data dictionary, so "set it and put it back" is a write to
% a file nobody asked us to touch.
    if strcmp(get_param(modelName, 'SystemTargetFile'), 'ert.tlc')
        depsCommon.requireProduct(label, 'codegen', 'Embedded Coder', ...
            'RTW_Embedded_Coder', '', ...
            sprintf([' Model "%s" targets ert.tlc, which is Embedded Coder''s. Set ' ...
                     'depth = "compile" instead - the list will be shorter, and its ' ...
                     'header will say so.'], modelName));
    end
    requireGenerateCodeOnly(modelName, label);
    asReference = strcmp(codeTarget, 'model_reference');
    try
        % The reference build is not a superset of the top-model build, so the target
        % is the one the matching simulink_codegen declares.
        if asReference
            slbuild(modelName, 'ModelReferenceCoderTarget');
        else
            slbuild(modelName);
        end
    catch err
        if asReference
            how = ' as a referenced model';
        else
            how = '';
        end
        error('rules_matlab:modelDeps:codegenFailed', ...
            ['%s: depth = "codegen" could not generate code for "%s"%s:\n  %s\n' ...
             'Set depth = "compile" to stop one rung short - the list will be ' ...
             'shorter, and its header will say so.'], ...
            label, modelName, how, getReport(err, 'extended'));
    end
    files = depsCommon.observedFiles(root, skipDirs);
end

function requireGenerateCodeOnly(modelName, label)
% Refuse to slbuild a model configured to BUILD rather than to generate code only.
%
% simulink_codegen asserts the same setting on the same models, so a target that fails here
% would have failed there — this is that requirement arriving earlier, from the tool whose
% job is to prepare the `srcs` that target needs.
    if strcmpi(get_param(modelName, 'GenCodeOnly'), 'on')
        return;
    end
    error('rules_matlab:modelDeps:notGenerateOnly', ...
        ['%s: depth = "codegen" needs model "%s" to be configured to GENERATE CODE ' ...
         'ONLY, and it is configured to build.\n' ...
         'A build runs make, which needs a C toolchain no depth of this rule is ' ...
         'entitled to assume; simulink_codegen requires the same setting, so this is ' ...
         'that requirement arriving early.\n' ...
         'Set "Generate code only" in Configuration Parameters > Code Generation ' ...
         '(GenCodeOnly = ''on'') and save the model, or set depth = "compile".'], ...
        label, modelName);
end

function termSilently(modelName)
    try
        feval(modelName, [], [], [], 'term');
    catch
        % Never compiled, or already terminated: there is nothing to undo, and this runs
        % from an onCleanup where an error would replace the real one.
    end
end

function closeSilently(modelName)
    try
        close_system(modelName, 0);
    catch
        % Best effort. The 0 discards changes rather than prompting - a compile can leave
        % a model dirty, and a `-batch` MATLAB has nobody to ask.
    end
end

function list = dependencyList(modelName)
% dependencies.fileDependencyAnalysis for MODELNAME as a cellstr of char paths.
% Normalized here because the return type has varied across releases.
%
% Failure is an error rather than an empty list. A helper that quietly wrote an
% empty `srcs` would look like it had done its job.
    try
        raw = dependencies.fileDependencyAnalysis(modelName);
    catch err
        error('rules_matlab:modelDeps:dependencyAnalysisFailed', ...
            ['Could not determine what "%s" reads: dependencies.' ...
             'fileDependencyAnalysis failed with\n  %s'], ...
            modelName, getReport(err, 'extended'));
    end
    if isstring(raw)
        raw = cellstr(raw);
    elseif ischar(raw)
        raw = {raw};
    elseif ~iscell(raw)
        raw = {};
    end
    list = {};
    for i = 1:numel(raw)
        if ~isempty(raw{i})
            list{end + 1} = char(raw{i});   %#ok<AGROW>
        end
    end
end

function [title, caveat] = listHeader(modelName, depth, hasSetup, codeTarget)
% The emitted file's own account of what it is and what it is missing.
%
% IT LIVES HERE RATHER THAN IN depsCommon because the three subjects' caveats are not
% variations on one sentence. This list is incomplete in a way the first build then
% corrects; simulink_test_deps's is incomplete in a way NOTHING corrects, because what is
% missing from it are names and not paths; advisor_deps's is incomplete in a way only a
% DIFFERENT CHECK SELECTION would change. A reader given the wrong one goes looking in
% the wrong place, so no one file can own all three.
%
% THE DEPTH IS IN THE TITLE as well as in the caveat. A reader who sees only the first
% line of a diff needs to be able to tell a `static` list from a `codegen` one, because
% the two are equally well-formed and one is much weaker.
%
% A SETUP IS IN THE TITLE for the same reason: two lists of one model under two different
% setups are equally well-formed and describe different configurations.
    arguments
        modelName
        depth
        hasSetup = false
        codeTarget = ''
    end
    if hasSetup
        title = sprintf( ...
            ['Dependencies of %s at depth "%s", with a `setup`. ' ...
             'GENERATED FILE - review, then commit.'], modelName, depth);
        setupLines = [ ...
            {''}; ...
            {'A `setup` on the target bound the state this was analysed under, so this'; ...
             'list describes the configuration that setup selected. The `bazel run` line'; ...
             'above regenerates it under the same one.'}];
    else
        title = sprintf( ...
            'Dependencies of %s at depth "%s". GENERATED FILE - review, then commit.', ...
            modelName, depth);
        setupLines = {};
    end
    % Only the non-default target is recorded, so existing lists keep their header.
    if strcmp(codeTarget, 'model_reference')
        targetLines = { ...
            ''; ...
            'The codegen rung built the model as a referenced model'; ...
            '(`code_target = "model_reference"`), the way its `simulink_codegen` does.'};
    else
        targetLines = {};
    end
    caveat = [ ...
        depsCommon.depthLines(depth); ...
        {''}; ...
        depthCaveat(depth); ...
        {''}; ...
        {'This is a `srcs` list. It records what the MODEL depends on, which is not'; ...
         'the same as everything the target must declare: a referenced model and its'; ...
         'data arrive through a `deps` edge, and belong to the target that generates'; ...
         'them.'}; ...
        setupLines; ...
        targetLines];
end

function lines = depthCaveat(depth)
% What is still missing at DEPTH, and what would find it.
%
% ONE PARAGRAPH PER RUNG rather than one hedged paragraph for all three. The paragraphs do
% not say the same thing more or less strongly - they send the reader somewhere different.
% At `static` what is missing is indirection, and a build finds it. At `codegen` nothing
% more can be observed from here, and what is missing is the configurations this run did
% not take, which no depth of this tool will ever reach.
    switch depth
        case 'static'
            lines = { ...
                'STATIC ANALYSIS ONLY, so this is a starting point and not a complete'; ...
                'list: a file reached through a name built at run time cannot appear'; ...
                'here. Raise depth to "compile" to add what the model actually binds,'; ...
                'or once the model builds, the `inputs` list in its build facts reports'; ...
                'what code generation read, indirection included - check this against'; ...
                'that.'};
        case 'compile'
            lines = { ...
                'The static closure PLUS every workspace file an update-diagram compile'; ...
                'opened, so a dependency reached through a name built at run time is'; ...
                'here if the compile reached it. What is still missing is the'; ...
                'code-generation side''s own MATLAB code: an S-function''s'; ...
                '`rtwmakecfg.m` and a target''s build hooks are loaded by `slbuild` and'; ...
                'by nothing before it. Raise depth to "codegen" for those, or check this'; ...
                'against the `inputs` list in the model''s build facts.'};
        otherwise
            lines = { ...
                'The static closure PLUS everything a compile and a full `slbuild`'; ...
                'opened, which is the most this rule can observe. Observed means LOADED,'; ...
                'so a file the code generator only READS is here only if the static'; ...
                'closure named it: a `.tlc` is interpreted by TLC and never loaded by'; ...
                'MATLAB. Nor is this a guarantee - a run records the files THIS'; ...
                'configuration reached, so another target, another active variant or'; ...
                'another set of parameters can read a file that is not here. The'; ...
                '`inputs` list in the model''s build facts remains the authority - check'; ...
                'this against that.'};
    end
end

function selfTest()
% Assertions over this file's pure helpers. Errors propagate, which is the whole verdict:
% the test rule reads the exit code and nothing else.
%
% TWO HELPERS, because that is all this file has that runs without Simulink: the rungs need
% a model and the filtering belongs to depsCommon, which asserts its own. What is worth
% pinning is that every depth's header sends a reader to `srcs` and to the build facts —
% the two things a model list is corrected by — that it names its own depth, and that it
% does NOT carry the test file's caveat, which would send them looking for a path that was
% never recorded.
    for rung = {'static', 'compile', 'codegen'}
        depth = rung{1};
        [title, caveat] = listHeader('MyModel', depth);
        assert(contains(title, 'MyModel'), 'rules_matlab:modelDeps:selfTest', ...
            'the title must name the model the list is for.');
        % The title carries the depth too, because a one-line diff is often all a
        % reviewer sees of a regenerated file.
        assert(contains(title, depth), 'rules_matlab:modelDeps:selfTest', ...
            'the title of a "%s" list must say so.', depth);
        text = strjoin(caveat, newline);
        assert(contains(text, sprintf('DEPTH REACHED: %s', depth)), ...
            'rules_matlab:modelDeps:selfTest', ...
            'the caveat of a "%s" list must record the rung it reached.', depth);
        assert(contains(text, 'srcs'), 'rules_matlab:modelDeps:selfTest', ...
            'the "%s" caveat must say which attribute this list is for.', depth);
        assert(contains(text, 'build facts'), 'rules_matlab:modelDeps:selfTest', ...
            'the "%s" caveat must name the list that corrects this one.', depth);
        assert(~contains(text, 'FRAGMENT'), 'rules_matlab:modelDeps:selfTest', ...
            'the model caveat has picked up the test file''s; they are not interchangeable.');
    end
    % `static` is the only rung that ran nothing, so it is the only caveat entitled to
    % claim so. A deeper list wearing this sentence would understate itself, and someone
    % would raise a depth that was already raised.
    [~, staticCaveat] = listHeader('MyModel', 'static');
    assert(contains(strjoin(staticCaveat, newline), 'STATIC ANALYSIS ONLY'), ...
        'rules_matlab:modelDeps:selfTest', ...
        'the "static" caveat must say that nothing was executed.');
    for rung = {'compile', 'codegen'}
        [~, deepCaveat] = listHeader('MyModel', rung{1});
        assert(~contains(strjoin(deepCaveat, newline), 'STATIC ANALYSIS ONLY'), ...
            'rules_matlab:modelDeps:selfTest', ...
            'the "%s" caveat claims nothing was executed, and something was.', rung{1});
    end

    % A setup belongs in the TITLE and in the caveat, and must appear in neither when
    % there was none: two lists of one model under two setups are equally well-formed,
    % and a reader seeing one line of a diff has only the title to go on.
    [plainTitle, plainCaveat] = listHeader('MyModel', 'compile', false);
    [setupTitle, setupCaveat] = listHeader('MyModel', 'compile', true);
    assert(~contains(plainTitle, 'setup') && ...
           ~contains(strjoin(plainCaveat, newline), 'setup'), ...
        'rules_matlab:modelDeps:selfTest', ...
        'a list with no setup must not mention one.');
    assert(contains(setupTitle, 'setup'), 'rules_matlab:modelDeps:selfTest', ...
        'the title must say a setup shaped this list.');
    assert(contains(strjoin(setupCaveat, newline), 'configuration that setup selected'), ...
        'rules_matlab:modelDeps:selfTest', ...
        'the caveat must say the list describes one configuration.');
    % Omitting the argument is the hand-run case, and must behave as "no setup".
    assert(strcmp(listHeader('MyModel', 'compile'), plainTitle), ...
        'rules_matlab:modelDeps:selfTest', ...
        'listHeader must default to no setup when the argument is omitted.');

    % validateDepth. A string arrives from a hand-run, a char from the rule; both are
    % accepted, and anything that is not a rung is refused by NAME - "run" is a real rung
    % of the other two ladders, which is exactly the mistake worth a clear message.
    assert(strcmp(validateDepth('codegen', '//x:y'), 'codegen'), ...
        'rules_matlab:modelDeps:selfTest', 'validateDepth rejected a real rung.');
    assert(strcmp(validateDepth("compile", '//x:y'), 'compile'), ...
        'rules_matlab:modelDeps:selfTest', 'validateDepth did not accept a string.');
    try
        validateDepth('run', '//x:y');
        error('rules_matlab:modelDeps:selfTest', ...
            'validateDepth accepted "run", which no model target has.');
    catch err
        assert(strcmp(err.identifier, 'rules_matlab:modelDeps:badDepth'), ...
            'rules_matlab:modelDeps:selfTest', ...
            'a bad depth must fail as :badDepth, got %s.', err.identifier);
        assert(contains(err.message, 'static') && contains(err.message, 'codegen'), ...
            'rules_matlab:modelDeps:selfTest', ...
            'the bad-depth message must name the rungs this mode does have.');
    end

    % validateCodeTarget: unset stays '', both targets pass at codegen, and a target is
    % refused where no rung would use it.
    assert(isempty(validateCodeTarget('', 'codegen', '//x:y')), ...
        'rules_matlab:modelDeps:selfTest', 'an unset code_target must stay unset.');
    assert(strcmp(validateCodeTarget("model_reference", 'codegen', '//x:y'), ...
                  'model_reference'), ...
        'rules_matlab:modelDeps:selfTest', 'validateCodeTarget did not accept a string.');
    for bad = {{'reference', 'codegen'}, {'model_reference', 'compile'}}
        try
            validateCodeTarget(bad{1}{1}, bad{1}{2}, '//x:y');
            error('rules_matlab:modelDeps:selfTest', ...
                'validateCodeTarget accepted "%s" at depth "%s".', bad{1}{:});
        catch err
            assert(strcmp(err.identifier, 'rules_matlab:modelDeps:badCodeTarget'), ...
                'rules_matlab:modelDeps:selfTest', ...
                'a bad code_target must fail as :badCodeTarget, got %s.', err.identifier);
        end
    end

    % A reference build is named in the caveat; the default target leaves the header as
    % it was.
    [~, refCaveat] = listHeader('MyModel', 'codegen', false, 'model_reference');
    [~, topCaveat] = listHeader('MyModel', 'codegen', false, 'top_model');
    [~, unsetCaveat] = listHeader('MyModel', 'codegen', false);
    assert(contains(strjoin(refCaveat, newline), 'referenced model'), ...
        'rules_matlab:modelDeps:selfTest', ...
        'the caveat must say the model was built as a referenced model.');
    assert(isequal(topCaveat, unsetCaveat), 'rules_matlab:modelDeps:selfTest', ...
        'code_target = "top_model" must leave the header as an unset one does.');

    disp('model_deps: selftest passed');
end
