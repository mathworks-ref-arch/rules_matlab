function run_simulink_test(testFile, projectPath, slxcFiles, setupScript, modelDirs)
%run_simulink_test - Run a Simulink Test file under Bazel and report results
%   run_simulink_test(testFile) loads the Simulink Test file at testFile (a .mldatx
%   authored in the Test Manager), runs every test case in it, and fails (nonzero exit,
%   via error()) if any case fails or is incomplete, or if the file holds no case. When
%   Bazel provides XML_OUTPUT_FILE (it does for `bazel test`), a JUnit XML report is
%   written there so results surface in Bazel's test summary and CI dashboards.
%
%   run_simulink_test(testFile, projectPath) opens the MATLAB project defined by the
%   .prj at projectPath first. A .mldatx names its model and harnesses by NAME, so a
%   test whose files live in the folders a project puts on the path needs the project
%   open before the suite loads.
%
%   run_simulink_test(testFile, projectPath, slxcFiles) additionally copies each .slxc
%   named in slxcFiles (a cell array of paths; default {}) into the Simulink cache
%   folder this runner configures below, before the suite runs. A .slxc is Simulink's
%   transport for a model's already-built artifacts, and the one worth staging is a
%   referenced model's SIMULATION TARGET: a harness that simulates a hierarchy whose
%   children are referenced in Accelerator mode has to have each child's <model>_msf
%   MEX before it can step, and without the cache file every test action compiles that
%   MEX again from scratch. Pass {} (or omit it) to build everything in-action.
%
%   run_simulink_test(..., slxcFiles, setupScript, modelDirs) also adds modelDirs,
%   folders joined with ';', to the MATLAB path: those of the files in the runfiles
%   found by name (models, libraries, dictionaries, S-functions, scripts, MAT-files)
%   outside testFile's folder. Pass setupScript as '' to skip it.
%
%   Reporting uses the built-in MATLAB unit-test framework, NOT hand-rolled XML and NOT
%   sltest.testmanager.report. A .mldatx loads directly as a matlab.unittest test suite
%   (TestSuite.fromFile), and running it through a TestRunner with
%   XMLPlugin.producingJUnitFormat emits standards JUnit that Bazel parses natively -
%   one MathWorks-maintained code path for both the run and the report, with per-case
%   results and failure detail. sltest.testmanager.report produces human report
%   DOCUMENTS only (pdf / docx / zip): it rejects a FileFormat='junit' argument and a
%   .xml destination, so it cannot emit machine-readable JUnit.
%
%   This is the launcher -> MATLAB seam the simulink_test rule drives, on the same
%   contract as matlab_run and run_simulink_codegen.m: invoked in a hermetic action with
%   one MATLAB statement as argv[1], inside the digest-pinned image on the container/RBE
%   path. The rule builds the statement
%       addpath('<runner_dir>'); run_simulink_test('<testfile>', '<prj>', {'<slxc>',..})
%   at wrapper runtime, resolving testFile (and every other path in it) from runfiles so
%   they are reachable whether the test tree is materialized (Linux) or manifest-only
%   (Windows).
%
%   Contract (kept stable so the Bazel side never changes):
%     * load exactly testFile and run it (the model + data it references are
%       staged as runfiles / on the MATLAB path by the rule), from a copy of it and
%       its neighbouring files in the action's temp directory, so the only project
%       open is the one projectPath names;
%     * write JUnit to XML_OUTPUT_FILE when that env var is set;
%     * exit nonzero on any test failure so the Bazel test target goes red.
%
%   Test Manager execution needs a licensed MATLAB with Simulink Test installed,
%   wherever the action runs. The INSTALLED half is checked before anything loads
%   (requireSimulinkTest below), because the framework reports its absence as the
%   .mldatx being an unsupported FILE and never mentions the product. The LICENSED
%   half is not checked here: a licensing failure already names what it is about.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        testFile
        projectPath = ''
        slxcFiles = {}
        setupScript = ''
        modelDirs = ''
    end

    if ~isfile(testFile)
        error('rules_matlab:simulink_test:missingFile', ...
            'Simulink Test file not found: %s', testFile);
    end
    if ~iscell(slxcFiles)
        error('rules_matlab:simulink_test:badSlxcList', ...
            'slxcFiles must be a cell array of paths to .slxc files.');
    end

    % Then the one question about the MACHINE rather than the arguments, asked before
    % anything slow runs and before anything else can confuse the diagnosis: without
    % Simulink Test installed, the suite fails with a message about the FILE. See
    % requireSimulinkTest below.
    requireSimulinkTest(testFile);

    % Both paths arrive relative to the directory this runner started in, and
    % opening a project changes directory (it is put back, but the suite may move
    % again), so they are anchored to the entry cwd once, up front.
    testFile = abspath(testFile);

    % The staged cache files are anchored here too, for the same reason and in the same
    % place: they are consulted well below, after the project has opened, and by then a
    % relative path would be resolved against whatever directory that left behind.
    for k = 1:numel(slxcFiles)
        slxcFiles{k} = abspath(slxcFiles{k});
    end
    otherDirs = {};
    if ~isempty(modelDirs)
        otherDirs = cellfun(@abspath, strsplit(modelDirs, ';'), 'UniformOutput', false);
    end

    % The project, if there is one, comes FIRST: it puts the project's folders on
    % the MATLAB path, which is how the .mldatx resolves the model and harnesses
    % it names, and it runs the project's startup code before anything loads.
    if ~isempty(projectPath)
        openMatlabProject(abspath(projectPath));
    end

    % The folders of the other files in the runfiles that are found by name: a model, a
    % library or a data dictionary in another package is found only with its folder on
    % the path. Before the test file's own, which stays on top.
    if ~isempty(otherDirs)
        addpath(otherDirs{:});
    end

    % The model + supporting data referenced by the .mldatx are staged next to
    % it (or listed in `data`); make that folder resolvable on the MATLAB path.
    % Redundant when a project already put it there, and a no-op in that case.
    testDir = fileparts(testFile);
    if ~isempty(testDir)
        addpath(testDir);
    end

    % Contain Simulink's working output. Simulating a harness that contains
    % Stateflow or a model reference BUILDS first, and both the build and the cache
    % land wherever CacheFolder points — by default the current directory, and for a
    % project whatever the project sets, which is normally a folder INSIDE the
    % project. Under Bazel that is the staged tree, so redirect both folders into
    % the action's own temp directory: nothing is written into the staged inputs,
    % and the build paths stay short. This has to run AFTER the project is opened,
    % because opening one applies the project's own settings.
    % A subfolder of the temp directory, not the temp directory itself: Simulink
    % rejects a CacheFolder that CONTAINS the system temporary folder ("System
    % temporary folder ... is a subfolder of 'CacheFolder', which is not supported").
    scratchDir = fullfile(actionTempDir(), 'slcache');
    Simulink.fileGenControl('set', 'CacheFolder', scratchDir, ...
        'CodeGenFolder', scratchDir, 'createDir', true);

    % As Simulink spells them, before the setup and the suite can move them: the setup
    % check and the warning after the run both compare against this.
    pinnedFolders = struct( ...
        'CacheFolder', Simulink.fileGenControl('get', 'CacheFolder'), ...
        'CodeGenFolder', Simulink.fileGenControl('get', 'CodeGenFolder'));

    % Now that the cache folder exists — which is what 'createDir' above is for, and the
    % reason this cannot be done any earlier — seed it with whatever the rule staged.
    seedSimulinkCache(scratchDir, slxcFiles);

    % Before the suite loads, which is this runner's equivalent of "before the model
    % loads" - it never calls load_system itself. A Test Manager case that overrides the
    % same variable is applied per case afterwards and WINS; see the attribute's doc.
    %
    % The setup is checked against the folder AS SIMULINK REPORTS IT, not scratchDir: on
    % Windows TEMP carries Bazel's lower-cased spelling (C:\users\...), Simulink returns
    % the on-disk case (C:\Users\...), and strcmp would call one folder two.
    if ~isempty(setupScript)
        runSetup(abspath(setupScript), pinnedFolders.CacheFolder);
    end

    import matlab.unittest.TestSuite
    import matlab.unittest.TestRunner
    import matlab.unittest.plugins.XMLPlugin

    % Run the suite from a copy of the file, in the action's temp directory. A
    % .mldatx that sits inside a MATLAB project gives its suite a shared
    % ProjectFixture whose ProjectFolder is derived from WHERE THE FILE IS, and
    % MATLAB loads at most one project at a time. Under Bazel a staged input can
    % resolve back to the folder it was staged from, so that fixture tries to load a
    % second copy of the project this action has already opened, and every case
    % errors before it starts:
    %
    %   Error occurred in matlab.unittest.fixtures.ProjectFixture.
    %   'MATLAB:unittest:ProjectFixture:DifferentProjectCurrentlyLoaded'
    %   Unable to load the project located at '...' because project '...' is
    %   currently loaded.
    %
    % From a folder that is in no project there is no fixture, and the project named
    % by the rule stays the only one open.
    %
    % The file's neighbours are copied with it, because a test case reaches its
    % external data — input and baseline spreadsheets — relative to the test file, not
    % through the MATLAB path. Files only: what a case reaches any other way (its
    % model, its harnesses, a dictionary) it finds on the path the project sets up.
    suiteDir = fullfile(actionTempDir(), 'sltest');
    if ~isfolder(suiteDir)
        mkdir(suiteDir);
    end
    neighbours = dir(fullfile(testDir, '*'));
    for k = 1:numel(neighbours)
        if ~neighbours(k).isdir
            copyfile(fullfile(testDir, neighbours(k).name), suiteDir);
        end
    end
    [~, testName, testExt] = fileparts(testFile);
    suiteFile = fullfile(suiteDir, [testName testExt]);

    % A .mldatx loads as a matlab.unittest suite: one Test per Test Manager
    % case. Running it via the framework executes the Simulink Test exactly as
    % the Test Manager would (Test Manager builds on this framework), while
    % giving us the framework's native JUnit reporter.
    suite = TestSuite.fromFile(suiteFile);

    % A suite of no cases runs nothing and would pass the verdict below.
    if isempty(suite)
        error('rules_matlab:simulink_test:noTestCases', ...
            'No Simulink Test case was found in %s, so nothing ran.', testFile);
    end

    runner = TestRunner.withTextOutput();

    % Emit JUnit only when Bazel asks for it. XMLPlugin.producingJUnitFormat is
    % the MathWorks-supported machine-readable reporter — it writes the
    % testsuites/testcase/failure shape Bazel consumes, with per-case timing and
    % failure diagnostics, so there is no hand-rolled XML to keep in step with
    % release-specific result-set shapes.
    xmlOut = getenv('XML_OUTPUT_FILE');
    if ~isempty(xmlOut)
        runner.addPlugin(XMLPlugin.producingJUnitFormat(xmlOut));
    end

    results = runner.run(suite);

    % Warned, not failed: the results stand. Before the verdict, so a failing run that
    % the move explains still prints it.
    warnIfFoldersMoved(pinnedFolders);

    % Verdict straight from the framework: any non-passing test (failed OR
    % incomplete — an incomplete test is not Passed) turns the Bazel target red.
    if any(~[results.Passed])
        nFailed = nnz(~[results.Passed]);
        error('rules_matlab:simulink_test:failed', ...
            '%d Simulink Test case(s) failed or were incomplete in %s', ...
            nFailed, testFile);
    end
end

function requireSimulinkTest(testFile)
% Refuse to start when this MATLAB cannot load a .mldatx as a test suite at all.
%
% WHAT THIS REPLACES. On a MATLAB without Simulink Test, the TestSuite.fromFile call
% below reports the one thing that is NOT wrong:
%
%   Error using matlab.unittest.internal.services.fileextension.FileExtensionService/fulfill
%   "...\controller_tests.mldatx" is not a supported file.
%   ('MATLAB:unittest:TestSuite:UnsupportedFile')
%
% It is thrown from the BASE class of the file-extension service, in MATLAB itself,
% which is why the sentence is about the FILE: the framework has no way to say "the
% component that would have recognized this extension is not installed", so the
% message points at a corrupt or mistyped input — the two things anyone checks first,
% and the two things that are fine. Nothing upstream catches it either: `bazel build`
% on the same target is green, because building a simulink_test only writes its
% wrapper.
%
% THE EXTENSION IS THE WHOLE STORY. `.mldatx` is registered with TestSuite.fromFile by
% exactly one file in the installation,
%   toolbox/stm/stm/matlabunit/+matlab/+unittest/+internal/+services/
%     +fileextension/+located/MLDATXFileExtensionService.m
% and `toolbox/stm` IS Simulink Test — the only `+fileextension/+located` package
% anywhere under `toolbox`. The framework discovers the service by scanning the MATLAB
% path for `+located` packages, so with the product absent there is no registration and
% a .mldatx is just an extension nobody claimed.
%
% THE PROBE IS TWO NAMES, ORed. `sltestmgr` is the probe
% depsCommon.requireProduct is already handed for this product
% (simulink_test_deps.m), and resolves exactly when toolbox/stm/stm is on the path;
% sltest.testmanager.TestFile is a documented class under the same product. Either one
% answering is enough, and both go false in both ways this can degrade — the product
% missing entirely (the message above) and toolbox/stm/stm off the path (fromFile fails
% with :UnrecognizedSuite instead). Two names rather than one because this check sits in
% the hot path of every simulink_test: a probe that went false on a healthy install
% would fail every correctly configured target, which is worse than the bug it is here
% to explain. Rejected alternatives: `exist('sltest.testmanager.load')` is 0 on a
% machine that HAS the product, because `exist` does not resolve a package-qualified
% FUNCTION name (requireProduct's own note says so at length); naming
% MLDATXFileExtensionService directly is the tightest question and the most fragile
% answer, an undocumented internal class; `ver('simulinktest')` reports what is
% INSTALLED where the framework is about to ask what is REACHABLE.
%
% NO LICENSE CHECK, deliberately, where depsCommon.requireProduct tests the license
% before its probe. The asymmetry is the point: a licensing failure already names the
% product it is about ("License checkout failed ... Simulink_Test") and needs no
% translation, while a missing INSTALL is reported as a file-format problem and needs
% one. Asking anyway would add the only way this check could be wrong — a licensing
% subsystem that cannot answer right now, failing a correctly configured target inside
% a build action with nobody watching.
%
% SIMULINK ITSELF IS NOT CHECKED SEPARATELY. Simulink Test cannot be installed without
% it, so one probe covers both, and the next thing that would notice
% (Simulink.fileGenControl) already names what it could not resolve.
%
% ONLY FOR A .mldatx. TestSuite.fromFile accepts several extensions and nothing else it
% accepts needs Simulink Test. The rule's `test` attribute accepts `.mldatx` alone
% today, so keeping the refusal exactly as narrow as the requirement is what stops a
% later widening of that attribute from turning this preflight into a wrong one.
%
% RULES_MATLAB_SKIP_PRODUCT_PREFLIGHT, set to anything, skips the probe. This runs on
% installations nobody here can test, and a guard the ruleset adds should never be the
% only thing standing between a consumer and a build that would otherwise work.
    [~, ~, ext] = fileparts(testFile);
    if ~strcmpi(ext, '.mldatx')
        return;
    end
    if ~isempty(getenv('RULES_MATLAB_SKIP_PRODUCT_PREFLIGHT'))
        return;
    end
    % `exist` with NO type argument, for requireProduct's reason: any nonzero answer
    % means MATLAB can resolve the name, while each typed form misses a category —
    % 'file' is 0 for a built-in, and `sltestmgr` ships as a .p file, which answers 6.
    if exist('sltestmgr') ~= 0 || exist('sltest.testmanager.TestFile') ~= 0   %#ok<EXIST>
        return;
    end
    error('rules_matlab:simulink_test:productNotInstalled', ...
        ['simulink_test cannot run "%s": Simulink Test is not installed in %s.\n' ...
         'Set RULES_MATLAB_SKIP_PRODUCT_PREFLIGHT to skip this check.'], ...
        testFile, matlabroot);
end

function runSetup(setupScript, cacheFolder)
% Run the rule-written `setup` script, then check it left the cache folder alone.
%
% evalin('base', ...) rather than run() or feval(): a script's assignments land in the
% workspace it is invoked from, and run() would also cd into the script's folder.
%
% IT IS A DEFAULT, NOT A GUARANTEE. The suite is loaded by TestSuite.fromFile and never
% enumerated here, so a case carrying its own parameter override, iteration or
% VariantConfiguration applies it per case and overrides whatever this bound.

    [setupDir, setupName] = fileparts(setupScript);

    here = pwd;
    restoreDir = onCleanup(@() cd(here)); %#ok<NASGU>

    if ~isempty(setupDir)
        addpath(setupDir);
    end

    % Cleared first so what comes back belongs to this setup. Reprinted under a banner
    % because a warning does not fail the run.
    lastwarn('');
    try
        evalin('base', setupName);
    catch ME
        error('rules_matlab:simulink_test:setupFailed', ...
            ['The `setup` script "%s" failed:\n  %s\n' ...
             'It runs before the suite loads, so no case ran.'], ...
            setupScript, getReport(ME, 'extended'));
    end
    warnMsg = lastwarn();
    if ~isempty(warnMsg)
        fprintf('### `setup` ("%s") warned: %s\n', setupScript, warnMsg);
    end

    % Checked rather than re-pinned: this is where the staged `.slxc` files were seeded,
    % so a setup that moved it would silently cost every restore.
    pinned = Simulink.fileGenControl('get', 'CacheFolder');
    if ~strcmp(pinned, cacheFolder)
        error('rules_matlab:simulink_test:setupMovedCacheFolder', ...
            ['The `setup` script "%s", or a model it loaded, changed the Simulink ' ...
             'cache folder to\n  %s\nbut the staged simulation targets were seeded ' ...
             'into\n  %s\n' ...
             'Remove that Simulink.fileGenControl call: the rule owns it.'], ...
            setupScript, pinned, cacheFolder);
    end
end

function warnIfFoldersMoved(pinned)
% Warn when the setup or a callback the suite ran changed a folder this runner set.
    moved = {};
    for name = {'CacheFolder', 'CodeGenFolder'}
        current = Simulink.fileGenControl('get', name{1});
        if ~strcmp(current, pinned.(name{1}))
            moved{end + 1} = sprintf('  %s %s (was %s)', ...
                name{1}, current, pinned.(name{1})); %#ok<AGROW>
        end
    end
    if ~isempty(moved)
        warning('rules_matlab:simulink_test:foldersMoved', ...
            ['The `setup`, or a model or test callback, changed Simulink''s folders:' ...
             '\n%s\nWhatever was built after the change went to the new folder.'], ...
            strjoin(moved, newline));
    end
end

function seedSimulinkCache(cacheDir, slxcFiles)
% Copy each staged .slxc into the cache folder the suite is about to use.
%
% WHY THIS IS WORTH DOING. Simulating a harness whose hierarchy contains a model
% reference in Accelerator mode BUILDS first: the parent cannot step until every child
% has a model-reference simulation target, the compiled <model>_msf MEX. Nothing in a
% Bazel test action carries that MEX over from a previous action, so every run of every
% suite compiles it again. A .slxc is Simulink's transport for exactly such an artifact:
% with one sitting in CacheFolder under the child's name, the build finds the simulation
% target already made and restores it instead of invoking a compiler.
%
% IT IS A STAND-IN, NEVER AN OVERRIDE, which is what makes seeding one safe rather than
% a way to run stale code. The rebuild checksums do not live in the cache file — they
% live in the build folder, in <model>_ert_rtw/tmwinternal/binfo.mat and
% rtwtypeschksum.mat — so a .slxc is consulted only for artifacts that are MISSING. A
% changed model is rebuilt with the cache file present exactly as it is without one.
%
% IT IS ALSO NOT UNIVERSALLY WORTH ANYTHING. A .slxc holds whichever payloads its
% producer happened to make, and a leaf model simulated in Normal mode produces one
% holding nothing but "Variable usage information" — no compiled target at all, and the
% cost of consulting it is not zero. Deciding which models have a payload worth carrying
% is the PRODUCING RULE's job (it asserts the simulation target is present and fails if
% it is not); this side copies what it is handed and asks no questions.
%
% MADE WRITABLE AFTER THE COPY. Bazel presents an action's inputs read-only and
% copyfile carries the attribute across, but Simulink REWRITES the .slxc in place
% whenever it builds — so a read-only copy turns the optimisation into a failure in the
% middle of a simulation.
    if isempty(slxcFiles)
        return;
    end
    for k = 1:numel(slxcFiles)
        src = slxcFiles{k};
        if ~isfile(src)
            error('rules_matlab:simulink_test:missingSlxc', ...
                ['Simulink cache file "%s" is not present in this action''s ' ...
                 'inputs.\n' ...
                 'It should have been staged by Bazel from a simulink_build target ' ...
                 'named in `deps`.'], src);
        end
        % The BASENAME is the lookup key: Simulink looks for <model>.slxc at the root
        % of CacheFolder, so the file has to keep the name the producing rule gave it
        % and land directly in the folder, not in a subdirectory of it.
        [~, slxcName, slxcExt] = fileparts(src);
        dst = fullfile(cacheDir, [slxcName slxcExt]);
        [ok, msg] = copyfile(src, dst);
        if ~ok
            error('rules_matlab:simulink_test:slxcStageFailed', ...
                ['Could not stage a Simulink cache file:\n' ...
                 '  from: %s\n  to:   %s\n  %s'], src, dst, msg);
        end
        % fileattrib, not filePermissions: the newer function does not exist in the
        % older releases this ruleset supports.
        fileattrib(dst, '+w');
    end
    fprintf('Simulink Test: staged %d Simulink cache file(s) into %s\n', ...
        numel(slxcFiles), cacheDir);
end

function d = actionTempDir()
% The action's own temp directory: TMPDIR where the launcher sets one (POSIX), TEMP
% on Windows, otherwise MATLAB's tempdir. Used as-is rather than with a per-run
% subdirectory below it: on Windows the S-function build path underneath this folder
% has to fit inside the 260-character limit, and every extra level counts.
    d = getenv('TMPDIR');
    if isempty(d) || ~isfolder(d)
        d = getenv('TEMP');
    end
    if isempty(d) || ~isfolder(d)
        d = tempdir;
    end
end

function p = abspath(p)
% Resolve a possibly-relative path to absolute against the current directory. A
% LOCAL function on purpose: a project on the MATLAB path may carry a file of any
% common name, and a local function cannot be shadowed by one.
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
