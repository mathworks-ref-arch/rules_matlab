# Copyright 2026 The MathWorks, Inc.

"""Configuration transition for the rules that run MATLAB in a build action.

A MATLAB action cannot observe Bazel's C++ configuration: nothing in these rules reads
`compilation_mode`, nothing passes it to MATLAB, and what code generation emits is decided
by the model's Configuration Parameters. But Bazel puts the compilation mode in the *name*
of the output directory — `bazel-out/<cpu>-fastbuild/` becomes `<cpu>-opt/` — every declared
output moves with it, and an action has to be told where to write, so those paths are on
its command line and, on Windows, inside the generated `.cmd` wrapper that is itself an
action input. So `-c opt` changes the action key of an action whose result cannot change,
and a licensed, minutes-long regeneration runs to produce a byte-identical answer.

`pin_compilation_mode` cuts that: a rule carrying it as its `cfg` fixes `compilation_mode`
for its own configuration, so its outputs — and its action key — stop moving with the flag.
Only the MATLAB action is pinned; the `cc_library` and `cc_binary` targets that compile the
captured code keep honouring `-c`.

SCOPE: `compilation_mode` and nothing else. Flags that only change how the C++ compiler is
invoked, `--copt` among them, never reached this action. `--platforms` needs no pin either
— the output directory name comes from `--cpu`, and the toolchain is gated on the EXEC
platform alone (`exec_compatible_with` names the `matlab_version` constraint, and there is
no `target_compatible_with`).
"""

# Bazel's own default, so a build that passes no `-c` transitions to the value it already
# had and no documented output path changes. The value is otherwise arbitrary — the action
# cannot tell.
_PINNED_COMPILATION_MODE = "fastbuild"

def _pin_compilation_mode_impl(_settings, _attr):
    return {"//command_line_option:compilation_mode": _PINNED_COMPILATION_MODE}

pin_compilation_mode = transition(
    implementation = _pin_compilation_mode_impl,
    inputs = [],
    outputs = ["//command_line_option:compilation_mode"],
)
