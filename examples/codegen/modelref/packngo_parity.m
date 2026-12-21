function packngo_parity()
%packngo_parity - Compare packngo_file_list with packNGo on model_top
%   Generates code for model_top into a temporary folder, packs the build
%   with packNGo (packType 'hierarchical'), and compares the manifest
%   packNGo writes with the list packngo_file_list returns for the same
%   build. Errors, naming the files, when the two disagree.

%   Copyright 2026 The MathWorks, Inc.

    root = getenv('TEST_SRCDIR');
    if isempty(root)
        root = pwd;
    end
    lister = dir(fullfile(root, '**', 'packngo_file_list.m'));
    assert(~isempty(lister), 'packngo_file_list.m was not staged in runfiles');
    addpath(lister(1).folder);

    % The models load from the runfiles; everything generated goes to work.
    work = tempname;
    mkdir(work);
    Simulink.fileGenControl('set', 'CacheFolder', work, 'CodeGenFolder', work);
    load_system('model_top');
    slbuild('model_top');
    buildDir = RTW.getBuildDir('model_top').BuildDirectory;

    mine = packngo_file_list(buildDir);
    packNGo(buildDir, 'packType', 'hierarchical', ...
        'fileName', fullfile(work, 'parity.zip'));

    % Line 1 is a header; the manifest lists itself last.
    lines = splitlines(strtrim(fileread(fullfile(buildDir, 'model_top_manifest.txt'))));
    theirs = lines(2:end);
    theirs(endsWith(theirs, 'model_top_manifest.txt')) = [];

    onlyTheirs = setdiff(theirs, mine);
    onlyMine = setdiff(mine, theirs);
    if ~isempty(onlyTheirs) || ~isempty(onlyMine)
        error('packngo_parity:differ', ...
            ['packngo_file_list and packNGo disagree on model_top.\n' ...
             'Packed by packNGo only:\n%s' ...
             'Listed by packngo_file_list only:\n%s'], ...
            sprintf('  %s\n', onlyTheirs{:}), sprintf('  %s\n', onlyMine{:}));
    end

    % Every model of the hierarchy must be in the list, or the check proves little.
    for m = {'model_top', 'model_a', 'model_b', 'shared_util'}
        assert(any(endsWith(mine, [filesep m{1} '.c'])), ...
            'packngo_parity:noModel', 'No %s.c in the list', m{1});
    end
    fprintf('packngo_file_list matches packNGo on model_top: %d files\n', numel(mine));
end
