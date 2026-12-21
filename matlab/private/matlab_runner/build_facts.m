function [txt, copies, bzlTxt] = build_facts(biPath, codegenRoot, label, inherited)
%build_facts - Bazel-consumable facts from one code generation run
%   [TXT, COPIES] = build_facts(biPath, codegenRoot) loads the RTW.BuildInfo that
%   code generation wrote and returns a JSON document describing the build: the
%   preprocessor defines, a curated set of configuration tokens, the model-reference
%   graph, and the complete dependency closure with each file's location and role. The
%   captured tree holds what code generation WROTE; this document holds what a consumer
%   needs to KNOW about it.
%
%   [TXT, COPIES, bzlTxt] = build_facts(biPath, codegenRoot, LABEL) also returns the
%   SAME facts as a Starlark module — `FACTS = struct(...)` — with LABEL named in its
%   header as the target to rebuild. Both renderings walk one struct, so neither can
%   drift from the other. The Starlark one exists because the file list is a BUILD INPUT:
%   cc_library needs File objects at analysis time, Bazel cannot enumerate a tree
%   artifact that early, and Starlark is the only thing it can load then. JSON stays for
%   consumers that run LATER — an IDE, clangd, a report.
%
%   COPIES is an Nx1 struct array of `src` (absolute) -> `dest` (codegenRoot-relative)
%   for the closure files that live OUTSIDE the captured tree and must be brought into
%   it. The caller performs the copy — see run_simulink_codegen.m. This function
%   decides WHAT is copied and WHERE it lands, being the only place that resolves
%   anchors, but writes nothing.
%
%   ANCHORED PATHS. Every path in the output is relative to a named anchor:
%
%     anchor         relative to                        category
%     -------------  --------------------------------   ------------
%     "codegen"      codegenRoot (the captured tree)    "generated"
%     "codegen"      codegenRoot, under _matlabroot/    "matlabroot"
%     "workspace"    the action's working directory     "custom"
%
%   A path under none of those is an ERROR rather than an absolute path in the output,
%   because absolute paths are meaningless to whatever reads this document — by
%   construction a later build phase, or another machine. Separators are always "/", on
%   every platform.
%
%   MODELREFS is anchored too, after a resolution step. buildInfo stores a linkable's
%   Path with the build tokens still in it — "$(START_DIR)/slprj/ert/x" — and
%   $(START_DIR) is the ANCHOR FOLDER by MATLAB's own definition:
%   coder.make.internal.getLinkObjectPaths reaches a model reference library by stripping
%   that token and joining the remainder onto Settings.LocalAnchorDir. The other two
%   tokens a stored path can carry are expanded with the same calls packngo_file_list
%   applies to the file closure, so the linkable graph and the file list cannot disagree
%   about what a token means.
%
%   A linkable that survives all of that — still tokenised, or resolving outside every
%   anchor — is reported UNANCHORED, exactly as buildInfo stored it, with anchor "token".
%   That is a library from outside this build, so the absence of a resolution is said out
%   loud rather than treated as an error; nothing this build produced depends on it.
%
%   RESOLVED WORKSPACE ROOTS. On Windows the working directory's immediate subdirectories
%   are DIRECTORY JUNCTIONS pointing at the real source tree, and MATLAB reports a file
%   it opened through one at its canonical target path, not at the path it was reached
%   by. Such a path is under no anchor above. So the anchor list is extended with one
%   entry per junction: the resolved target as the root, and the subdirectory's own name
%   as the prefix its contents are reported under. A file the working directory reaches
%   as `pkg/x.c` and MATLAB reports as `D:/src/pkg/x.c` comes back as `pkg/x.c`, against
%   the "workspace" anchor like any other working-directory path — the anchor vocabulary
%   does not grow. `what` IS THE ONLY MATLAB PRIMITIVE THAT FOLLOWS A JUNCTION: `dir`,
%   `fileattrib` and java.io.File.getCanonicalPath all report the junction unchanged.
%
%   MATLABROOT FILES ARE MATERIALIZED. Code generation references shared runtime sources
%   (rt_nonfinite.c, rt_logging.c, rt_main.c, ext_work.h, ...) in place under the MATLAB
%   installation instead of copying them into the build folder, so they are absent from
%   the captured tree while the generated code still includes and links against them.
%   They are copied into the tree under a reserved `_matlabroot/` subdirectory, at their
%   matlabroot-relative paths, and reported against the "codegen" anchor like everything
%   else — one anchor, all of it inside a Bazel artifact, so compiling the output
%   requires no MATLAB at all.
%
%   `category` nevertheless says "matlabroot" for those entries: the anchor says where a
%   consumer FINDS a file, the category says where it CAME FROM.
%
%   OUTPUTS is the dependency closure PackageGeneratedCodeAndArtifacts would pack (see
%   packngo_file_list — no zip is written), with each entry's role and buildInfo group
%   attached. INCLUDEDIRS is the distinct set of directories holding those headers, ready
%   to become -I flags.
%
%   ORDER. OUTPUTS keeps the closure's order, except for the `Automatic` headers: MATLAB
%   sorts those by ABSOLUTE path, so where it is installed would decide their order and
%   the same model would give a different document on another machine. They are sorted
%   by the path recorded here.
%
%   INPUTS is the other half: the files the build READ. TWO INDEPENDENT COLLECTORS FEED
%   IT. dependencies.fileDependencyAnalysis walks the model's own references — referenced
%   models, libraries, data dictionaries, model workspace MAT-files, code templates,
%   callback scripts — and the loaded-file set (capturedFiles) reports the code this
%   build actually EXECUTED, which is the only way a file reached by a name computed at
%   run time gets seen. Both are filtered down to the ones neither generated by this
%   build nor part of the MATLAB installation, leaving the set that has to be reachable
%   for the build to be repeatable somewhere else.
%
%   Every INPUTS entry is workspace-anchored, so its path can be read as a label.
%   `origin` names the mechanism that reported it — a checksum table, the analysis, or
%   `inmem` for the runtime capture — and the vocabulary is deliberately OPEN: a list
%   assembled from some other capture, or by hand, is the same document with different
%   origins.
%
%   INPUTS IS A FLOOR, NOT A CEILING. A script invoked through a constructed filename is
%   reported, with `origin` saying how. NOT covered: a MEX file's own reads, and DATA
%   reached by a computed name, since the capture sees code. So a declaration can be
%   checked AGAINST this list, and reasonably generated from it as a starting point, but
%   a build that passes on one host and stages nothing extra is still the only proof a
%   declaration is complete.
%
%   ENTRYPOINTS lists the OUTPUTS paths that define main(). It is DERIVED here rather
%   than passed through, because buildInfo reports nothing that distinguishes an entry
%   point: a generated ert_main.c shares the model source's 'BuildDir' group, and
%   rt_main.c's is 'Legacy'. The consumer needs it because a translation unit defining
%   main() cannot go into a library that something else links — see definesMain for how
%   it is established, and codegen_srcs / codegen_main_srcs for the two lists it splits.
%   A sparse top-level list rather than a flag on every OUTPUTS entry, since at most one
%   file in a closure is an entry point. Like INCLUDEDIRS it is emitted from the same
%   walk as OUTPUTS, so it cannot name a path OUTPUTS does not have.
%
%   Deliberately EXCLUDED, because they would make the document depend on the machine
%   that produced it: Settings.LocalAnchorDir, Settings.Matlabroot, and the |>COMPUTER<|
%   / |>MEXEXT<| tokens (the generating host's architecture).
%
%   INHERITED PATHS ARE NOT THIS BUILD'S OUTPUT. build_facts(..., INHERITED) takes a
%   containers.Map whose keys are lowercased codegenRoot-relative paths that a DEPENDENCY
%   generated and this build was merely given — see run_simulink_codegen.m for how they
%   get there. Any closure entry that resolves to one of them is dropped from OUTPUTS,
%   from INCLUDEDIRS, and from COPIES.
%
%   The filter has to live here rather than being a matter of deleting files afterwards,
%   because this list is derived from the dependency CLOSURE, not from a directory walk:
%   removing a file from the tree would leave the document still claiming it. Dropping it
%   here also keeps a shared runtime source out of COPIES a second time, since a
%   dependency that already copied one staged it under the same `_matlabroot/` path.
%
%   A dropped header's directory disappears from INCLUDEDIRS with it, which is correct
%   for the graph this serves: the -I reaches the compile through the dependency's own
%   library rather than through this target, the same way the file itself does.

%   Copyright 2026 The MathWorks, Inc.

    arguments
        biPath
        codegenRoot
        label = ''
        inherited = []
    end
    % Empty, or left out, means no inherited paths.
    if isempty(inherited)
        inherited = containers.Map('KeyType', 'char', 'ValueType', 'char');
    end

    % One load, one prep. packngo_file_list applies the post-load fix-up and the
    % updateFilePathsAndExtensions / findIncludeFiles prep, then hands back both the
    % dependency closure and the handle it prepared. Metadata MUST come from that
    % handle: a separately loaded one has an empty Inc collection (no
    % findIncludeFiles) and a blank ComponentBuildFolder (no fix-up).
    [closure, bi] = packngo_file_list(biPath);

    anchors = buildAnchors(codegenRoot);

    f = struct();
    % The document's shape. A consumer reads this first and fails loudly on a value
    % it does not know, rather than misreading a field that moved.
    f.schema = 5;
    f.model = char(bi.ComponentName);
    f.release = tokenValue(bi, '|>RELEASE_VERSION<|');

    % --- preprocessor defines, in buildInfo order (semantic, not sorted) -------
    D = bi.Options.Defines;
    defs = repmat(struct('key', '', 'value', '', 'flag', ''), 0, 1);
    for i = 1:numel(D)
        k = char(D(i).Key);
        v = char(D(i).Value);
        if isempty(v)
            flag = ['-D' k];
        else
            flag = ['-D' k '=' v];
        end
        defs(end+1, 1) = struct('key', k, 'value', v, 'flag', flag); %#ok<AGROW>
    end
    f.defines = defs;

    % --- curated configuration tokens (host-specific ones omitted on purpose) --
    keep = { '|>TGT_FCN_LIB<|', '|>TARGET_LANG_EXT<|', '|>CODE_INTERFACE_PACKAGING<|', ...
             '|>GEN_SAMPLE_MAIN<|', '|>MULTITASKING<|', '|>MEM_ALLOC<|', '|>MODELREFS<|' };
    cfg = struct();
    for i = 1:numel(keep)
        name = regexprep(keep{i}, '^\|>|<\|$', '');
        cfg.(name) = tokenValue(bi, keep{i});
    end
    f.config = cfg;

    % --- model-reference / linkable graph -------------------------------------
    refs = repmat(struct('name', '', 'path', '', 'anchor', '', ...
                         'linkOnly', false, 'precompiled', false, ...
                         'hasChildBuildInfo', false), 0, 1);
    for prop = {'ModelRefs', 'LinkObj'}
        L = bi.(prop{1});
        for i = 1:numel(L)
            hasChild = false;
            try
                hasChild = ~isempty(L(i).BuildInfoHandle);
            catch
                % Older/!hierarchical build infos expose no handle; absence is
                % itself the fact worth recording, not an error.
            end
            [refPath, refAnchor] = linkablePath(char(L(i).Path), bi, anchors);
            refs(end+1, 1) = struct( ...
                'name', char(L(i).Name), ...
                'path', refPath, ...
                'anchor', refAnchor, ...
                'linkOnly', logical(L(i).LinkOnly), ...
                'precompiled', logical(L(i).Precompiled), ...
                'hasChildBuildInfo', hasChild); %#ok<AGROW>

        end
    end
    f.modelRefs = refs;

    % --- files the build READ -------------------------------------------------
    f.inputs = modelInputs(f.model, anchors, codegenRoot);

    % --- dependency closure, anchored, with role + group ----------------------
    % The closure (computed above) is authoritative for WHICH files matter: it
    % applies the AUTOSAR stub removal and token expansion. The model's build info,
    % then its children's, supply each file's role and group, which the closure omits.
    meta = fileMetadata(bi);

    entries = repmat(struct('path', '', 'anchor', '', 'category', '', ...
                            'role', '', 'group', ''), 0, 1);
    mains = {};
    copies = repmat(struct('src', '', 'dest', ''), 0, 1);
    seenDest = {};
    for i = 1:numel(closure)
        src = closure{i};
        [rel, anchor, category] = anchorPath(src, anchors);

        % A file outside the captured tree is brought INTO it, and reported at
        % where it will then be found. The anchor changes; the category does not,
        % so provenance survives the move. Where it LANDS is decided before the
        % inherited check below, because that is the path a dependency would have
        % staged it at.
        needsCopy = strcmp(anchor, 'matlabroot');
        if needsCopy
            dest = [matlabrootSubdir() '/' rel];
            rel = dest;
            anchor = 'codegen';
        end

        % A path a dependency already generated belongs to that dependency's target,
        % which declares it as ITS output. Recording it here as well would have two
        % targets claim one file — and since Bazel deduplicates by label rather than
        % by content, a shared source would then be compiled twice and collide at
        % link. The file is still present for THIS build to use; it is simply not
        % this build's output.
        if strcmp(anchor, 'codegen') && isKey(inherited, lower(rel))
            continue;
        end

        if needsCopy && ~any(strcmp(seenDest, rel))
            seenDest{end+1} = rel;                                        %#ok<AGROW>
            copies(end+1, 1) = struct('src', slashes(src), 'dest', rel);  %#ok<AGROW>
        end

        m = lookupMetadata(meta, src);

        entries(end+1, 1) = struct( ...
            'path', rel, ...
            'anchor', anchor, ...
            'category', category, ...
            'role', m.role, ...
            'group', m.group); %#ok<AGROW>

        % Whether this translation unit defines main() is established HERE, by
        % reading it, because this is the only place that can. Collected as a sparse
        % list rather than a flag on every entry: it is true for at most one file in
        % a typical closure, and a `false` on each of the other thirty is noise in a
        % file whose whole purpose is to be read in a diff before it is committed.
        % Only a source can be an entry point, so nothing else is read.
        if strcmp(m.role, 'source') && definesMain(src)
            mains{end+1} = rel; %#ok<AGROW>
        end
    end
    % Sort the `Automatic` headers by recorded path (see ORDER above). MATLAB's own order
    % depends on where it is installed, and was never include precedence; INCLUDEDIRS
    % below follows this one.
    auto = find(strcmp({entries.group}, 'Automatic') & strcmp({entries.role}, 'include'));
    if numel(auto) > 1
        [~, order] = sort(lower({entries(auto).path}));
        entries(auto) = entries(auto(order));
    end
    f.outputs = entries;

    % Paths that also appear in OUTPUTS, never a set of their own: the list is built in
    % the same walk, from the same anchored REL, so the two cannot disagree.
    f.entryPoints = mains;

    % --- include directories, ready to become -I ------------------------------
    % Distinct parent directories of every header in the closure, in first-seen
    % order. Order is preserved rather than sorted so a consumer that emits these
    % as -I flags reproduces buildInfo's own precedence.
    seen = {};
    dirs = repmat(struct('path', '', 'anchor', '', 'category', ''), 0, 1);
    for i = 1:numel(entries)
        if ~strcmp(entries(i).role, 'include')
            continue;
        end
        d = fileparts(entries(i).path);
        key = [entries(i).anchor '|' d];
        if any(strcmp(seen, key))
            continue;
        end
        seen{end+1} = key;   %#ok<AGROW>
        dirs(end+1, 1) = struct( ...
            'path', d, ...
            'anchor', entries(i).anchor, ...
            'category', entries(i).category); %#ok<AGROW>

    end
    f.includeDirs = dirs;

    % jsonencode renders a 1x1 struct array as an OBJECT and an Nx1 as an ARRAY, so
    % a model with exactly one define / ref / file would emit a different SHAPE than
    % one with two. Force every list to a cell array, which always renders as [...].
    f.defines     = num2cell(f.defines);
    f.modelRefs   = num2cell(f.modelRefs);
    f.inputs      = num2cell(f.inputs);
    f.outputs     = num2cell(f.outputs);
    f.includeDirs = num2cell(f.includeDirs);

    txt = jsonencode(f, 'PrettyPrint', true);
    bzlTxt = starlarkModule(f, label);
end

function s = starlarkModule(f, label)
% Render F as a loadable Starlark module assigning FACTS.
%
% The docstring is not decoration: buildifier requires one, and this file is
% committed, so it is linted like any other source. The header names the target to
% rebuild because whoever hits a stale list needs the command, not an explanation.
%
% --run_validations=false is part of that command, not advice: once this file is
% committed, the codegen target checks it on every build, and that check fails every
% target that depends on it, the facts-update target included.
    if isempty(label)
        how = 'Rebuild the simulink_codegen target, then run its facts-update target.';
    else
        how = sprintf('bazel run %s.update_facts --run_validations=false', label);
    end
    header = { ...
        sprintf('"""Build facts for %s. GENERATED FILE - DO NOT EDIT.', f.model); ...
        ''; ...
        'Regenerate with:'; ...
        sprintf('    %s', how); ...
        ''; ...
        'Read this through the helpers in @rules_matlab//matlab:defs.bzl'; ...
        '(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,'; ...
        'model_inputs) rather than by indexing the fields directly.'; ...
        '"""'; ...
        ''; ...
        ''};
    s = [strjoin(header, newline) starlarkAssign(f)];
end

function s = starlarkAssign(f)
% `FACTS = struct(...)` over F's fields, in F's own order.
    names = fieldnames(f);
    parts = cell(numel(names), 1);
    for i = 1:numel(names)
        parts{i} = sprintf('    %s = %s,', names{i}, starlarkValue(f.(names{i}), 1));
    end
    s = ['FACTS = struct(' newline strjoin(parts, newline) newline ')'];
end

function s = starlarkValue(v, depth)
% Starlark literal for the value kinds this document contains: char, numeric or
% logical scalar, cell (a list) and 1x1 struct (a dict).
%
% Collections are always emitted one entry per line, even when they would fit on
% one. That is buildifier's stable form for a trailing-comma collection, so the
% emitted file survives `buildifier -mode=check` without this function having to
% model buildifier's line-breaking rules.
    pad = repmat('    ', 1, depth);
    inner = repmat('    ', 1, depth + 1);
    if ischar(v)
        s = starlarkString(v);
    elseif islogical(v) && isscalar(v)
        if v
            s = 'True';
        else
            s = 'False';
        end
    elseif isnumeric(v) && isscalar(v)
        s = num2str(v);
    elseif iscell(v)
        if isempty(v)
            s = '[]';
            return;
        end
        items = cell(numel(v), 1);
        for i = 1:numel(v)
            items{i} = [inner starlarkValue(v{i}, depth + 1) ','];
        end
        s = ['[' newline strjoin(items, newline) newline pad ']'];
    elseif isstruct(v) && isscalar(v)
        names = fieldnames(v);
        if isempty(names)
            s = '{}';
            return;
        end
        items = cell(numel(names), 1);
        for i = 1:numel(names)
            items{i} = sprintf('%s%s: %s,', inner, starlarkString(names{i}), ...
                               starlarkValue(v.(names{i}), depth + 1));
        end
        s = ['{' newline strjoin(items, newline) newline pad '}'];
    else
        error('rules_matlab:buildFacts:unrenderable', ...
            'Cannot render a %s as a Starlark literal.', class(v));
    end
end

function s = starlarkString(v)
% Starlark string literal, ESCAPED rather than validated. Paths in this document
% are already constrained (simulink_codegen_files rejects the shell-significant
% characters), but a config value is free text copied out of the model, so
% refusing a quote would fail the build for a legitimate model.
    v = strrep(v, '\', '\\');
    v = strrep(v, '"', '\"');
    v = strrep(v, sprintf('\n'), '\n');
    v = strrep(v, sprintf('\r'), '\r');
    v = strrep(v, sprintf('\t'), '\t');
    s = ['"' v '"'];
end

function d = matlabrootSubdir()
% The reserved subdirectory of the captured tree that installation sources are
% copied into, mirroring their matlabroot-relative layout. Defined once here
% because it is a CONTRACT: docs/rules.md documents it, and whatever compiles the
% output resolves include directories through it. The leading underscore marks it
% as the one part of the tree Simulink did not write; no code generation artifact
% collides with it.
    d = '_matlabroot';
end

function anchors = buildAnchors(codegenRoot)
% The anchors a path may be reported against, MOST SPECIFIC FIRST. Order matters
% twice over: the captured tree lives inside the action's working directory, so
% "codegen" must be tried before "workspace" or every generated file would be
% reported as custom; and the resolved-root anchors come LAST, so they only ever
% catch what the working directory itself did not.
%
% PREFIX is what a match contributes ahead of the relative remainder. It is empty
% for the three roots that a path is genuinely inside, and the subdirectory's own
% name for a resolved root, whose contents are reached one level down.
    anchors = struct( ...
        'name',     {'codegen',   'matlabroot', 'workspace'}, ...
        'root',     {absDir(codegenRoot), absDir(matlabroot), absDir(pwd)}, ...
        'prefix',   {'',          '',           ''}, ...
        'category', {'generated', 'matlabroot', 'custom'});
    anchors = [anchors, resolvedWorkspaceAnchors(absDir(pwd))];
end

function anchors = resolvedWorkspaceAnchors(workspaceRoot)
% One anchor per subdirectory of WORKSPACEROOT that resolves somewhere else.
%
% Windows builds run in a working directory whose entries are directory junctions
% into the real source tree, and MATLAB reports a file it opened through one at the
% junction's TARGET. Such a path is under no anchor, so without this the build fails
% on any file read from the source tree by name rather than through the tree it
% generated. `what` is used because it is the only MATLAB primitive that follows a
% junction — `dir`, `fileattrib` and java.io.File.getCanonicalPath all hand the
% junction path straight back, so none of them can see the mapping at all.
%
% Only genuine redirections are recorded. A subdirectory that resolves to itself
% would produce an anchor equal to the workspace one already in the list.
    anchors = repmat(struct('name', '', 'root', '', 'prefix', '', 'category', ''), 1, 0);
    listing = dir(workspaceRoot);
    for i = 1:numel(listing)
        if ~listing(i).isdir || any(strcmp(listing(i).name, {'.', '..'}))
            continue;
        end
        here = [workspaceRoot '/' listing(i).name];
        target = resolveDir(here);
        if isempty(target) || strcmpi(target, here)
            continue;
        end
        anchors(1, end+1) = struct( ...
            'name', 'workspace', ...
            'root', target, ...
            'prefix', listing(i).name, ...
            'category', 'custom'); %#ok<AGROW>
    end
end

function p = resolveDir(d)
% D with junctions and symlinks followed, or '' if it cannot be resolved. `what`
% returns the real location of a directory it can see; anything it cannot is not a
% directory this build reached through.
    p = '';
    try
        w = what(d);
    catch
        return;
    end
    if isempty(w) || isempty(w(1).path)
        return;
    end
    p = slashes(w(1).path);
    p = regexprep(p, '/+$', '');
end

function [rel, anchor, category] = anchorPath(p, anchors)
% Report P relative to the first anchor that contains it. No absolute path is ever
% returned: a path under no anchor is a hard error, because emitting it absolute
% would produce a document that silently fails to resolve on the consuming side.
    q = slashes(p);
    [rel, anchor, category, found] = anchorMatch(q, anchors);
    if found
        return;
    end

    % Nothing contained it. Before failing, cover the one way a path that IS an input
    % can read as though it were not: a per-FILE symlink. Bazel's Linux sandbox builds
    % the input tree by creating real directories and symlinking each file into them,
    % so the directory-level redirections resolvedWorkspaceAnchors picks up on Windows
    % do not exist, and MATLAB reports the file it opened at the link's TARGET — a path
    % in the source tree, under no anchor. Without this, generating `model_a` under
    % --config=linux_host_sandbox fails on `shared_util.slx`, a file the action declares
    % and stages, reported as <source-tree>/codegen/modelref/shared_util.slx.
    linked = workspaceLinkTo(q, anchors);
    if ~isempty(linked)
        [rel, anchor, category, found] = anchorMatch(linked, anchors);
        if found
            return;
        end
    end

    error('rules_matlab:buildFacts:unanchoredPath', ...
        ['Generated build depends on "%s", which is under none of the known ' ...
         'anchors:\n%s' ...
         'Every recorded path must be anchor-relative — an absolute path would ' ...
         'not resolve for whatever consumes this build.'], ...
        p, anchorSummary(anchors));
end

function [rel, anchor, category, found] = anchorMatch(q, anchors)
% The first anchor containing Q, or FOUND false. Split out of anchorPath so the
% per-file-symlink fallback can run the same containment test a second time against a
% different spelling of the same file, with no chance of the two drifting apart.
    rel = '';
    anchor = '';
    category = '';
    found = false;
    for i = 1:numel(anchors)
        root = anchors(i).root;
        if ~isUnder(q, root)
            continue;
        end
        rel = q(numel(root) + 1:end);
        rel = regexprep(rel, '^/+', '');
        if ~isempty(anchors(i).prefix)
            rel = [anchors(i).prefix '/' rel]; %#ok<AGROW>
        end
        anchor = anchors(i).name;
        category = anchors(i).category;
        found = true;
        return;
    end
end

function [rel, anchor] = linkablePath(stored, bi, anchors)
% A linkable's stored Path, resolved and then anchored like every other path here.
%
% Two steps, in this order. $(START_DIR) is replaced by the anchor folder, which is
% what MATLAB itself means by the token — coder.make.internal.getLinkObjectPaths
% strips it and joins the remainder onto Settings.LocalAnchorDir to reach a model
% reference library, and this does the same. Only then, and only if a token is still
% there, are the remaining two resolved through the same calls packngo_file_list uses
% on the file closure; skipping them when there is nothing to expand keeps a resolver
% call off the common path.
%
% REL is anchor-relative and ANCHOR names the anchor, exactly as for a file — unless
% the path resolves to nothing known, in which case STORED comes back unchanged with
% anchor "token". See the header for why that is reported rather than raised.
    resolved = slashes(stored);

    tok = '$(START_DIR)';
    anchorDir = regexprep(slashes(char(bi.Settings.LocalAnchorDir)), '/+$', '');
    if ~isempty(anchorDir) && strncmp(resolved, tok, numel(tok))
        % Joined by hand rather than with regexprep, whose replacement string would
        % read a "$" in the anchor directory as a capture group. The remainder can be
        % empty — "$(START_DIR)" alone is the anchor folder itself.
        rest = regexprep(resolved(numel(tok) + 1:end), '^/+|/+$', '');
        if isempty(rest)
            resolved = anchorDir;
        else
            resolved = [anchorDir '/' rest];
        end
    end

    if hasBuildToken(resolved)
        [mwArch, spkgRoot] = buildTokenValues(bi);
        resolved = strrep(resolved, '$(MW_TARGET_ARCH)', mwArch);
        resolved = strrep(resolved, '$(SPKG_ROOT)', slashes(spkgRoot));
    end

    if ~hasBuildToken(resolved)
        [rel, anchor, found] = anchorDirPath(resolved, anchors);
        if found
            return;
        end
    end

    rel = slashes(stored);
    anchor = 'token';
end

function tf = hasBuildToken(p)
% True while P still carries a $()/${}/$<> build token. The same test packngo_file_list
% prunes the file closure with, so "unresolved" means the same thing in both lists.
    tf = ~isempty(regexp(p, '\$[\({<].*?[\)}>]', 'once'));
end

function [rel, anchor, found] = anchorDirPath(q, anchors)
% Anchor a DIRECTORY path. anchorMatch answers for anything an anchor strictly
% contains; a directory can also BE an anchor root, which a file never can, so that one
% case is settled here rather than by loosening the containment test every file path in
% this document goes through. PREFIX is the whole answer there: empty for a root a path
% is genuinely inside, and the subdirectory's own name for a resolved root.
    [rel, anchor, ~, found] = anchorMatch(q, anchors);
    if found
        return;
    end
    for i = 1:numel(anchors)
        if strcmpi(q, anchors(i).root)
            rel = anchors(i).prefix;
            anchor = anchors(i).name;
            found = true;
            return;
        end
    end
end

function link = workspaceLinkTo(target, anchors)
% The path inside the working directory that resolves to TARGET, or '' if none does.
%
% The input tree mirrors the workspace layout, so the link sits at the same relative
% path the file has in the source tree — whose root this code does not know and is not
% told. So probe the tails of TARGET, longest first, and keep the first one that both
% exists under the working directory and canonicalizes back to TARGET. Longest first
% because it is the most specific mirror of the layout; the canonical-path test is what
% makes a coincidental name match impossible, so a wrong tail cannot be accepted.
%
% Cost is a handful of `exist` calls on a path that was about to be a hard error, so
% only a build that would otherwise fail pays for it.
    link = '';
    root = '';
    for i = 1:numel(anchors)
        if strcmp(anchors(i).name, 'workspace') && isempty(anchors(i).prefix)
            root = anchors(i).root;
            break;
        end
    end
    if isempty(root)
        return;
    end

    parts = strsplit(target, '/');
    for first = 2:numel(parts)
        candidate = [root '/' strjoin(parts(first:end), '/')];
        % isfile, NOT exist(...,'file') == 2: `exist` classifies by MATLAB file TYPE,
        % and a model file answers 4 rather than 2 — exist('a.slx','file') is 4 — so
        % the ~= 2 form silently skips exactly the inputs this is for.
        if ~isfile(candidate)
            continue;
        end
        % R2026b reports a .slmx at the sandbox symlink's own target, one link short of the
        % real file, so TARGET is canonicalized too.
        resolved = resolveFile(candidate);
        if strcmp(resolved, target) || strcmp(resolved, resolveFile(target))
            link = candidate;
            return;
        end
    end
end

function p = resolveFile(f)
% F with symlinks followed, or '' if it cannot be resolved.
%
% java.io.File rather than `what`, which only answers for directories. It follows
% POSIX symlinks, which is the only case this exists for; on Windows it hands a
% junction path straight back, and directory junctions are already covered by
% resolvedWorkspaceAnchors.
    p = '';
    try
        p = slashes(char(java.io.File(f).getCanonicalPath()));
    catch
    end
end

function s = anchorSummary(anchors)
% The anchor list as indented `name: root` lines, for an error message. Every
% anchor is shown, resolved roots included: which roots were in play is the first
% thing anyone diagnosing an unanchored path needs.
    lines = cell(numel(anchors), 1);
    for i = 1:numel(anchors)
        label = anchors(i).name;
        if ~isempty(anchors(i).prefix)
            label = [anchors(i).name ' (' anchors(i).prefix ')'];
        end
        lines{i} = sprintf('  %-22s %s\n', [label ':'], anchors(i).root);
    end
    s = strjoin(lines, '');
end

function inputs = modelInputs(modelName, anchors, codegenRoot)
% The files this build READ, workspace-anchored, each tagged with the mechanism that
% knows about it.
%
% dependencies.fileDependencyAnalysis is the collector rather than the rebuild
% checksum tables: the tables are narrower, and a change to a parameter script that
% alters the generated code changes NO table entry at all — Simulink notices the
% effect of such a file, not the file — so a staleness signal built on the tables
% would miss it.
%
% Failure is loud. A document that quietly recorded zero inputs would satisfy every
% check that reads it while describing nothing, which is worse than not producing it.
%
% TWO COLLECTORS, because one of them is measurably blind. The static analysis reads
% the model and the files it can follow from it; a script a callback reaches through a
% filename it BUILDS AT RUN TIME is read by this build and reported by neither the
% analysis nor any checksum table. capturedFiles mines the loaded-file set for exactly
% that case. The static pass runs FIRST and the list is deduplicated by path, so a file
% both collectors see keeps the more specific origin and the capture only ever ADDS
% lines.
    raw = dependencyList(modelName);

    % Derived rather than passed, the same way run_simulink_codegen.m derives
    % [absOut '_work']. A target with no `setup` simply has nothing under the name.
    % codegenRoot arrives in the caller's separators, so capturedFiles normalizes it
    % before comparing.
    captured = capturedFiles(anchors, [codegenRoot, '_setup']);
    sources = [reshape(raw, [], 1); reshape(captured, [], 1)];
    fromCapture = [false(numel(raw), 1); true(numel(captured), 1)];

    try
        origins = harvestChecksumNames(codegenRoot);
    catch
        % The tables are an undocumented internal store, so a release may reshape
        % them. They only refine `origin` here, and every entry has a correct
        % fallback, so a shape this does not understand costs a label, not a build.
        origins = containers.Map('KeyType', 'char', 'ValueType', 'char');
    end

    % Simulink's build cache is deliberately OUTSIDE the codegen root (see
    % run_simulink_codegen.m), so the "generated by this build" test below does not
    % cover it. Asked of Simulink rather than reconstructed, because the caller is what
    % set it.
    cacheRoot = cacheFolder();

    inputs = repmat(struct('path', '', 'anchor', '', 'origin', ''), 0, 1);
    seen = {};
    for i = 1:numel(sources)
        src = sources{i};
        [~, base, ext] = fileparts(src);

        % Written by this action, not read by it.
        if strcmpi(ext, '.slxc')
            continue;
        end
        if ~isempty(cacheRoot) && isUnder(slashes(src), cacheRoot)
            continue;
        end

        % The model under build is named by the rule's own `model` attribute, so
        % repeating it as an input would have a consumer declare it twice.
        if strcmpi(base, modelName) && any(strcmpi(ext, {'.slx', '.mdl', '.slxp'}))
            continue;
        end

        [rel, anchor, category] = anchorPath(src, anchors);

        % Generated by this build, and already reported in OUTPUTS.
        if strcmp(anchor, 'codegen')
            continue;
        end

        % Installation content. Which release was used is already part of what
        % identifies this build, and pinning individual toolbox files on top of that
        % would make every recorded input list specific to one installation layout.
        if strcmp(category, 'matlabroot')
            continue;
        end

        if any(strcmp(seen, rel))
            continue;
        end
        seen{end+1} = rel;   %#ok<AGROW>

        key = lower([base ext]);
        if fromCapture(i)
            % Named for the mechanism rather than for what it means, the way the
            % checksum-table origins are: a reviewer seeing this value should be able
            % to go and ask the same question of the same MATLAB function.
            origin = 'inmem';
        elseif origins.isKey(key)
            origin = origins(key);
        else
            origin = 'fileDependencyAnalysis';
        end

        inputs(end+1, 1) = struct( ...
            'path', rel, ...
            'anchor', anchor, ...
            'origin', origin); %#ok<AGROW>
    end

    % SORTED, because this list is a SET and the order dependencyList returns it in is
    % not stable across platforms: the same two inputs for `model_a` come back as
    % shared_util.slx then shared_util_data.mat on Windows and the other way round on
    % Linux, which makes the committed facts file — a build INPUT that has to be
    % identical on every machine — fail its own drift check after a change of host.
    % Sorting is safe HERE: `includeDirs` order is include precedence and `defines`
    % order decides which duplicate wins, so neither may be touched. (The `Automatic`
    % headers are the one sorted part of OUTPUTS; see where that happens.)
    if ~isempty(inputs)
        [~, order] = sort(lower({inputs.path}));
        inputs = inputs(order);
    end
end

function files = capturedFiles(anchors, setupDir)
% The code files MATLAB HAS ACTUALLY LOADED, restricted to ones this build could
% declare. This is the collector that sees a file reached by a name computed at run
% time: a PreLoadFcn that builds the filename of a second parameter script and runs
% it produces a file the static analysis and every checksum table omit, and removing
% it from `srcs` fails the sandboxed build.
%
% IT REPORTS WHAT RAN, not what was reachable, so it does not over-approximate the way
% scanning the path would: a utility sitting on the path and never called is absent,
% and so is an unused variant. That is the property that makes it safe to fold into a
% list a user compares their declaration against.
%
% Its blind spots are the other side of the same coin. It sees code, so a MAT-file or a
% dictionary read by a computed name is still missing (those arrive from the analysis
% and the checksum tables, which do see data), and it cannot report what a MEX file
% opened. This raises the floor; it does not turn INPUTS into a ceiling.
%
% FOUR FILTERS, each doing real work:
%   - the runner's own directory. This file and run_simulink_codegen.m are loaded by
%     definition and belong to the ruleset, not to the model.
%   - the `setup` script's directory. The script is written by the rule, so it is
%     machinery like the runner rather than anything a user could declare, and
%     inmem does report a script.
%   - anything under no anchor. Unlike the dependency closure, where an unanchored path
%     is a hard error, this set is MINED rather than authoritative: MATLAB has loaded
%     plenty that has nothing to do with this model, and a library outside the
%     workspace is not something Bazel could stage from here anyway. Skipped, never
%     raised — an error here would fail builds over MATLAB's own housekeeping.
%   - entries that are not file paths. inmem names built-ins with no file behind them.
%
% Losing the capture costs labels rather than a build, so a release that reshapes inmem
% degrades to the static floor instead of failing.
    files = {};
    try
        loaded = inmem('-completenames');
    catch
        return;
    end
    if isstring(loaded)
        loaded = cellstr(loaded);
    elseif ~iscell(loaded)
        return;
    end

    runnerDir = absDir(fileparts(mfilename('fullpath')));
    for i = 1:numel(loaded)
        f = char(loaded{i});
        if isempty(f)
            continue;
        end
        q = slashes(f);
        if ~contains(q, '/')
            continue;
        end
        if isUnder(q, runnerDir)
            continue;
        end
        if ~isempty(setupDir) && isUnder(q, slashes(setupDir))
            continue;
        end
        [~, ~, ~, found] = anchorMatch(q, anchors);
        if ~found
            continue;
        end
        files{end + 1} = f;   %#ok<AGROW>
    end
end

function root = cacheFolder()
% The cache folder in effect, normalized, or '' if there is none to speak of.
% Unconfigured it is the working directory, which would exclude everything, so that
% case is treated as "no cache folder to exclude".
    root = '';
    try
        c = Simulink.fileGenControl('get', 'CacheFolder');
    catch
        return;
    end
    if isempty(c) || ~(ischar(c) || isstring(c))
        return;
    end
    c = regexprep(slashes(char(c)), '/+$', '');
    if isempty(c) || strcmpi(c, absDir(pwd))
        return;
    end
    root = c;
end

function list = dependencyList(modelName)
% dependencies.fileDependencyAnalysis for MODELNAME as a cellstr of char paths.
% Normalized here because the return type has varied across releases, and a string
% array reaching fileparts would fail somewhere less obvious.
    try
        raw = dependencies.fileDependencyAnalysis(modelName);
    catch err
        error('rules_matlab:buildFacts:dependencyAnalysisFailed', ...
            ['Could not determine what "%s" reads: dependencies.' ...
             'fileDependencyAnalysis failed with\n  %s\nThe recorded build facts ' ...
             'would be missing their input list, so the build stops here rather ' ...
             'than emitting a document that claims this model reads nothing.'], ...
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
            list{end+1} = char(raw{i});   %#ok<AGROW>
        end
    end
end

function origins = harvestChecksumNames(codegenRoot)
% A map from filename to the name of the rebuild checksum table that mentions it.
%
% The store is distributed one level per model: the top model's tables live in its
% own build folder, a referenced model's in its slprj subtree, so the whole codegen
% root is walked rather than one known file.
%
% Matching is by BASENAME. The tables store paths as they were seen when the entry
% was written, which is not necessarily how the dependency analysis reports the same
% file now, and a basename is the part the two reliably agree on. Registering a name
% a table does not really own would at worst mislabel one `origin`, so first writer
% wins and nothing is overwritten.
    origins = containers.Map('KeyType', 'char', 'ValueType', 'char');
    listing = dir(fullfile(codegenRoot, '**', 'tmwinternal', 'binfo*.mat'));
    for i = 1:numel(listing)
        S = load(fullfile(listing(i).folder, listing(i).name));
        if ~isfield(S, 'infoStruct') || ~isstruct(S.infoStruct) ...
                || ~isfield(S.infoStruct, 'rebuildChecksums')
            continue;
        end
        tables = S.infoStruct.rebuildChecksums;
        if ~isstruct(tables)
            continue;
        end
        names = fieldnames(tables);
        for j = 1:numel(names)
            origins = harvestOneTable(origins, names{j}, tables.(names{j}));
        end
    end
end

function origins = harvestOneTable(origins, tableName, table)
% One table's filenames into ORIGINS. Tables are a MIX of struct arrays and
% containers.Map objects — numeric indexing a Map raises "Specified key type does
% not match", so the two are handled apart rather than uniformly.
    entries = {};
    if isa(table, 'containers.Map')
        keys = table.keys();
        for i = 1:numel(keys)
            % A Map's key is itself often the path the entry is about.
            origins = registerName(origins, keys{i}, tableName);
            entries{end+1} = table(keys{i});   %#ok<AGROW>
        end
    elseif isstruct(table)
        for i = 1:numel(table)
            entries{end+1} = table(i);         %#ok<AGROW>
        end
    end

    for i = 1:numel(entries)
        e = entries{i};
        if ~isstruct(e) || ~isscalar(e)
            continue;
        end
        % Which field holds the path is not consistent across tables (Key, CGT,
        % Dependency, ...), so every char field is offered and registerName decides.
        fields = fieldnames(e);
        for j = 1:numel(fields)
            v = e.(fields{j});
            if ischar(v)
                origins = registerName(origins, v, tableName);
            end
        end
    end
end

function origins = registerName(origins, value, tableName)
% Register VALUE's basename under TABLENAME, if VALUE looks like a filename at all.
% A value with no extension is a checksum, a type or a comment, not a path.
    [~, base, ext] = fileparts(value);
    if isempty(base) || isempty(ext)
        return;
    end
    key = lower([base ext]);
    if ~origins.isKey(key)
        origins(key) = tableName;
    end
end

function tf = isUnder(q, root)
% Path containment on the normalized (forward-slash) forms. Case-insensitive on
% Windows, where buildInfo and matlabroot can disagree on drive-letter case.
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

function meta = fileMetadata(bi)
% Map lowercased basename -> role + buildInfo group, from buildInfo's own
% collections. `group` is MATLAB's own label (e.g. 'BuildDir', 'ARXML', or empty)
% and is passed through verbatim: it is the routing signal MATLAB supplies, and
% re-deriving intent from a file extension is exactly what this replaces.
%
% The child build infos are read too, after the model's own: shared utilities have a
% build info of their own, and their sources are in the closure.
    roles = struct('Src', 'source', 'Inc', 'include', 'Other', 'other', ...
                   'SysLib', 'syslib');
    meta = struct('names', {{}}, 'roles', {{}}, 'groups', {{}});
    infos = withChildBuildInfos(bi);
    for b = 1:numel(infos)
        for prop = {'Src', 'Inc', 'Other', 'SysLib'}
            F = infos{b}.(prop{1}).Files;
            for i = 1:numel(F)
                full = fullfile(char(F(i).Path), char(F(i).FileName));
                [~, base, ext] = fileparts(slashes(full));
                meta.names{end+1} = lower([base ext]);
                meta.roles{end+1} = roles.(prop{1});
                meta.groups{end+1} = char(F(i).Group);
            end
        end
    end
end

function infos = withChildBuildInfos(bi)
% BI followed by every build info reachable through ModelRefs / LinkObj, each once.
    infos = {bi};
    next = 1;
    while next <= numel(infos)
        cur = infos{next};
        next = next + 1;
        for prop = {'ModelRefs', 'LinkObj'}
            L = cur.(prop{1});
            for i = 1:numel(L)
                try
                    h = L(i).BuildInfoHandle;
                catch
                    continue;
                end
                if isempty(h) || any(cellfun(@(x) x == h, infos))
                    continue;
                end
                infos{end+1} = h; %#ok<AGROW>
            end
        end
    end
end

function m = lookupMetadata(meta, src)
% Match on basename rather than full path: the closure's paths have been through
% token expansion and absolutisation while buildInfo's stored Path fields have not,
% so the full strings do not compare equal. A model also lists the headers it includes
% from its children, often under another group; the FIRST match wins, and the model's
% own build info is read before its children's. A file no build info lists, such as a
% child's buildInfo.mat, is reported with an empty role rather than guessed at.
    m = struct('role', '', 'group', '');
    [~, base, ext] = fileparts(src);
    name = lower([base ext]);
    i = find(strcmp(meta.names, name), 1); %#ok<STCI>
    if ~isempty(i)
        m.role = meta.roles{i};
        m.group = meta.groups{i};
    end
end

function tf = definesMain(src)
% True when SRC contains a DEFINITION of main(), decided by READING the file.
%
% This is the fact a consumer actually needs — a translation unit defining main()
% cannot go into a static library that something else then links — and it is settled
% here, at generation time, because here is the only place it can be. buildInfo does
% not supply it: the generated ert_main.c carries the same 'BuildDir' group as the
% model's own source, and rt_main.c's group is 'Legacy', so no field MATLAB reports
% separates an entry point from any other source.
%
% Matching the FILENAME instead is what this replaces. That only ever held for the
% harnesses shipped with the product, and said nothing about one that is renamed,
% hand-written, or emitted by a target this ruleset has not seen.
%
% Three things the match is careful about, each learned from the files it has to
% read correctly:
%
%   * Comments are stripped first, so the word "main" in prose does not count —
%     rt_main.c says "Generate an example main program" twice.
%   * A DECLARATION does not count: the token after the parameter list must open a
%     body, so `extern int main(int, char**);` is skipped and the definition found.
%   * The return type is deliberately NOT examined. The generated ert_main.c returns
%     int_T, a typedef, so any test keyed on `int` would miss the very case that
%     matters most.
%
% Known limit, and it is a safe one: a definition reached only through a false
% preprocessor branch still counts, and a K&R-style definition does not. Both would
% be reported as an entry point that is not one, or missed; neither occurs in
% generated or shipped runtime code. The consequence is a link error naming main,
% not a silently wrong library.
    tf = false;
    try
        s = fileread(src);
    catch
        % An unreadable closure file is not this function's error to raise: the copy
        % step reports it with the path and the reason it failed.
        return;
    end

    % Comments out. String literals are left as they are: a "main(" inside one is not
    % something generated or runtime C contains.
    s = regexprep(s, '(?s)/\*.*?\*/', ' ');
    s = regexprep(s, '//[^\n]*', ' ');

    % Each match ends ON the '(' , because the pattern ends with it.
    opens = regexp(s, '(^|[^\w$])main\s*\(', 'end');
    for k = 1:numel(opens)
        c = matchParen(s, opens(k));
        if c < 0
            continue;
        end
        rest = regexprep(s(c + 1:min(numel(s), c + 64)), '^\s+', '');
        if ~isempty(rest) && rest(1) == '{'
            tf = true;
            return;
        end
    end
end

function c = matchParen(s, openIdx)
% Index of the ')' closing the '(' at OPENIDX, or -1 if it is not closed within a
% bounded window. The window is what keeps this cheap: a main() parameter list is a
% few dozen characters, so refusing to scan an entire file for a closing paren costs
% nothing real and stops a malformed source from making this walk quadratic.
    hi = min(numel(s), openIdx + 512);
    depth = 0;
    for i = openIdx:hi
        if s(i) == '('
            depth = depth + 1;
        elseif s(i) == ')'
            depth = depth - 1;
            if depth == 0
                c = i;
                return;
            end
        end
    end
    c = -1;
end

function v = tokenValue(bi, key)
    v = '';
    T = bi.Tokens;
    idx = find(strcmp({T.Key}, key), 1);
    if ~isempty(idx)
        v = strtrim(char(T(idx).Value));
    end
end

function a = absDir(p)
% Absolute, normalized form of an existing directory, without changing the working
% directory. dir() reports each entry's parent in `.folder` as an absolute path,
% which is exactly the resolution wanted here.
    d = dir(p);
    if isempty(d)
        error('rules_matlab:buildFacts:noDir', ...
            'Cannot resolve directory "%s"', p);
    end
    a = slashes(d(1).folder);
    a = regexprep(a, '/+$', '');
end

function p = slashes(p)
% One separator everywhere. Linux is the reference platform (it is what remote
% execution runs), so "/" is emitted unconditionally rather than per-host.
    p = strrep(p, '\', '/');
end

% Values for $(MW_TARGET_ARCH) and $(SPKG_ROOT): the installation's own resolvers where it
% has them. R2025b has neither, so the arch falls back to computer('arch') and the
% support-package root to the token itself, which the callers then treat as unresolved.
function [mwArch, spkgRoot] = buildTokenValues(bi)
    if ~isempty(which('coder.make.internal.resolveMWTargetArch'))
        mwArch = coder.make.internal.resolveMWTargetArch(bi);
    else
        mwArch = computer('arch');
    end
    if ~isempty(which('coder.make.internal.resolveSpkgRoot'))
        spkgRoot = coder.make.internal.resolveSpkgRoot();
    else
        spkgRoot = '$(SPKG_ROOT)';
    end
end
