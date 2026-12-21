# Copyright 2026 The MathWorks, Inc.

"""Shared Windows `.cmd`-wrapper helpers for the MATLAB rules.

On a native-Windows host the toolchain's launcher is `matlab_launcher.ps1`, and Windows
`CreateProcessW` cannot exec a `.ps1` directly — it fails with error 193,
`%1 is not a valid Win32 application`. Each rule therefore emits a tiny `.cmd` that
`cmd.exe` *can* exec, which invokes the PowerShell launcher via `powershell -File`. The
escaping and
`.cmd`-invocation snippet live here so the quoting rules have one home, shared by
`internal/action.bzl` (`simulink_codegen` / `simulink_build` / `matlab_build`) and
`test.bzl` (`simulink_test` / `simulink_modeladvisor_test`). `matlab_run` / `matlab_test`
build a fuller manifest-lookup wrapper of their own in `run.bzl`.
"""

def cmd_escape(s):
    """Quote a MATLAB statement so it reaches PowerShell as one argument.

    `%` is the only cmd metacharacter that survives inside double quotes in a `.cmd`
    file, and doubling it yields a literal `%`. MATLAB strings use single quotes, so an
    embedded double quote is not supported.
    """
    return "\"" + s.replace("%", "%%") + "\""

# PowerShell by absolute path via %SystemRoot%. A bare `powershell` works under
# `bazel run` (client PATH) but NOT inside a Bazel action, whose PATH is stripped by
# --incompatible_strict_action_env (Exit 9009, "powershell is not recognized"). SystemRoot
# IS kept in the Windows action env, so the absolute form resolves in both.
#
# Exported because a rule that emits its own PowerShell script still has to name the
# interpreter the same way.
POWERSHELL = "%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"

def powershell_invoke_line(launcher_ref, escaped_statement):
    """The `powershell -File` line that runs the launcher on one baked statement.

    `launcher_ref` is a cmd expression resolving to the launcher's real path — e.g.
    `%LAUNCHER%` after a manifest lookup, or a literal path for an action whose cwd is the
    execroot. `escaped_statement` must already be cmd_escape'd.
    """
    return "{powershell} -NoProfile -ExecutionPolicy Bypass -File \"{launcher}\" {statement}".format(
        powershell = POWERSHELL,
        launcher = launcher_ref,
        statement = escaped_statement,
    )
