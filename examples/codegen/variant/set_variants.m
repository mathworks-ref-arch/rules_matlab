function set_variants(modelName, profile)
%set_variants - Bind variant_ctrl's variant control for one build
%
%   Called from a target's `setup`. A function has its own workspace, so the value
%   is assigned into the BASE workspace explicitly: a bare `ctrlMode = ...` here
%   would bind a name Simulink never reads, and the build would then generate
%   whichever choice the model defaults to.
%
%   It errors on an unknown profile rather than falling through, so a typo in a
%   BUILD file fails the action instead of selecting something.

%   Copyright 2026 The MathWorks, Inc.

    switch profile
        case 'slow'
            ctrlMode = 1;
        case 'fast'
            ctrlMode = 2;
        otherwise
            error('set_variants:unknownProfile', ...
                'No variant profile named "%s" for model "%s".', profile, modelName);
    end

    assignin('base', 'ctrlMode', ctrlMode);
end
