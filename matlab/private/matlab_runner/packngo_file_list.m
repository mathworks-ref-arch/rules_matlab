function [files, buildInfo] = packngo_file_list(buildInfoOrPath)
%packngo_file_list - Generated files that packNGo would package
%   FILES = packngo_file_list(buildInfoPath) loads the RTW.BuildInfo
%   object that code generation wrote and returns the absolute paths of
%   the files that PackageGeneratedCodeAndArtifacts packages with default
%   options. buildInfoPath is a buildInfo.mat file or the build folder
%   that contains one. No zip file is written.
%
%   FILES = packngo_file_list(buildInfo) uses an RTW.BuildInfo object
%   that is already loaded.
%
%   [FILES,buildInfo] = packngo_file_list(...) also returns the prepared
%   RTW.BuildInfo object. Read per-file metadata from this object, not
%   from a separate load of the same file, which lacks the header files
%   and build folder paths that the list relies on.
%
%   FILES is the dependency closure of the generated code. It includes
%   files outside the build folder, such as shared runtime sources under
%   matlabroot, and leaves out AUTOSAR RTE stub files and compiled
%   binaries.
%
%   The selection copies packNGo's own, as packed with packType
%   'hierarchical'. //codegen/modelref:packngo_parity_test in the
%   examples compares the two.
%
%   See also packNGo, RTW.BuildInfo

%   Copyright 2026 The MathWorks, Inc.

    if ischar(buildInfoOrPath) || isstring(buildInfoOrPath)
        p = char(buildInfoOrPath);
        if exist(p, 'dir') == 7
            p = fullfile(p, 'buildInfo.mat');
        end
        if exist(p, 'file') ~= 2
            error('rules_matlab:packngo:noBuildInfo', ...
                'buildInfo.mat not found at "%s"', p);
        end
        % Restore the build folder paths after loading. Without them the
        % AUTOSAR stub exclusion below matches nothing. loadBuildInfo does
        % that without the warning load() raises in R2026b; R2026a has no
        % such command.
        if exist('loadBuildInfo', 'file') == 2
            buildInfo = loadBuildInfo(p);
        else
            s = load(p);
            buildInfo = s.buildInfo;
            postLoadUpdate(buildInfo, fileparts(p));
        end
    else
        buildInfo = buildInfoOrPath;
    end

    buildDir = fullfile(buildInfo.Settings.LocalAnchorDir, buildInfo.ComponentBuildFolder);

    % Resolve file paths and find the header files; getFullFileList needs both.
    buildInfo.updateFilePathsAndExtensions();
    buildInfo.findIncludeFiles('minimalHeaders', true, 'ignoreParseError', false);

    % Every file of the build, referenced models included.
    if ispc
        staticLibExt = '.lib';
    else
        staticLibExt = '.a';
    end
    try
        [files, ~] = getFullFileList(buildInfo, '', ...
            'GetBuildInfos', true, ...
            'GetCMakeLists', false, ...
            'StaticLibExt', staticLibExt);
    catch err
        % R2023b's getFullFileList has no StaticLibExt option.
        if ~strcmp(err.identifier, 'MATLAB:InputParser:UnmatchedParameter')
            rethrow(err);
        end
        [files, ~] = getFullFileList(buildInfo, '', ...
            'GetBuildInfos', true, ...
            'GetCMakeLists', false);
    end

    % Drop AUTOSAR RTE stubs; the integrator supplies the real RTE.
    filesInSfcnGroup = buildInfo.getFiles('all', true, true, {''});
    stubFolder = [buildDir buildInfo.Settings.FileSep 'stub'];
    stubFiles = filesInSfcnGroup(strncmp(stubFolder, filesInSfcnGroup, numel(stubFolder)));
    files = setdiff(files, stubFiles, 'stable');
    rteFolder = fullfile(matlabroot, 'toolbox', 'coder', 'autosar', 'rte');
    rteFiles = filesInSfcnGroup(strncmp(rteFolder, filesInSfcnGroup, numel(rteFolder)));
    files = setdiff(files, rteFiles, 'stable');

    % Expand build tokens, then drop any entry that still carries one.
    [mwArch, spkgRoot] = buildTokenValues(buildInfo);
    files = strrep(files, '$(MW_TARGET_ARCH)', mwArch);
    files = strrep(files, '$(SPKG_ROOT)', spkgRoot);
    hasTok = ~cellfun(@isempty, regexp(files, '\$[\({<].*?[\)}>]', 'once'));
    files(hasTok) = [];
    % *.so.version / *.version.dylib siblings (no-op on Windows/most targets).
    % R2023b has no such helper; its packNGo list has no version siblings to add.
    if ~isempty(which('coder.make.internal.findSharedLibVersionFiles'))
        [verFull, ~] = coder.make.internal.findSharedLibVersionFiles(files);
        files = [files, verFull];
    end

    files = files(:);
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
