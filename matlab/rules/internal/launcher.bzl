# Copyright 2026 The MathWorks, Inc.

"""Which MATLAB launcher to use, decided by the platform that RUNS the launcher.

There are two launchers — `matlab_launcher.ps1` for a native-Windows host and the POSIX
`matlab_launcher` sh_binary everywhere else — and the toolchain carries either or both. The
choice belongs to the CONSUMER:

A `select()` is evaluated in the configuration of the target that CONTAINS it, and
`cfg = "exec"` on a label attribute transitions the resolved DEPENDENCY, not the select. So
a `select()` on the toolchain's own attribute answers for the TARGET platform — wrong
exactly where the two differ, as in the first-class case of generating code on a Windows
host for an embedded target, where the host would be handed the POSIX launcher and every
MATLAB action would die before MATLAB starts (exit 127).

`//matlab/rules/internal:exec_os` answers correctly: the `select()` lives in that filegroup
and the attribute below reaches it through `cfg = "exec"`, so it resolves in the exec
configuration. A target has one resolved exec platform and all of its `cfg = "exec"`
dependencies use it, so the probe and the launcher can only agree.

Consumers get the launcher and its OS from the same probe, which is what keeps the wrapper
a rule writes (`.cmd` vs `.sh`) matching the launcher it wraps.

The toolchain's `tools` reach the launcher as `MATLAB_TOOLS`: their paths, `:`-separated
(`;` on Windows), each absolute or relative to the launcher's working directory. The
`tools_*` helpers below set it on every path, and only when there are tools.
"""

load("//matlab/rules/internal:runfiles.bzl", "manifest_key", "rlocation_path")

# Every rule that launches MATLAB carries this. Merge it into the rule's attrs
# (`dict(EXEC_OS_ATTR, ...)`) rather than restating the label, so it cannot drift.
EXEC_OS_ATTR = {
    "_exec_os": attr.label(
        default = "//matlab/rules/internal:exec_os",
        allow_single_file = True,
        cfg = "exec",
        doc = "Marker whose extension names the EXEC platform's OS — the platform " +
              "that will run the launcher. Picks the launcher out of the toolchain " +
              "and decides whether a generated wrapper is a `.cmd` or a `.sh`. " +
              "See //matlab/rules/internal:BUILD.bazel.",
    ),
}

def exec_is_windows(ctx):
    """Will this rule's actions run on Windows?

    Args:
      ctx: the rule context. The rule must carry `EXEC_OS_ATTR`.

    Returns:
      True when the resolved exec platform is Windows.
    """
    return ctx.file._exec_os.extension == "windows"

def resolve_launcher(ctx, toolchain):
    """Pick the launcher the exec platform can actually run.

    Fails analysis when the toolchain has no launcher for that platform.

    Args:
      ctx: the rule context. The rule must carry `EXEC_OS_ATTR`.
      toolchain: the resolved `MatlabToolchainInfo`.

    Returns:
      A struct with `file` (the launcher File), `files_to_run` (its
      FilesToRunProvider, which brings the launcher's runfiles into an action),
      `tools` (the toolchain's `tools`, as FilesToRunProviders for an action),
      `tool_files` (their Files, in order, for `MATLAB_TOOLS`), `runfiles` (the
      launcher's own runfiles plus the toolchain's `tools`, for a `bazel run`/`test`
      wrapper) and `is_windows`.
    """
    is_windows = exec_is_windows(ctx)
    attr_name = "launcher_windows" if is_windows else "launcher_posix"
    launcher = getattr(toolchain, attr_name)
    if not launcher:
        fail(("%s runs MATLAB on a %s exec platform, but the resolved MATLAB toolchain " +
              "(%s) has no %s. Set it on that matlab_toolchain, or give its toolchain() " +
              "an exec_compatible_with that excludes this platform.") % (
            ctx.label,
            "Windows" if is_windows else "non-Windows",
            toolchain.release,
            attr_name,
        ))
    return struct(
        file = launcher.file,
        files_to_run = launcher.files_to_run,
        tools = toolchain.tools.files_to_run,
        tool_files = toolchain.tools.files,
        runfiles = launcher.default_runfiles.merge(toolchain.tools.runfiles),
        is_windows = is_windows,
    )

def tools_action_env(launcher):
    """A build action's `MATLAB_TOOLS`: the tools' exec paths, relative to the execroot.

    Args:
      launcher: the `resolve_launcher` result.

    Returns:
      `{"MATLAB_TOOLS": ...}`, or `{}` without tools so the action key does not move.
    """
    if not launcher.tool_files:
        return {}
    separator = ";" if launcher.is_windows else ":"
    return {"MATLAB_TOOLS": separator.join([f.path for f in launcher.tool_files])}

def tools_posix_lines(ctx, launcher, rule_name):
    """Bash that exports `MATLAB_TOOLS` as the tools' absolute runfiles paths.

    Needs the runfiles.bash `rlocation` function already sourced.

    Args:
      ctx: the rule context.
      launcher: the `resolve_launcher` result.
      rule_name: named in the error when a tool is missing from the runfiles.

    Returns:
      The lines, or "" without tools.
    """
    if not launcher.tool_files:
        return ""
    return "\n".join([
        "MATLAB_TOOLS=\"\"",
        "for rel in %s; do" % " ".join(['"%s"' % rlocation_path(ctx, f) for f in launcher.tool_files]),
        "  tool=\"$(rlocation \"${rel}\")\" || true",
        "  if [[ -z \"${tool:-}\" ]]; then",
        "    echo \"%s: tool not found in runfiles: ${rel}\" >&2" % rule_name,
        "    exit 1",
        "  fi",
        "  MATLAB_TOOLS=\"${MATLAB_TOOLS:+${MATLAB_TOOLS}:}${tool}\"",
        "done",
        "export MATLAB_TOOLS",
    ])

def tools_cmd_lines(ctx, launcher, rule_name, manifest):
    """`.cmd` lines that set `MATLAB_TOOLS` from the runfiles manifest.

    One manifest pass per tool, each outside any block: a value appended inside a
    `for` body would need delayed expansion, which the wrappers leave off.

    Args:
      ctx: the rule context.
      launcher: the `resolve_launcher` result.
      rule_name: named in the error when a tool is missing from the manifest.
      manifest: a `.cmd` expression for the manifest path, e.g. `%MF%`.

    Returns:
      A list of lines, empty without tools.
    """
    lines = []
    for i, f in enumerate(launcher.tool_files):
        rel = rlocation_path(ctx, f)
        lines += [
            "set \"TOOL=\"",
            "for /f \"usebackq tokens=1,* delims= \" %%A in (\"{}\") do if \"%%A\"==\"{}\" set \"TOOL=%%B\"".format(manifest, manifest_key(rel)),
            "if not defined TOOL (",
            "  echo {}: tool not found in runfiles: {} 1>&2".format(rule_name, rel),
            "  exit /b 1",
            ")",
            "set \"MATLAB_TOOLS=%TOOL%\"" if i == 0 else "set \"MATLAB_TOOLS=%MATLAB_TOOLS%;%TOOL%\"",
        ]
    return lines
