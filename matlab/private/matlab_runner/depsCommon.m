classdef depsCommon
%depsCommon - Shared machinery for the three `matlab_deps` entry points
%   model_deps, simulink_test_deps and advisor_deps answer different questions — what a
%   model reads, what a Simulink Test file's cases read, what a Model Advisor run reads -
%   but everything AFTER the answer is identical, and lives here: turn absolute paths into
%   Bazel labels, drop what cannot be one, and write a `.bzl` a BUILD file can load.
%
%   So does everything before the answer that is not the analysis: refusing to start when
%   this MATLAB lacks the product a rung needs (requireProduct), collecting what a rung
%   that RAN something actually loaded (observedFiles), and containing what Simulink writes
%   when it runs (enterScratch). The last matters most here, because this tool runs in the
%   user's working copy: an `slprj/` left in the current directory is left in their
%   repository.
%
%   A CLASSDEF OF STATIC METHODS because a MATLAB file exposes exactly one function to the
%   outside and its local functions are private to it, so a classdef is the one construct
%   that makes one file a module. camelCase because it is not an entry point: what a rule
%   invokes is snake_case (run_simulink_codegen, model_deps, run_simulink_test), and
%   shared helpers are camelCase, as openMatlabProject already is.
%
%   NOTHING HERE KNOWS WHICH SUBJECT IT IS SERVING. What the list is called and what its
%   caveat says arrive as arguments, so each entry point owns its own prose.

%   Copyright 2026 The MathWorks, Inc.

    methods (Static)

        function root = resolveRoot(workspaceRoot)
        % Absolute, normalized, trailing-slash-free form of the workspace root.
            d = dir(workspaceRoot);
            if isempty(d)
                error('rules_matlab:deps:noDir', ...
                    'Cannot resolve directory "%s"', workspaceRoot);
            end
            root = regexprep(depsCommon.slashes(d(1).folder), '/+$', '');
        end

        function p = slashes(p)
        % One separator everywhere, matching the paths the build facts record.
            p = strrep(p, '\', '/');
        end

        function d = definitionTree(projectAbs)
        % The resources/ tree beside a .prj, or '' for a matlab.toml project, whose
        % definition is the one file: a resources/ folder there is the user's own.
            [root, ~, ext] = fileparts(projectAbs);
            if strcmpi(ext, '.prj')
                d = [root '/resources'];
            else
                d = '';
            end
        end

        function labels = toLabels(files, root, skipSilently, resourcesDir)
        % Every path in FILES that a Bazel label can express, as a sorted unique cellstr.
        %
        % SKIPSILENTLY is a cellstr of absolute paths that are an ATTRIBUTE of the target
        % rather than a candidate for its list — the subject under analysis, and the
        % project's `.prj`. Silent because if either fires it fires on every run, and a
        % line saying so every time is noise. RESOURCESDIR is the project's `resources/`
        % tree or '', and every other skip below prints, because every other one is news.
            for i = 1:numel(skipSilently)
                skipSilently{i} = depsCommon.slashes(skipSilently{i});
            end
            labels = {};
            for i = 1:numel(files)
                q = depsCommon.slashes(files{i});
                if any(strcmpi(q, skipSilently))
                    continue;
                end
                if ~isempty(resourcesDir) && depsCommon.isUnder(q, resourcesDir)
                    % PRECAUTIONARY, not observed — unlike the .slxc case in isDerived
                    % below. A trace from a model should not reach the project's own
                    % definition files, but the outcome if it did is bad enough to be worth
                    % one comparison: several hundred hash-named XML labels, which destroys
                    % the reviewability the emitted file is for and churns whenever anyone
                    % touches the project in the desktop.
                    %
                    % It has been exercised once against a real project — the five-model
                    % ProcessAdvisor example — and did not fire, which is evidence that the
                    % analysis does not report project definition files and NOT evidence
                    % that it cannot. `fileDependencyAnalysis` is shipped as a .p file, so
                    % the only way to learn what it returns is to run it.
                    %
                    % NARROW ON PURPOSE. Skipping everything under the project ROOT would
                    % be flatly wrong: in a project laid out the usual way every model,
                    % dictionary and library lives under that root, so the filter would
                    % empty the list.
                    fprintf(['matlab_deps: skipped (the project definition, which is ' ...
                             'the `project` attribute): %s\n'], q);
                    continue;
                end
                if depsCommon.isUnder(q, depsCommon.slashes(matlabroot))
                    % The MATLAB installation is not a build input; the toolchain is.
                    continue;
                end
                if depsCommon.isDerived(q)
                    fprintf(['matlab_deps: skipped (a build artifact, not a source): ' ...
                             '%s\n'], q);
                    continue;
                end
                if ~depsCommon.isUnder(q, root)
                    fprintf('matlab_deps: skipped (outside the workspace): %s\n', q);
                    continue;
                end
                rel = q(numel(root) + 2:end);
                depLabel = depsCommon.labelFor(rel, root);
                if isempty(depLabel)
                    fprintf('matlab_deps: skipped (in no Bazel package): %s\n', rel);
                    continue;
                end
                labels{end + 1} = depLabel;   %#ok<AGROW>
            end
            labels = unique(labels);      % also sorts: the file is reviewed as a diff
        end

        function write(root, outRel, labels, symbol, title, label, caveat)
        % Write the emitted `.bzl` and report what went into it.
        %
        % TITLE and CAVEAT are the caller's, because they are the two things that differ
        % between a model list and a test list. Everything else about the file — the
        % regeneration line, the docstring quoting, buildifier's list form — is the same
        % for both and is decided here.
            outAbs = [root '/' depsCommon.slashes(outRel)];
            depsCommon.writeText(outAbs, ...
                depsCommon.starlarkModule(labels, symbol, title, label, caveat));
            fprintf('matlab_deps: wrote %s with %d %s\n', ...
                depsCommon.slashes(outRel), numel(labels), ...
                depsCommon.pluralize('dependency', 'dependencies', numel(labels)));
        end

        function reportNamed(named, didRun)
        % The references the subject recorded as NAMES, printed as a checklist.
        %
        % LAST, after the line reporting what was written, because they are precisely what
        % that file does not contain. Printing nothing here would read as "and there is
        % nothing else", which for a test file is never true: every case names a model, and
        % no case records a path to it.
        %
        % DIDRUN CHANGES THE SENTENCE AND NOT THE LIST. Where nothing was executed a name is
        % a gap the reader has to fill in by hand. Where a rung DID run, the names were
        % resolved and their files are in the emitted list — bar the ones with no file of
        % their own, which is why the sentence names that exception rather than promising
        % every line appears. So it becomes a list to check rather than a list to type;
        % telling a reader to declare what is already declared is how a checklist stops
        % being read.
            if isempty(named)
                return;
            end
            named = unique(named);
            if didRun
                fprintf(['matlab_deps: %d reference(s) the test file records as NAMES ' ...
                         'rather than paths. The run resolved these, so each is in the ' ...
                         'emitted list by path unless it has no file of its own - a ' ...
                         'harness inside its model has none:\n'], numel(named));
            else
                fprintf(['matlab_deps: %d reference(s) recorded as NAMES rather than ' ...
                         'paths. They cannot become labels, so they are NOT in the ' ...
                         'emitted list and still belong in `data`:\n'], numel(named));
            end
            for i = 1:numel(named)
                fprintf('matlab_deps:   %s\n', named{i});
            end
        end

        function requireProduct(label, depth, product, feature, probe, remedy)
        % Refuse to start unless this MATLAB can actually reach PRODUCT.
        %
        % LABEL is the target's Bazel label and DEPTH the requested rung, so the message
        % names the target and the reason it needs the product. PRODUCT is the human name
        % and FEATURE the `license` feature string; both appear, because the product name is
        % what a reader recognizes and the feature string is what they would paste into
        % `license('test', ...)` to check for themselves. REMEDY is the way down, already
        % written as a sentence, or '' when there is no shallower rung. PROBE is a function
        % name to test for, or '' to skip that half.
        %
        % A MISSING LICENSE FAILS THE TARGET. It does not fall back to a shallower rung: a
        % list quietly shortened is a list that still looks like an answer, which is the one
        % failure mode this whole rule exists to remove.
        %
        % `license('test', ...)` AND NOT `license('checkout', ...)`. `test` asks whether this
        % MATLAB is licensed for the product; `checkout` asks whether a seat is free RIGHT
        % NOW. A busy seat is transient and has nothing to do with how the target is
        % configured, so reporting it as a depth misconfiguration would send someone editing
        % a BUILD file over a colleague's open MATLAB. It also consumes a seat, which a
        % preflight has no business doing.
        %
        % THEN THE PROBE, because a license file can list a feature whose product was never
        % installed — a site license enumerates what the site bought, not what is on this
        % disk. Without it that machine gets `Undefined function 'slbuild'` from deep inside
        % the rung instead of a sentence naming the product.
        %
        % `exist(probe)` WITH NO TYPE, deliberately. The `'file'` form returns 0 for a
        % BUILT-IN — `load_system` is one — so the obvious `exist(probe, 'file') == 2` would
        % report Simulink as missing on a machine that has it. Any nonzero answer means
        % MATLAB can resolve the name, which is the whole question.
        %
        % A PACKAGE-QUALIFIED FUNCTION IS NOT A USABLE PROBE.
        % `exist('sltest.testmanager.load')` and `exist('ModelAdvisor.run')` are both 0 on a
        % machine that has both products, because `exist` does not resolve a dotted FUNCTION
        % name at all. A dotted CLASS name is fine — `exist('Simulink.ModelAdvisor')` is 8 —
        % and so is any unqualified name. So the probes callers pass are `sltestmgr` rather
        % than `sltest.testmanager.load`; otherwise the check reports the product missing on
        % every machine, including the ones that have it.
            try
                licensed = license('test', feature) == 1;
            catch
                % An unrecognized feature name, or a licensing subsystem that cannot answer.
                % Treated as unlicensed so the target fails with THIS message rather than
                % somewhere further in.
                licensed = false;
            end
            if ~licensed
                error('rules_matlab:deps:missingLicense', ...
                    '%s: depth = "%s" needs %s (%s), which this MATLAB is not licensed for.%s', ...
                    label, depth, product, feature, remedy);
            end
            if ~isempty(probe) && exist(probe) == 0   %#ok<EXIST>
                error('rules_matlab:deps:productNotInstalled', ...
                    ['%s: depth = "%s" needs %s (%s). This MATLAB is licensed for it, but ' ...
                     'it is not installed here - `%s` does not resolve.%s'], ...
                    label, depth, product, feature, probe, remedy);
            end
        end

        function files = observedFiles(root, skipDirs)
        % Absolute paths of the workspace files MATLAB HAS LOADED.
        %
        % THIS IS THE COLLECTOR FOR EVERY RUNG THAT RUNS SOMETHING — compile, codegen, run —
        % and it is the same one in all three modes, because what they have in common is
        % precisely that MATLAB opened files. What each rung contributes is decided by what
        % it makes MATLAB load, not by a different way of looking.
        %
        % TWO COLLECTORS, MERGED, because neither is a superset of the other. `inmem` reports
        % loaded FUNCTIONS, so it is the only thing that sees `sl_customization.m`, a custom
        % check's callback or an `rtwmakecfg.m` — files no analysis of a model would ever
        % name, because they are not reachable from the model. It is also blind to `.slx`,
        % `.sldd` and `.mat`, which is most of what any of these runs reads, so the Simulink
        % side is collected separately. run_modeladvisor_check.m merges the same two for its
        % observation report and build_facts.m merges two for code generation; this is
        % the third instance of one pattern, and the reason is the same every time.
        %
        % NO BEFORE/AFTER DIFF. This runs in a `-batch` MATLAB that started empty, and
        % everything below the installation is filtered out, so whatever is left under ROOT
        % was loaded by this run. A baseline snapshot would add an ordering dependency for
        % nothing.
        %
        % OUTSIDE-ROOT IS DROPPED SILENTLY HERE, unlike in toLabels where it prints. That
        % asymmetry is deliberate. An analysis returns a short list of files it decided were
        % dependencies, so one outside the workspace is news; `inmem` returns everything
        % MATLAB has open, most of which is its own housekeeping, and a line per entry would
        % bury the ones that matter under hundreds that do not.
        %
        % SKIPDIRS is the staged runner directory and anything else the caller knows is its
        % own machinery. Without it this reports the copies of these very files that the
        % wrapper put in the source tree, which are outputs of the tool and inputs to
        % nothing.
            files = depsCommon.filterObserved( ...
                [depsCommon.inmemFiles(), depsCommon.simulinkFiles()], root, skipDirs);
        end

        function files = filterObserved(loaded, root, skipDirs)
        % The filter half of observedFiles, split out so it can be asserted.
        %
        % SEPARATE BECAUSE THE COLLECTORS NEED A LOADED MATLAB and this needs nothing: what
        % `inmem` returns depends on everything that has run in the session, so a test over
        % the real thing could only assert that it did not crash. Every rule below is one
        % branch, and each covers a real class of path - MATLAB's own installation, the
        % tool's staged copies of itself, built-ins with no file, and the scratch directory
        % the deeper rungs write into.
            files = {};
            root = regexprep(depsCommon.slashes(root), '/+$', '');
            for i = 1:numel(skipDirs)
                skipDirs{i} = regexprep(depsCommon.slashes(skipDirs{i}), '/+$', '');
            end
            mlRoot = depsCommon.slashes(matlabroot);
            for i = 1:numel(loaded)
                q = depsCommon.slashes(char(loaded{i}));
                % `inmem` names built-ins with no file behind them; there is nothing to
                % declare for those.
                if isempty(q) || ~contains(q, '/')
                    continue;
                end
                if depsCommon.isUnder(q, mlRoot) || ~depsCommon.isUnder(q, root)
                    continue;
                end
                skip = false;
                for s = 1:numel(skipDirs)
                    if depsCommon.isUnder(q, skipDirs{s})
                        skip = true;
                        break;
                    end
                end
                if ~skip
                    files{end + 1} = q;   %#ok<AGROW>
                end
            end
            files = unique(files);
        end

        function paths = inmemFiles()
        % Every FUNCTION file MATLAB has loaded: .m, .p, .mlx, MEX. Also names built-ins
        % with no file behind them, which the caller's filters drop.
        %
        % Losing this collector costs labels, never a verdict, so a release that changes
        % `inmem`'s return type produces a shorter list rather than a failed run.
            paths = {};
            try
                loaded = inmem('-completenames');
            catch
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
        % This is the half `inmem` cannot see, and it is the important half here: the model
        % itself, every library and referenced model the load pulled in, and every `.sldd`
        % behind them. A missing entry in a `srcs` or a `data` is much more likely to be one
        % of these than a `.m`.
        %
        % LOADED, NOT REFERENCED: a library the model never resolved does not appear, which
        % is the point — this describes what the run reached for, not what it might have.
        % Guarded because a MATLAB with no Simulink reaches this in no mode, but a release
        % that renames one of these would otherwise turn a completed analysis into a
        % failure.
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

        function lines = depthLines(depth)
        % The emitted header's record of which rung this run reached.
        %
        % IT IS IN EVERY MODE'S CAVEAT, and the wording is shared because the fact is: a
        % depth names a ceiling, so a reader of a `static` list knows the deeper rungs were
        % not attempted and a reader of a `codegen` list knows all three were. Without it a
        % weaker list is indistinguishable from a stronger one, and the whole point of
        % offering a ladder is that a reader can tell which rung they are looking at.
            lines = { ...
                sprintf('DEPTH REACHED: %s. A depth names a ceiling, so every rung up to', ...
                        depth); ...
                'it ran and their answers are unioned - a deeper depth can only ever'; ...
                'add files, never remove one.'};
        end

        function scratch = enterScratch()
        % cd into a fresh per-run directory under TMPDIR and return its absolute path.
        %
        % FOR THE RUNGS THAT MAKE SIMULINK WRITE. `slbuild` puts generated code and an
        % `slprj/` in the CURRENT DIRECTORY, a compile puts an `slprj/` there, and Model
        % Advisor puts both that and its HTML report there. Every other rule in this ruleset
        % runs inside a sandbox that is thrown away; this one runs in the user's working
        % copy, so "the current directory" is a folder in their repository and anything left
        % in it turns up in their `git status`.
        %
        % TMPDIR is the launcher's short per-action directory when there is one. `tempdir` is
        % the fallback, and MATLAB's own choice; both are outside the workspace, so anything
        % written here is filtered out of the list by observedFiles rather than declared.
        %
        % THE MODEL MUST ALREADY BE ON THE PATH before this is called - the caller's
        % `addpath` of the model folder is what keeps it loadable from a directory that has
        % nothing to do with it.
            tmpRoot = getenv('TMPDIR');
            if isempty(tmpRoot) || ~isfolder(tmpRoot)
                tmpRoot = tempdir;
            end
            scratch = depsCommon.slashes(tempname(tmpRoot));
            mkdir(scratch);
            cd(scratch);
        end

        function leaveScratch(origDir, scratch)
        % cd back to ORIGDIR and remove SCRATCH. Best effort, in that order.
        %
        % THE CD COMES FIRST because on Windows a directory cannot be removed while it is
        % the current one, so the obvious order silently leaves the tree behind. Failures are
        % swallowed: this runs from an onCleanup, where an error would replace the result the
        % caller already has - or the error that brought us here - with a complaint about
        % housekeeping.
            try
                cd(origDir);
            catch
            end
            try
                if isfolder(scratch)
                    rmdir(scratch, 's');
                end
            catch
            end
        end

        function label = labelFor(rel, root)
        % The label for the workspace-relative path REL, or '' if it is in no package.
        %
        % A FULL label (`//pkg:file`) rather than a package-relative name, so the emitted
        % list can be loaded by any BUILD file and not just the one next to the model. The
        % package is found by walking up for a BUILD file, which is how Bazel itself
        % decides where a package begins.
            label = '';
            parts = strsplit(rel, '/');
            for cut = numel(parts) - 1:-1:0
                pkg = strjoin(parts(1:cut), '/');
                if cut == 0
                    dirAbs = root;
                else
                    dirAbs = [root '/' pkg];
                end
                if isfile([dirAbs '/BUILD.bazel']) || isfile([dirAbs '/BUILD'])
                    label = ['//' pkg ':' strjoin(parts(cut + 1:end), '/')];
                    return;
                end
            end
        end

        function tf = isDerived(q)
        % True for a path the analysis reports that is GENERATED rather than authored.
        %
        % Simulink cache files (.slxc) are the case that matters: the analysis lists the
        % ones sitting next to the model, and they are outputs of a previous build.
        % Recording one as a `srcs` entry would declare a build artifact as a source —
        % Bazel would either not find it on a clean checkout or, worse, treat a stale one
        % as an input.
        %
        % MATCHED AGAINST THE WHOLE FILE NAME, not against `fileparts`'s `ext`: `ext` is
        % only the LAST extension, so a two-part suffix could never match —
        % `model_b.slx.r2024a` arrives as `.r2024a`. The four cases below are asserted
        % in selfTest.
        %
        % Deliberately SHORT, and the entries are not equally well evidenced. `.slxc` is
        % the one OBSERVED here: the analysis reported `model_b.slxc` and
        % `shared_util.slxc` on this repository's own example, and declaring either would
        % have broken a clean checkout. The rest are precautionary. A .mex file or a
        % protected model (.slxp) is generated too, but by a different workflow and then
        % committed, so for this build it is a source like any other and belongs in the
        % list.
        %
        % Matching the file NAME rather than the folder is also what keeps this working
        % with a project open. A project carries its own Simulink cache folder setting and
        % applies it as it opens, so the .slxc files may be reported inside the project's
        % cache folder instead of beside the model. The name is the same either way.
            patterns = { ...
                '\.slxc$', ...                  % Simulink cache file, beside the model
                '\.(mdl|slx)\.r\d{4}[ab]$', ... % model-upgrade backup, e.g. .slx.r2024a
                '\.autosave$'};                 % editor autosave
            [~, name, ext] = fileparts(q);
            base = [name ext];
            tf = false;
            for i = 1:numel(patterns)
                if ~isempty(regexpi(base, patterns{i}, 'once'))
                    tf = true;
                    return;
                end
            end
        end

        function s = starlarkModule(labels, symbol, title, label, caveat)
        % The emitted file: a docstring buildifier accepts, then the list.
        %
        % The docstring carries the regeneration command and the caller's caveat, in that
        % order, because those are the two things a reader of a generated file needs. It
        % does NOT carry a timestamp or a host name: the file is committed and diffed, and
        % a header that changes on every run makes every diff noise.
            header = [{ ...
                ['"""' title]; ...
                ''; ...
                'Regenerate with:'; ...
                sprintf('    bazel run %s', label); ...
                ''}; ...
                caveat(:); ...
                {'"""'; ...
                ''; ...
                ''}];
            if isempty(labels)
                body = sprintf('%s = []', symbol);
            else
                items = cell(numel(labels), 1);
                for i = 1:numel(labels)
                    items{i} = sprintf('    %s,', depsCommon.starlarkString(labels{i}));
                end
                % One entry per line even for a single entry: that is buildifier's stable
                % form for a trailing-comma list, so the emitted file passes a lint check
                % without this function modelling buildifier's line breaking.
                body = [symbol ' = [' newline strjoin(items, newline) newline ']'];
            end
            s = [strjoin(header, newline) body newline];
        end

        function s = starlarkString(v)
        % A double-quoted Starlark string literal, escaped rather than validated.
            s = ['"' strrep(strrep(v, '\', '\\'), '"', '\"') '"'];
        end

        function writeText(p, s)
        % Write S to P with LF endings on every platform, creating the parent if needed.
        % fopen in 'wt' mode would translate to CRLF on Windows, which would make the same
        % run on two hosts produce two different files.
            parent = fileparts(p);
            if ~isempty(parent) && ~isfolder(parent)
                mkdir(parent);
            end
            fid = fopen(p, 'w');
            if fid < 0
                error('rules_matlab:deps:cannotWrite', 'Cannot write "%s".', p);
            end
            closeFile = onCleanup(@() fclose(fid));
            fwrite(fid, s, 'char');
        end

        function s = pluralize(one, many, n)
            if n == 1
                s = one;
            else
                s = many;
            end
        end

        function tf = isUnder(q, root)
        % Path containment on the normalized forms. Case-insensitive on Windows.
            n = numel(root);
            if numel(q) <= n
                tf = false;
                return;
            end
            if ispc
                tf = strncmpi(q, root, n) && q(n + 1) == '/';
            else
                tf = strncmp(q, root, n) && q(n + 1) == '/';
            end
        end

        function selfTest()
        % Assertions over this file's pure helpers. Errors propagate, which is the whole
        % verdict: the test rule reads the exit code and nothing else.
        %
        % What is covered is what has actually gone wrong here, not a sweep for coverage's
        % sake. Two of these cases are regressions: a two-part suffix reaching isDerived,
        % and CRLF reaching writeText. Both were silent — the first read as a working
        % pattern list, the second only differs on Windows, and neither fails until a file
        % the build must not stage is declared or two hosts disagree about a committed
        % file's bytes.
        %
        % The isUnder rows are the one group here that is not a regression. That helper
        % picked up a third caller with the `project` attribute, and what it would get
        % wrong is the same silent kind: a real dependency dropped because its folder name
        % merely starts with the name of the folder being excluded.
        %
        % Each entry point asserts its OWN pure helpers, in its own file, behind its own
        % `--selftest`. Nothing here knows about a model or a test file.

            % isDerived. The .r2024a rows cover the two-part suffix, which matching on
            % `fileparts`'s ext alone would miss.
            derivedCases = { ...
                'model_b.slxc', true; ...
                'a/b/model_b.slxc', true; ...
                'model_b.slx.r2024a', true; ...
                'legacy.mdl.r2010a', true; ...
                'model_b.slx.autosave', true; ...
                'model_b.slx', false; ...
                'model_b_params.m', false; ...
                'shared_util_data.mat', false; ...
                'mdlref_banner.cgt', false; ...
                'my_slxc_helper.m', false};   % 'slxc' in the NAME is not the suffix
            for i = 1:size(derivedCases, 1)
                q = derivedCases{i, 1};
                want = derivedCases{i, 2};
                assert(depsCommon.isDerived(q) == want, ...
                    'rules_matlab:deps:selfTest', ...
                    'isDerived(''%s'') should be %d.', q, want);
            end

            % starlarkString escapes rather than validates, so the two characters that
            % would break the emitted literal have to survive a round trip as escapes.
            assert(strcmp(depsCommon.starlarkString('//a:b'), '"//a:b"'), ...
                'rules_matlab:deps:selfTest', 'starlarkString mangled a plain label.');
            assert(strcmp(depsCommon.starlarkString('a"b'), '"a\"b"'), ...
                'rules_matlab:deps:selfTest', 'starlarkString left a bare quote.');
            assert(strcmp(depsCommon.starlarkString('a\b'), '"a\\b"'), ...
                'rules_matlab:deps:selfTest', 'starlarkString left a bare backslash.');

            % starlarkModule's shape is a lint contract: buildifier's stable form for a
            % trailing-comma list is one entry per line, even when there is one entry.
            caveat = {'A caveat line.'};
            one = depsCommon.starlarkModule({'//a:b'}, 'SYM', 'T', '//x:y', caveat);
            assert(contains(one, sprintf('SYM = [\n    "//a:b",\n]')), ...
                'rules_matlab:deps:selfTest', ...
                'starlarkModule did not emit buildifier''s one-entry-per-line form.');
            assert(contains(one, 'bazel run //x:y'), ...
                'rules_matlab:deps:selfTest', ...
                'the header must name the target that regenerates the file, not a path.');
            % The header carried the wrong label once, from a shadowed loop variable, so
            % the dependency's own label must not be what appears after `bazel run`.
            assert(~contains(one, 'bazel run //a:b'), ...
                'rules_matlab:deps:selfTest', ...
                'the header names a dependency instead of the generating target.');
            % The caller's title and caveat both reach the file, and the docstring closes.
            % An unclosed docstring is the one failure that makes the emitted file
            % unparseable, so it is asserted on every shape this can produce.
            assert(contains(one, '"""T'), 'rules_matlab:deps:selfTest', ...
                'the caller''s title did not reach the emitted docstring.');
            assert(contains(one, 'A caveat line.'), 'rules_matlab:deps:selfTest', ...
                'the caller''s caveat did not reach the emitted docstring.');
            none = depsCommon.starlarkModule({}, 'SYM', 'T', '//x:y', caveat);
            assert(contains(none, 'SYM = []'), ...
                'rules_matlab:deps:selfTest', ...
                'an empty list must still assign the symbol, or a load() of it fails.');
            multi = depsCommon.starlarkModule({'//a:b'}, 'SYM', 'T', '//x:y', ...
                {'One.'; ''; 'Two.'});
            for variant = {one, none, multi}
                assert(count(variant{1}, '"""') == 2, ...
                    'rules_matlab:deps:selfTest', ...
                    'the emitted docstring is not closed; the file would not parse.');
            end

            % isUnder. Pure containment. The row that matters is the sibling prefix — a
            % project folder named `resourcesLib/` must not read as being inside
            % `resources/`, and the separator check is the only thing stopping it.
            assert(depsCommon.isUnder('/w/resources/project/a.xml', '/w/resources'), ...
                'rules_matlab:deps:selfTest', 'isUnder missed a nested path.');
            assert(~depsCommon.isUnder('/w/resourcesLib/a.slx', '/w/resources'), ...
                'rules_matlab:deps:selfTest', ...
                'isUnder matched a sibling whose name merely starts with the root.');
            assert(~depsCommon.isUnder('/w/resources', '/w/resources'), ...
                'rules_matlab:deps:selfTest', ...
                'isUnder called a path a descendant of itself.');
            assert(~depsCommon.isUnder('/w', '/w/resources'), ...
                'rules_matlab:deps:selfTest', 'isUnder inverted containment.');
            if ispc
                % Windows only, and deliberately so: the comparison folds case there
                % because MATLAB and Bazel can disagree about a path's case, and does not
                % on Linux, where two paths differing in case are two files.
                assert(depsCommon.isUnder('/W/Resources/a.xml', '/w/resources'), ...
                    'rules_matlab:deps:selfTest', 'isUnder must fold case on Windows.');
            end

            % definitionTree: only a .prj has a resources/ tree to skip.
            assert(strcmp(depsCommon.definitionTree('/w/P.prj'), '/w/resources'), ...
                'rules_matlab:deps:selfTest', 'definitionTree missed a .prj''s resources/.');
            assert(isempty(depsCommon.definitionTree('/w/matlab.toml')), ...
                'rules_matlab:deps:selfTest', ...
                'definitionTree skipped a resources/ folder beside a matlab.toml.');

            root = depsCommon.slashes(tempname);
            mkdir(root);
            restore = onCleanup(@() rmdir(root, 's'));

            % writeText: LF on every platform. A 'wt' fopen would put CR here on Windows
            % and make two hosts commit different bytes for the same analysis.
            p = [root '/eol.bzl'];
            depsCommon.writeText(p, sprintf('a\nb\n'));
            fid = fopen(p, 'r');
            raw = fread(fid, Inf, 'uint8')';
            fclose(fid);
            assert(~any(raw == 13), 'rules_matlab:deps:selfTest', ...
                'writeText emitted a CR; the same run on two hosts would differ.');
            assert(sum(raw == 10) == 2, 'rules_matlab:deps:selfTest', ...
                'writeText lost a line ending.');

            % labelFor walks up for a BUILD file, which is how Bazel decides where a
            % package begins. Exercised against real directories, since that walk is
            % filesystem work.
            mkdir([root '/pkg/sub']);
            mkdir([root '/nopkg']);
            depsCommon.writeText([root '/BUILD.bazel'], '');
            depsCommon.writeText([root '/pkg/BUILD.bazel'], '');
            assert(strcmp(depsCommon.labelFor('pkg/a.m', root), '//pkg:a.m'), ...
                'rules_matlab:deps:selfTest', 'labelFor missed the obvious package.');
            % The nearest ancestor package owns it, and the name keeps the subdirectory.
            assert(strcmp(depsCommon.labelFor('pkg/sub/a.m', root), '//pkg:sub/a.m'), ...
                'rules_matlab:deps:selfTest', ...
                'labelFor must attribute a subdirectory to its nearest package.');
            % Root packages are real, and '//:x' is their label form - not '///:x'.
            assert(strcmp(depsCommon.labelFor('nopkg/a.m', root), '//:nopkg/a.m'), ...
                'rules_matlab:deps:selfTest', ...
                'labelFor mishandled the root package.');
            delete([root '/BUILD.bazel']);
            assert(isempty(depsCommon.labelFor('nopkg/a.m', root)), ...
                'rules_matlab:deps:selfTest', ...
                'labelFor invented a label for a file in no package.');
            % A plain `BUILD` marks a package too.
            depsCommon.writeText([root '/nopkg/BUILD'], '');
            assert(strcmp(depsCommon.labelFor('nopkg/a.m', root), '//nopkg:a.m'), ...
                'rules_matlab:deps:selfTest', 'labelFor ignored a plain BUILD file.');

            % toLabels, end to end over the filter chain, because the chain is the point
            % of the function and each row below is one branch of it. The silent-skip list
            % is what carries the target's own attributes — the subject and the `.prj` —
            % and getting that wrong puts a model in its own `srcs`.
            depsCommon.writeText([root '/pkg/model.slx'], '');
            files = { ...
                [root '/pkg/model.slx'], ...        % the subject: skipped silently
                [root '/pkg/data.mat'], ...         % kept
                [root '/pkg/model.slxc'], ...       % a build artifact
                '/elsewhere/outside.m'};            % outside the workspace
            got = depsCommon.toLabels(files, root, {[root '/pkg/model.slx']}, '');
            assert(isequal(got, {'//pkg:data.mat'}), ...
                'rules_matlab:deps:selfTest', ...
                'toLabels did not reduce the filter chain to the one real dependency.');
            % Case-folded on Windows, because the silent-skip comparison is what stops a
            % subject MATLAB reported with a different drive-letter case from landing in
            % its own list.
            if ispc
                got = depsCommon.toLabels({[root '/pkg/MODEL.slx']}, root, ...
                    {[root '/pkg/model.slx']}, '');
                assert(isempty(got), 'rules_matlab:deps:selfTest', ...
                    'the silent-skip comparison must fold case on Windows.');
            end

            % filterObserved, one row per branch. This is the collector every rung that RUNS
            % something reports through, and each rule below drops a category that really
            % turned up: MATLAB's own installation (most of what `inmem` returns), the staged
            % copies of these very files (outputs of the tool, inputs to nothing), a built-in
            % with no file behind it, and the scratch directory the deeper rungs write into.
            % A leak in any of them puts something undeclarable in a committed `srcs`.
            staged = [root '/.matlab_deps.123'];
            observed = { ...
                [root '/pkg/callback.m'], ...              % kept
                [root '/pkg/data/DD.sldd'], ...            % kept
                [staged '/depsCommon.m'], ...              % the tool's own staged copy
                [depsCommon.slashes(matlabroot) '/toolbox/simulink/simulink/slbuild.m'], ...
                'sin', ...                                 % a built-in: no path at all
                '', ...                                    % an empty entry
                '/elsewhere/outside.m'};                   % outside the workspace
            got = depsCommon.filterObserved(observed, root, {staged});
            assert(isequal(got, {[root '/pkg/callback.m'], [root '/pkg/data/DD.sldd']}), ...
                'rules_matlab:deps:selfTest', ...
                'filterObserved did not reduce the observed set to the two real files.');
            % A trailing separator on either root must not change the answer: the callers
            % build these by concatenation, so one arriving with a slash is a matter of which
            % caller it came from and not of what the user wrote.
            assert(isequal(depsCommon.filterObserved(observed, [root '/'], {[staged '/']}), got), ...
                'rules_matlab:deps:selfTest', ...
                'filterObserved is sensitive to a trailing separator on its roots.');

            % requireProduct. MATLAB itself is the one product every machine running this
            % has, which makes it the only feature name that can be asserted POSITIVELY
            % here - the rungs' real features (Simulink, Real-Time_Workshop) are exactly
            % what a machine may legitimately lack.
            depsCommon.requireProduct('//x:y', 'static', 'MATLAB', 'MATLAB', 'pwd', '');
            % An unlicensed product fails, and the message carries the four things someone
            % acts on: the target, the depth that asked, the product and the way down.
            try
                depsCommon.requireProduct('//x:y', 'codegen', 'Nonesuch', ...
                    'rules_matlab_no_such_feature', 'pwd', ' Set depth = "compile".');
                error('rules_matlab:deps:selfTest', ...
                    'requireProduct accepted a feature no license can hold.');
            catch err
                assert(strcmp(err.identifier, 'rules_matlab:deps:missingLicense'), ...
                    'rules_matlab:deps:selfTest', ...
                    'an unlicensed product must fail as :missingLicense, got %s.', ...
                    err.identifier);
                assert(contains(err.message, '//x:y') && contains(err.message, 'codegen') && ...
                       contains(err.message, 'Nonesuch') && contains(err.message, 'compile'), ...
                    'rules_matlab:deps:selfTest', ...
                    'the license failure must name the target, the depth, the product and the way down.');
            end
            % Licensed but absent is a DIFFERENT failure, because it is a different fix: a
            % license file lists what the site bought, not what is on this disk.
            try
                depsCommon.requireProduct('//x:y', 'codegen', 'MATLAB', 'MATLAB', ...
                    'rules_matlab_no_such_function', '');
                error('rules_matlab:deps:selfTest', ...
                    'requireProduct accepted a probe that does not resolve.');
            catch err
                assert(strcmp(err.identifier, 'rules_matlab:deps:productNotInstalled'), ...
                    'rules_matlab:deps:selfTest', ...
                    'a missing entry point must fail as :productNotInstalled, got %s.', ...
                    err.identifier);
            end

            % depthLines is what makes a weaker list visibly weaker, so the one thing it
            % must do is name the rung it reached.
            for rung = {'static', 'compile', 'codegen', 'run'}
                text = strjoin(depsCommon.depthLines(rung{1}), newline);
                assert(contains(text, rung{1}), 'rules_matlab:deps:selfTest', ...
                    'depthLines did not record the depth "%s".', rung{1});
            end

            % enterScratch / leaveScratch, asserted as a pair. The rows that matter are the
            % last two: on Windows a directory cannot be removed while it is the current one,
            % so cd-then-rmdir is the only order that works and the obvious one leaves the
            % tree behind while reporting success. Since these rungs make Simulink write an
            % `slprj/` and generated code into the current directory, and this tool runs in
            % the user's working copy, a leak here is a leak into their repository.
            before = depsCommon.slashes(pwd);
            scratch = depsCommon.enterScratch();
            assert(isfolder(scratch), 'rules_matlab:deps:selfTest', ...
                'enterScratch did not create its directory.');
            assert(~strcmpi(depsCommon.slashes(pwd), before), ...
                'rules_matlab:deps:selfTest', 'enterScratch did not change directory.');
            depsCommon.leaveScratch(before, scratch);
            assert(strcmpi(depsCommon.slashes(pwd), before), ...
                'rules_matlab:deps:selfTest', 'leaveScratch did not restore the directory.');
            assert(~isfolder(scratch), 'rules_matlab:deps:selfTest', ...
                'leaveScratch left the scratch directory behind.');

            disp('depsCommon: selftest passed');
        end
    end
end
