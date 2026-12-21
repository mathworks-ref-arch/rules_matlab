function simulink_test_deps(testRel, workspaceRoot, outRel, symbol, label, projectRel, depth)
%simulink_test_deps - Write a Simulink Test file's case data as a loadable Starlark list
%   simulink_test_deps(testRel, workspaceRoot, outRel, SYMBOL, LABEL) reads the .mldatx
%   at workspaceRoot/testRel with sltest.testmanager.load and writes workspaceRoot/outRel
%   as a Starlark module assigning SYMBOL a sorted list of labels, ready to be reviewed
%   into a `simulink_test`'s `data`. LABEL is the Bazel label of the target that produced
%   it, named in the emitted header as the way to regenerate.
%
%   NO TEST RULE WRITES BUILD FACTS, which is why this exists next to model_deps: an
%   under-declared `srcs` shows up in the `inputs` list after one build, but an
%   under-declared `data` shows up only as a case that cannot find its spreadsheet. For
%   these paths this is the only mechanical account there is.
%
%   simulink_test_deps(..., projectRel, DEPTH) stops at the rung DEPTH names: 'static'
%   reads the test file and nothing else, 'run' additionally EXECUTES the cases and
%   records what that opened. DEPTH is 'run' when absent or empty.
%
%   A DEPTH IS A CEILING AND THE RUNGS ARE UNIONED. The static read reports what every
%   case points at, including a case that is disabled or that the run skipped; the run
%   reports what actually got opened, including files no accessor names. Neither contains
%   the other, so `run` does the static read too and merges the two — going up can only
%   add a file.
%
%   AT `static` IT COVERS THE CASE DATA AND ONLY THAT. Three accessors on a test case
%   yield a path: getInputs, getParameterSets and getBaselineCriteria. Everything else a
%   case names — its model, its harness, its requirement sets — is recorded as a bare
%   NAME, and resolving a name needs the project open and the model on the path, which is
%   the state `data` exists to produce. So a `static` list is a `data` FRAGMENT, says so in
%   its own header, and prints the names to stdout as a checklist.
%
%   `run` TURNS THOSE NAMES INTO PATHS by RESOLVING them, not by watching them: the Test
%   Manager closes the models it opens, so the run's contribution for the model, the
%   harnesses and the requirement sets is proof that each name resolves, plus the file it
%   resolves to, looked up on the path the run itself used. That is why `run` is the
%   default.
%
%   OBSERVATION IS THE OTHER HALF OF THE RUNG, for the files that do not unload: `inmem`
%   keeps every `.m` a callback ran and every S-function MEX the simulation loaded, which
%   no accessor and no name reports. The two are unioned like every other pair of rungs.
%
%   NO PROJECT IS NEEDED AT `static`, which makes that rung usable as bootstrap tooling.
%   sltest.testmanager.load is deserialization: it opens no project, loads no model and
%   simulates nothing, so the recorded paths come back in the state this tool is used in -
%   before anything is declared, with the model nowhere near the MATLAB path. A licensed
%   Simulink Test is the one cost. AT `run` THE PROJECT IS THE POINT: the model and the
%   harness are found BY NAME, and a name resolves on the project's path or not at all, so
%   a `run` target on a model in a project that does not pass `project` fails in the run
%   rather than writing a short list.
%
%   EVERY RUNG PAST `static` WRITES, so `run` executes from a scratch directory under
%   TMPDIR that depsCommon owns and removes: a simulation leaves an `slprj/` in the
%   current directory, which here is a folder in the user's working copy.
%
%   A FAILING TEST CASE IS NOT A FAILED ANALYSIS. This rung asks what the cases READ, not
%   whether they passed. The tally is printed and the list is written either way; only a
%   run that could not execute at all is an error.
%
%   IT RUNS AGAINST THE SOURCE TREE, not a build sandbox: the files it is looking for are
%   by definition the ones nobody has declared yet, so nothing stages them where a build
%   action could see them. That is why this is a `bazel run` helper and not a build rule.
%
%   PAIR IT WITH model_deps ON THE MODEL for the other half of `data`. At `static` the
%   harnesses remain hand-declared; at `run` they arrive as paths. depsCommon owns what the
%   two share — turning paths into labels, and writing the `.bzl`.
%
%   simulink_test_deps('--selftest') asserts this file's own local helpers and returns,
%   reading no test file and needing no Simulink Test license: it returns before the
%   license preflight.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        testRel
        workspaceRoot = ''
        outRel = ''
        symbol = ''
        label = ''
        projectRel = ''
        depth = 'run'
    end
    % Every argument after the first has a default only so that `--selftest` can come
    % alone; a real call still needs the first five.
    if nargin == 1 && ischar(testRel) && strcmp(testRel, '--selftest')
        selfTest();
        return;
    end
    narginchk(5, 7);
    % An empty value means the default too.
    if isempty(depth)
        depth = 'run';
    end
    depth = validateDepth(depth, label);

    % Simulink Test gates BOTH rungs, so there is no way down from it and no remedy to
    % offer. The probe is `sltestmgr` and not `sltest.testmanager.load`, because `exist`
    % does not resolve a package-qualified FUNCTION name - see requireProduct.
    depsCommon.requireProduct(label, depth, 'Simulink Test', 'Simulink_Test', ...
        'sltestmgr', '');
    if strcmp(depth, 'run')
        depsCommon.requireProduct(label, depth, 'Simulink', 'Simulink', 'load_system', ...
            [' Set depth = "static" instead - it deserializes the test file without ' ...
             'simulating anything, and its header will say so.']);
    end

    root = depsCommon.resolveRoot(workspaceRoot);
    testAbs = [root '/' depsCommon.slashes(testRel)];
    if ~isfile(testAbs)
        error('rules_matlab:simulinkTestDeps:noTestFile', ...
            'No Simulink Test file to read at "%s".', testAbs);
    end
    [testDir, testName] = fileparts(testAbs);

    % Optional at `static` and load-bearing at `run` — see the note above. Resolved while
    % ROOT is still the anchor, because projectRel arrives workspace-relative exactly as
    % testRel does, and opened before the cd so openMatlabProject has one directory to
    % restore and not two.
    projectAbs = '';
    if ~isempty(projectRel)
        projectAbs = [root '/' depsCommon.slashes(projectRel)];
        if ~isfile(projectAbs)
            error('rules_matlab:simulinkTestDeps:noProject', ...
                'No project file at "%s".', projectAbs);
        end
        openMatlabProject(projectAbs);
    end

    % Read from the test file's own folder, with that folder on the path. The paths the
    % accessors return come back absolute, so this is not what makes them resolve — it is
    % the context a Simulink Test user has when they open the file, and the cheapest way
    % to keep this runner's behaviour the same as model_deps's if a future release starts
    % reporting a relative path.
    restoreDir = cd(testDir);
    cleanupDir = onCleanup(@() cd(restoreDir));
    addpath(testDir);

    % Rung one, and it runs at every depth. Its failure is fatal even when the run rung
    % would have produced a list on its own: the two answers are unioned, so losing this
    % one silently drops whatever the run did not execute.
    [files, refs] = testFileDependencies(testAbs);
    if strcmp(depth, 'run')
        files = [files, runRung(testAbs, label, root, refs)];
    end

    % One entry that no accessor reports: the requirement-link file beside the test file.
    % Appended here rather than inside the collector to keep that function strictly "what
    % the API said".
    linkFile = siblingLinkFile(testAbs);
    if ~isempty(linkFile)
        files{end + 1} = linkFile;
        fprintf(['matlab_deps: added by convention, not reported by the API ' ...
                 '(the requirement links beside the test file): %s\n'], linkFile);
    end

    % The test file itself is the `test` attribute, and the `.prj` is the `project`
    % attribute; neither is a candidate for the list they produce.
    skipSilently = {testAbs};
    if isempty(projectAbs)
        resourcesDir = '';
    else
        skipSilently{end + 1} = projectAbs;
        resourcesDir = depsCommon.definitionTree(projectAbs);
    end

    labels = depsCommon.toLabels(files, root, skipSilently, resourcesDir);
    [title, caveat] = listHeader(testName, depth);
    depsCommon.write(root, outRel, labels, symbol, title, label, caveat);
    depsCommon.reportNamed(namedLines(refs), strcmp(depth, 'run'));
end

function depth = validateDepth(depth, label)
% DEPTH as a char, or an error naming the rungs a test target has.
%
% DUPLICATED FROM deps.bzl DELIBERATELY. The rule validates at analysis time, which is
% where a mistake in a BUILD file should surface; this validates at run time, which is
% where a hand-run of this file surfaces one. Neither is redundant, because the two have
% different callers.
    if isstring(depth) && isscalar(depth)
        depth = char(depth);
    end
    if ~ischar(depth)
        error('rules_matlab:simulinkTestDeps:badDepth', ...
            '%s: depth must be a char row vector, not a %s.', label, class(depth));
    end
    if ~ismember(depth, {'static', 'run'})
        error('rules_matlab:simulinkTestDeps:badDepth', ...
            ['%s: depth = "%s" is not a rung of a test target''s ladder. It has ' ...
             '"static" (deserialize the .mldatx) or "run" (execute the cases). ' ...
             '"compile" and "codegen" are rungs of a model target.'], label, depth);
    end
end

function files = runRung(testAbs, label, root, refs)
% Execute the test file's cases and return the workspace files the run accounts for.
%
% TWO COLLECTORS, AND THE SECOND ONE IS WHY THIS RUNG WORKS AT ALL. Observation alone
% comes up nearly empty: the Test Manager CLOSES what it opened, so a probe
% immediately after `tf.run()` reports zero loaded block diagrams and zero open
% dictionaries. What observation still contributes is the half that does not unload —
% `inmem` keeps every `.m` a callback ran and every S-function MEX the simulation
% loaded.
%
% So the model, the harnesses and the requirement sets come from resolveNamed instead:
% the names the test file recorded, looked up on the path the run itself used. THE RUN IS
% WHAT MAKES THAT TRUSTWORTHY rather than what performs it — the cases could not have
% executed unless every one of those names resolved, so a lookup afterwards reports the
% file the run used. At `static` the same lookup would be a guess: nothing has
% corroborated that the name resolves, or to which of several files of that name.
%
% A FUNCTION OF ITS OWN so that its cleanups are ORDERED with respect to the caller's:
% MATLAB clears a function's locals as it returns, so the scratch directory is gone and
% the current directory is back before the caller resumes. Left inline they would be
% cleared alongside the caller's own `cd` restore in an order nothing guarantees.
%
% ITS OWN LOAD, rather than sharing the static rung's. That load's onCleanup clears the
% Test Manager as it returns, which is what stops a second load of the same file
% duplicating the suite - so by the time this runs there is nothing loaded to run. Two
% deserializations of one `.mldatx` is a cost worth paying to keep each rung's cleanup
% inside the rung.
    stagedDir = fileparts(depsCommon.slashes(mfilename('fullpath')));

    origDir = pwd;
    scratch = depsCommon.enterScratch();
    cleanupScratch = onCleanup(@() depsCommon.leaveScratch(origDir, scratch));

    % SCRATCH is in SKIPDIRS as well as being outside the workspace, which already excludes
    % it. Belt and braces: TMPDIR is the caller's environment, and one that happened to sit
    % inside the workspace would otherwise put this run's own `slprj/` into the `data` it
    % emits.
    skipDirs = {stagedDir, scratch};

    try
        tf = sltest.testmanager.load(testAbs);
    catch err
        error('rules_matlab:simulinkTestDeps:testLoadFailed', ...
            ['Could not read the Simulink Test file "%s": sltest.testmanager.load ' ...
             'failed with\n  %s'], testAbs, getReport(err, 'extended'));
    end
    closeAfter = onCleanup(@() closeTestManager());

    try
        results = tf.run();
    catch err
        error('rules_matlab:simulinkTestDeps:runFailed', ...
            ['%s: depth = "run" could not execute the cases in "%s":\n  %s\n' ...
             'A model or harness found BY NAME needs the project open - check that ' ...
             'this target passes `project`. Set depth = "static" to read the case ' ...
             'data without simulating anything; the list will be shorter, and its ' ...
             'header will say so.'], label, testAbs, getReport(err, 'extended'));
    end
    reportTally(results);

    files = [depsCommon.observedFiles(root, skipDirs), resolveNamed(refs)];
end

function files = resolveNamed(refs)
% The named references of REFS as absolute paths, dropping the ones with no file.
%
% `which` IS THE WHOLE MECHANISM, and it is the same lookup the run just did: a model, a
% harness or a requirement set the test file names without a path is found on the MATLAB
% path, which for a model in a project is the path that project applied. Nothing here
% loads anything - by the time this runs the Test Manager has already closed what it
% opened.
%
% ISFILE IS THE FILTER, not a test for the empty string. `which` answers with prose for
% anything that is not a file on the path - `built-in (...)`, `variable`, `''` - and
% every one of those must produce no entry. A path with a space in it is a real path, so
% no test that looks at the text of the answer would do.
%
% AN INTERNAL HARNESS HAS NO FILE OF ITS OWN: it lives inside the model, so it resolves
% to nothing here and needs nothing declared for it. That is a correct absence rather
% than a miss, and it is why this loop skips silently.
    files = {};
    for i = 1:numel(refs)
        try
            p = which(refs(i).name);
        catch
            % `which` raises on a name that is not a legal identifier or file name; a
            % courtesy lookup must not fail an analysis that already has its answer.
            continue;
        end
        if ~isempty(p) && isfile(p)
            files{end + 1} = depsCommon.slashes(p);   %#ok<AGROW>
        end
    end
end

function reportTally(results)
% One line saying how the cases went, and that it is not the verdict here.
%
% GUARDED AND INFORMATIONAL. A failing case has still opened every file it needed, so the
% tally cannot be allowed to change the outcome — and a release that renames a property on
% the result set must not turn a completed analysis into a failure over a status line.
    try
        fprintf(['matlab_deps: ran the cases: %d passed, %d failed, %d incomplete. ' ...
                 'A failing case still opened its files, so this is information and ' ...
                 'not the verdict.\n'], ...
                results.NumPassed, results.NumFailed, results.NumIncomplete);
    catch
        fprintf(['matlab_deps: ran the cases; the result set did not report a tally. ' ...
                 'The pass/fail outcome is not what this list depends on.\n']);
    end
end

function [list, refs] = testFileDependencies(testAbs)
% Read the Simulink Test file at TESTABS. LIST is every external data file its cases
% point at, as a cellstr of absolute char paths; REFS is what they refer to without a
% path, as a struct array of `kind` and `name`.
%
% REFS IS STRUCTURED RATHER THAN FORMATTED because it now has two consumers that need
% different things from it: namedLines turns it into the stdout checklist, and
% resolveNamed looks each name up on the path. Formatting it here would leave the second
% one parsing its own output back.
%
% Failure is an error rather than an empty list: a helper that quietly wrote an empty list
% would look like it had done its job.
    try
        tf = sltest.testmanager.load(testAbs);
    catch err
        error('rules_matlab:simulinkTestDeps:testLoadFailed', ...
            ['Could not read the Simulink Test file "%s": sltest.testmanager.load ' ...
             'failed with\n  %s'], testAbs, getReport(err, 'extended'));
    end
    % Registered before the first accessor call, so it also runs when one of them throws.
    % The Test Manager's loaded-file list is session-wide, and a second load of the same
    % file into one session is what produces a duplicated suite.
    closeAfter = onCleanup(@() closeTestManager());

    list = {};
    refs = emptyRefs();
    cases = tf.getAllTestCases();
    for i = 1:numel(cases)
        c = cases(i);

        % Each accessor returns an object array of a different class — TestInput,
        % ParameterSet, BaselineCriteria — and all three expose FilePath. Nothing else
        % about them is read.
        list = [list, filePaths(c.getInputs())];                %#ok<AGROW>
        list = [list, filePaths(c.getParameterSets())];          %#ok<AGROW>

        % getBaselineCriteria THROWS on a case that is not a baseline test — "This
        % method is valid only for Baseline Test." — so the type is tested instead of
        % the call being wrapped. A caught error here would be indistinguishable from a
        % real failure to read the file, which is the one thing this function must not
        % swallow.
        if strcmpi(char(string(c.TestType)), 'baseline')
            list = [list, filePaths(c.getBaselineCriteria())];   %#ok<AGROW>
        end

        refs = [refs, namedReferences(c)];                       %#ok<AGROW>
    end
end

function refs = emptyRefs()
% A 1x0 struct array with the fields REFS carries, so that concatenating onto it and
% iterating over it both work before anything has been found.
    refs = struct('kind', {}, 'name', {});
end

function out = filePaths(objs)
% The FilePath of every element of OBJS as a cellstr, skipping absent and empty ones.
%
% Duplicates are deliberately NOT removed here: depsCommon.toLabels uniques the whole
% list, and these accessors can each report the same path.
    out = {};
    for i = 1:numel(objs)
        o = objs(i);
        if ~isprop(o, 'FilePath')
            continue;
        end
        p = char(string(o.FilePath));
        if ~isempty(p)
            out{end + 1} = p;   %#ok<AGROW>
        end
    end
end

function refs = namedReferences(c)
% What the test case C refers to without a path, as `kind`/`name` structs.
%
% Every read is guarded. At `static` this list is a courtesy — it turns the part of
% `data` that cannot be derived into a checklist — so a release that renames a property
% must not turn it into a failure of an analysis that has already succeeded. At `run` it
% is load-bearing as well, and the same rule holds for the same reason: a property that
% has gone missing costs entries in the emitted list, and losing entries is what the
% header's caveat is for.
    refs = [namedProperty(c, 'Model', 'model'), ...
            namedProperty(c, 'HarnessName', 'harness')];
    try
        reqs = c.Requirements;
    catch
        return;
    end
    % A plain struct array, not an object: the requirement SET's file name is in `doc`,
    % and there is no field anywhere on it holding a path.
    for i = 1:numel(reqs)
        if isstruct(reqs(i)) && isfield(reqs(i), 'doc')
            refs = [refs, namedRef('requirement set', reqs(i).doc)];   %#ok<AGROW>
        end
    end
end

function out = namedProperty(c, propName, kindLabel)
% One getProperty read as a 0-or-1 element ref. Guarded: getProperty raises for a
% property the case's own type does not carry.
    out = emptyRefs();
    try
        v = c.getProperty(propName);
    catch
        return;
    end
    out = namedRef(kindLabel, v);
end

function out = namedRef(kindLabel, value)
% One `kind`/`name` struct, or a 1x0 for an empty, missing or non-scalar value.
%
% `ismissing` IS NOT REDUNDANT with the length test. An unset string property reads back
% as <missing>, whose strlength is NaN — so `strlength(v) == 0` is false, the guard falls
% through, and `char(<missing>)` raises MATLAB:string:CannotConvertMissingElementToChar.
% namedProperty reads the property inside a try and calls this OUTSIDE it, so that throw
% would abort an analysis that had already got its answer, over a courtesy line.
    out = emptyRefs();
    v = string(value);
    if isempty(v) || ~isscalar(v) || ismissing(v) || strlength(v) == 0
        return;
    end
    out = struct('kind', kindLabel, 'name', char(v));
end

function lines = namedLines(refs)
% REFS as the aligned `kind  name` lines depsCommon.reportNamed prints. Column-aligned,
% because these are read as a list.
    lines = cell(1, numel(refs));
    for i = 1:numel(refs)
        lines{i} = sprintf('%-16s %s', refs(i).kind, refs(i).name);
    end
end

function closeTestManager()
% Drop whatever this run loaded into the Test Manager.
%
% BEST EFFORT, and deliberately so: a failure to clean up must not replace the result
% the caller already holds. On a MATLAB with no Simulink Test these functions do not
% exist to be called, which is reachable — the load that would have failed first is
% inside its own try.
    try
        sltest.testmanager.clear();
        sltest.testmanager.clearResults();
    catch
        % Nothing to do. On the Bazel lanes the session ends immediately after this; on
        % a desktop MATLAB a leftover entry is visible and removable in the Test Manager.
    end
end

function p = siblingLinkFile(testAbs)
% The requirement-link file a Simulink Test file carries beside it: same folder, same
% base name, `.slmx`. '' when there is none.
%
% THE ONE ENTRY DERIVED FROM THE PATH rather than reported by an accessor, which is why
% it is guarded on the file existing and announced on stdout when it is added. It is a
% real dependency — loading the test file follows those links, which is how a run with
% no project produces `Unable to locate Requirement Set ...` — but the API surfaces the
% requirement SET's name and never the link file's own path, so a convention is the only
% way to reach it. A test file with no requirement links adds nothing.
    p = '';
    [d, n] = fileparts(testAbs);
    candidate = [d '/' n '.slmx'];
    if isfile(candidate)
        p = candidate;
    end
end

function [title, caveat] = listHeader(testName, depth)
% The emitted file's own account of what it is and what it is missing.
%
% IT LIVES HERE RATHER THAN IN depsCommon because the three subjects' caveats are not
% variations on one sentence. model_deps's list is incomplete in a way the first build
% then corrects; this one is incomplete in a way NOTHING corrects, because what is missing
% from it are names and not paths; advisor_deps's is incomplete in a way only a DIFFERENT
% CHECK SELECTION would change. A reader given the wrong one goes looking in the wrong
% place, so no one file can own all three.
%
% THE DEPTH IS IN THE TITLE as well as in the caveat, because a `static` list and a `run`
% list are equally well-formed and one of them is a fragment.
    title = sprintf( ...
        'Files read by %s at depth "%s". GENERATED FILE - review, then commit.', ...
        testName, depth);
    caveat = [ ...
        depsCommon.depthLines(depth); ...
        {''}; ...
        depthCaveat(depth); ...
        {''}; ...
        {'No build facts exist to check this against - no test rule writes any - so'; ...
         'this is the only mechanical account of these paths there is.'}];
end

function lines = depthCaveat(depth)
% What is still missing at DEPTH, and what would find it.
%
% ONE PARAGRAPH PER RUNG, because the two do not differ in degree. A `static` list is a
% FRAGMENT and the reader has hand-declaring left to do; a `run` list is a plausible whole
% `data` and what the reader has left is checking. Sending them to the wrong one of those
% either wastes their afternoon or hides the gap.
    if strcmp(depth, 'static')
        lines = { ...
            'A `data` FRAGMENT, NOT A `data`. It holds what the test cases point at by'; ...
            'PATH - their inputs, baselines and parameter sets - plus the requirement'; ...
            'links beside the test file. Everything the test file names WITHOUT a path'; ...
            'is absent: its model, its harnesses and its requirement sets are recorded'; ...
            'as names, and a name cannot become a label without the project open. The'; ...
            'run that wrote this printed each one it saw; declare those in `data`'; ...
            'yourself, or raise depth to "run" and let the run resolve them. Pointing a'; ...
            'second matlab_deps at the model covers the other half either way.'};
    else
        lines = { ...
            'The case data PLUS the model, the harnesses and the requirement sets the'; ...
            'cases name - which the static read could only report as NAMES - plus every'; ...
            'workspace `.m` and MEX file executing the cases loaded. That is the'; ...
            'difference the "run" rung buys, so this is a plausible whole `data` rather'; ...
            'than a fragment.'; ...
            ''; ...
            'The names are RESOLVED, not watched. The Test Manager closes the models it'; ...
            'opens, so what the run contributes for those is the proof that every name'; ...
            'resolves and the path each one resolves to. A harness stored inside its'; ...
            'model resolves to nothing here, correctly: it has no file of its own to'; ...
            'declare.'; ...
            ''; ...
            'It is still what THIS run reached. A case that is disabled, or one the run'; ...
            'skipped, contributes only what the static read found for it, and a file a'; ...
            'callback reaches through a name built at run time appears only if the run'; ...
            'took that branch.'};
    end
end

function dropProbeDir(root)
% Off the path, then deleted, in one cleanup: onCleanup objects run in no guaranteed
% order, and rmdir on a folder that is still on the path warns.
    rmpath(root);
    rmdir(root, 's');
end

function selfTest()
% Assertions over this file's pure helpers. Errors propagate, which is the whole verdict:
% the test rule reads the exit code and nothing else.
%
% What is covered is what runs without a Simulink Test license: the two helpers that
% decide what reaches the user, and the header text. Everything that touches the Test
% Manager API needs a real .mldatx and is covered by running the tool — see
% //codegen/ProcessAdvisor:OuterLoop_Control_test_deps in the examples module.

    % namedRef captures the references that are NAMES rather than paths, and namedLines
    % formats them. The empty rows are what matters: every case carries some of these
    % properties and not others, so a blank read must produce no entry rather than an
    % entry saying nothing. Column width is asserted because the output is read as a list.
    ref = namedRef('model', 'OuterLoop');
    assert(strcmp(ref.kind, 'model') && strcmp(ref.name, 'OuterLoop'), ...
        'rules_matlab:simulinkTestDeps:selfTest', 'namedRef lost the kind or the name.');
    refLines = namedLines(ref);
    assert(strcmp(refLines{1}, sprintf('%-16s %s', 'model', 'OuterLoop')), ...
        'rules_matlab:simulinkTestDeps:selfTest', 'namedLines lost its alignment.');
    assert(isempty(namedLines(emptyRefs())), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'namedLines invented a line for a case that named nothing.');
    % <missing> is the regression: it is what an unset string property reads back as, its
    % strlength is NaN rather than 0, so the length test alone lets it through to a char()
    % that raises. The other rows are the shapes an absent property arrives in.
    for unset = {'', [], {}, string(missing), string.empty}
        assert(isempty(namedRef('model', unset{1})), ...
            'rules_matlab:simulinkTestDeps:selfTest', ...
            'namedRef reported a reference for a property that is not set.');
    end

    root = depsCommon.slashes(tempname);
    mkdir(root);
    restore = onCleanup(@() dropProbeDir(root));

    % resolveNamed is the run rung's second collector, and it runs without a license: a
    % name on the path becomes the file it resolves to, and a name that resolves to
    % anything else - nothing, a built-in, a variable - contributes no entry at all. That
    % second half is the one worth pinning: `which` answers those in PROSE, and prose in a
    % `data` list fails the build at the copy, in a target nobody has edited.
    depsCommon.writeText([root '/depsProbeFn.m'], ['function depsProbeFn()' newline 'end']);
    addpath(root);
    resolved = resolveNamed([namedRef('model', 'depsProbeFn'), ...
                             namedRef('harness', 'no_such_harness_anywhere'), ...
                             namedRef('model', 'sin')]);
    assert(isscalar(resolved), 'rules_matlab:simulinkTestDeps:selfTest', ...
        'resolveNamed returned %d entries for one resolvable name.', numel(resolved));
    assert(strcmp(resolved{1}, [root '/depsProbeFn.m']), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'resolveNamed returned "%s" rather than the file on the path.', resolved{1});

    % siblingLinkFile is the one entry derived from a CONVENTION rather than reported by
    % an accessor, so both halves of the guard are asserted: it must find the file when it
    % is there, and must not name one that is not. A `.slmx` in the emitted list that is
    % not on disk fails the build at the copy, in a target nobody has edited.
    depsCommon.writeText([root '/t.mldatx'], '');
    assert(isempty(siblingLinkFile([root '/t.mldatx'])), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'siblingLinkFile named a .slmx that is not on disk.');
    depsCommon.writeText([root '/t.slmx'], '');
    assert(strcmp(siblingLinkFile([root '/t.mldatx']), [root '/t.slmx']), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'siblingLinkFile missed the .slmx beside the test file.');
    % Same base name in another folder is not a sibling: the match is on the whole
    % directory, not on the name.
    mkdir([root '/other']);
    assert(isempty(siblingLinkFile([root '/other/t.mldatx'])), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'siblingLinkFile reached outside the test file''s own folder.');

    % The header, at both depths. Asserted on the words a reader acts on, not on the whole
    % paragraph, so rewording the prose does not fail this. `srcs` must NOT appear at
    % either depth: sending a reader of a test list to `srcs` sends them to an attribute
    % simulink_test does not have.
    for rung = {'static', 'run'}
        depth = rung{1};
        [title, caveat] = listHeader('MyTest', depth);
        assert(contains(title, 'MyTest'), 'rules_matlab:simulinkTestDeps:selfTest', ...
            'the title must name the test file the list is for.');
        assert(contains(title, depth), 'rules_matlab:simulinkTestDeps:selfTest', ...
            'the title of a "%s" list must say so.', depth);
        text = strjoin(caveat, newline);
        assert(contains(text, sprintf('DEPTH REACHED: %s', depth)), ...
            'rules_matlab:simulinkTestDeps:selfTest', ...
            'the caveat of a "%s" list must record the rung it reached.', depth);
        assert(contains(text, 'data'), 'rules_matlab:simulinkTestDeps:selfTest', ...
            'the "%s" caveat must say which attribute this list is for.', depth);
        assert(~contains(text, 'srcs'), 'rules_matlab:simulinkTestDeps:selfTest', ...
            'the "%s" caveat must not send a reader of a test list to `srcs`.', depth);
        assert(~contains(text, 'STATIC ANALYSIS'), ...
            'rules_matlab:simulinkTestDeps:selfTest', ...
            'the test caveat has picked up the model''s; they are not interchangeable.');
    end
    % FRAGMENT is the word that tells a reader they have hand-declaring left to do, so it
    % belongs to `static` and to nothing else. A `run` list wearing it would send someone
    % looking for a gap the run already closed; a `static` list without it would hide one.
    [~, staticCaveat] = listHeader('MyTest', 'static');
    assert(contains(strjoin(staticCaveat, newline), 'FRAGMENT'), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'the "static" caveat must say that the list is a fragment.');
    [~, runCaveat] = listHeader('MyTest', 'run');
    assert(~contains(strjoin(runCaveat, newline), 'FRAGMENT'), ...
        'rules_matlab:simulinkTestDeps:selfTest', ...
        'the "run" caveat calls itself a fragment; the run resolved the names.');

    % validateDepth. The rungs of the OTHER ladder are the mistake worth a clear message:
    % "compile" is a real depth, just not of this mode, and the message says which.
    assert(strcmp(validateDepth('static', '//x:y'), 'static'), ...
        'rules_matlab:simulinkTestDeps:selfTest', 'validateDepth rejected a real rung.');
    assert(strcmp(validateDepth("run", '//x:y'), 'run'), ...
        'rules_matlab:simulinkTestDeps:selfTest', 'validateDepth did not accept a string.');
    try
        validateDepth('compile', '//x:y');
        error('rules_matlab:simulinkTestDeps:selfTest', ...
            'validateDepth accepted "compile", which is a model target''s rung.');
    catch err
        assert(strcmp(err.identifier, 'rules_matlab:simulinkTestDeps:badDepth'), ...
            'rules_matlab:simulinkTestDeps:selfTest', ...
            'a bad depth must fail as :badDepth, got %s.', err.identifier);
        assert(contains(err.message, 'static') && contains(err.message, 'run'), ...
            'rules_matlab:simulinkTestDeps:selfTest', ...
            'the bad-depth message must name the rungs this mode does have.');
    end

    disp('simulink_test_deps: selftest passed');
end
