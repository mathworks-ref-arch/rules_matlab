function openMatlabProject(projectPath)
%openMatlabProject - Open the MATLAB project a model belongs to
%   openMatlabProject(projectPath) opens the project defined by the file at projectPath,
%   a .prj or a matlab.toml, so the project's path folders and startup code are in place before
%   anything loads a model. projectPath may be relative to the current directory.
%   Shared by every runner that takes a `project` attribute (run_simulink_codegen.m,
%   run_simulink_test.m, run_modeladvisor_check.m, model_deps.m, simulink_test_deps.m).
%
%   THE LAST TWO ARE NOT BUILD ACTIONS. Both are matlab_deps entry points running under
%   `bazel run` in the user's own working copy, so nothing is staged and the project
%   opens in place — which is why the error below about "this action's inputs" would
%   misdiagnose them, and why both check the .prj themselves first. simulink_test_deps.m
%   does not NEED a project at all — loading a test file is deserialization — but the
%   rule lets a target name one, so it honours it.
%
%   THE PROJECT IS NOT CLOSED AGAIN. MATLAB closes it as it exits, and closing it here
%   would run the project's shutdown scripts in the middle of the action. A shutdown
%   script that was not declared as an input prints "Problem encountered closing
%   project" as MATLAB exits; the work has already succeeded by then, and declaring the
%   script removes the message.

%   Copyright 2026 The MathWorks, Inc.

    % Opening a project makes the project root the current directory. Every path a
    % runner is handed is relative to the directory it started in, so the working
    % directory is put back before returning — otherwise a declared output or a
    % staged input no longer resolves:
    %
    %   Cannot resolve directory "bazel-out/.../<target>"
    here = pwd;
    restoreDir = onCleanup(@() cd(here)); %#ok<NASGU>

    root = fileparts(projectPath);
    if isempty(root)
        root = here;
    end
    [~, ~, ext] = fileparts(projectPath);
    isPrj = strcmpi(ext, '.prj');
    if isPrj
        need = ['A project needs its resources/ folder as well as its .prj file; ' ...
                'declare both in the `project` attribute.'];
        missingHint = need;
    else
        % Only where the release is the likely cause. On R2026b or newer a failure to
        % open is in the matlab.toml itself, and the report of the error says what.
        need = '';
        if isMATLABReleaseOlderThan('R2026b')
            need = 'A project defined by a matlab.toml needs R2026b or newer.';
        end
        missingHint = 'Declare the matlab.toml in the `project` attribute.';
    end
    if ~isfile(projectPath)
        error('rules_matlab:project:missing', ...
            'The project file "%s" is not present in this action''s inputs.\n%s', ...
            projectPath, missingHint);
    end

    try
        openProject(root);
    catch ME
        if ~isempty(need)
            need = [newline need];
        end
        error('rules_matlab:project:openFailed', ...
            'Could not open the MATLAB project at "%s":\n  %s%s', ...
            root, getReport(ME, 'extended'), need);
    end
end
