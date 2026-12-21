# Copyright 2026 The MathWorks, Inc.

"""matlab_run / matlab_test — run a MATLAB statement from `bazel run` / `bazel test`.

Both rules emit a WRAPPER SCRIPT at build time and run MATLAB when the target is
invoked (in the client's context, honoring `--run_env` / `--test_env`), via the
same hermetic launcher path. This is distinct from the cached `bazel build`
ACTION seam (`matlab_build` / `simulink_codegen` / `simulink_build` →
`internal/action.bzl`):

  * `matlab_run`  — `bazel run` entry point. `bazel run //examples:hello` prints
    the MATLAB version from inside the pinned image.
  * `matlab_test` — `bazel test` verdict, EXIT-CODE-ONLY. MATLAB's `-batch`
    exits nonzero on an uncaught error or a failed `assert`, and Bazel records
    that nonzero exit as a test failure. No JUnit, no separate runner `.m` — the
    statement (e.g. `runtests` / `assert(...)`) is baked in exactly as for
    `matlab_run`, plus a `data` attribute for test fixtures.
"""

load("//matlab/rules/internal:launcher.bzl", "EXEC_OS_ATTR", "resolve_launcher", "tools_cmd_lines", "tools_posix_lines")
load("//matlab/rules/internal:runfiles.bzl", "manifest_key", "rlocation_path")

def _emit_wrapper(ctx, extra_runfiles = []):
    """Emit the `bazel run`/`test` wrapper and assemble its runfiles.

    The toolchain carries one or both launchers, and one exec-platform probe picks the launcher
    AND the wrapper flavour so the two can never disagree: a `.ps1` launcher (native
    Windows) gets a `.cmd` wrapper `bazel run` can exec — a raw `.sh` fails there with
    error 193 — while the POSIX sh_binary gets the `.sh`.

    `extra_runfiles` are additional data dependencies (matlab_test's `data`) merged into
    the wrapper's runfiles.
    """
    toolchain = ctx.toolchains["//matlab:toolchain_type"].matlabinfo
    launcher = resolve_launcher(ctx, toolchain)
    if launcher.is_windows:
        return _windows_wrapper(ctx, toolchain, launcher, extra_runfiles)
    return _posix_wrapper(ctx, toolchain, launcher, extra_runfiles)

def _build_id_setup(toolchain, line):
    # The build id is written into the wrapper so that changing it re-runs a test, as it
    # re-runs the build actions. Nothing reads it. Empty when unset, so a toolchain
    # without one writes the same wrapper as before.
    return line % toolchain.build_id if toolchain.build_id else ""

def _posix_wrapper(ctx, toolchain, launcher, extra_runfiles):
    # An executable wrapper so the target is both testable and `bazel run`-able.
    out = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(
        output = out,
        is_executable = True,
        content = _WRAPPER_TEMPLATE.format(
            rule_name = ctx.attr._rule_name,
            launcher_rlocation = rlocation_path(ctx, launcher.file),
            tools_setup = tools_posix_lines(ctx, launcher, ctx.attr._rule_name),
            launch_cmd = toolchain.launch_cmd,
            build_id_setup = _build_id_setup(toolchain, "\nexport MATLAB_BUILD_ID=\"%s\""),
            local_docker_image = toolchain.local_docker_image,
            local_docker_env_file = toolchain.local_docker_env_file,
            local_docker_license_file = toolchain.local_docker_license_file,
            local_docker_dynamic_user = toolchain.local_docker_dynamic_user,
            statement = _shell_escape(ctx.attr.statement),
        ),
    )

    # The wrapper resolves the launcher through the runfiles manifest rather than
    # relying on cwd, so it survives sandboxing and any invocation directory. The
    # launcher's own runfiles and the toolchain's `tools` come from the toolchain.
    runfiles = ctx.runfiles(files = [launcher.file] + extra_runfiles).merge_all([
        launcher.runfiles,
        ctx.attr._runfiles_lib[DefaultInfo].default_runfiles,
    ])
    return [DefaultInfo(executable = out, runfiles = runfiles)]

def _windows_wrapper(ctx, toolchain, launcher, extra_runfiles):
    # A `.cmd` is the entry point `bazel run` can exec on Windows. It resolves the
    # PowerShell launcher from the runfiles MANIFEST — on Windows the runfiles tree is
    # not materialized — and invokes it via `powershell -File`.
    out = ctx.actions.declare_file(ctx.label.name + ".cmd")
    ctx.actions.write(
        output = out,
        is_executable = True,
        content = _WINDOWS_WRAPPER_TEMPLATE.replace(
            "{rule_name}",
            ctx.attr._rule_name,
        ).replace(
            "{launcher_manifest_key}",
            manifest_key(rlocation_path(ctx, launcher.file)),
        ).replace(
            "{launcher_rlocation}",
            rlocation_path(ctx, launcher.file),
        ).replace(
            "{tools_setup}",
            "\r\n".join(tools_cmd_lines(ctx, launcher, ctx.attr._rule_name, "%MF%")),
        ).replace(
            "{launch_cmd}",
            toolchain.launch_cmd,
        ).replace(
            "{build_id_setup}",
            _build_id_setup(toolchain, "\r\nset \"MATLAB_BUILD_ID=%s\""),
        ).replace(
            "{local_docker_image}",
            toolchain.local_docker_image,
        ).replace(
            "{local_docker_env_file}",
            toolchain.local_docker_env_file,
        ).replace(
            "{local_docker_license_file}",
            toolchain.local_docker_license_file,
        ).replace(
            "{local_docker_dynamic_user}",
            toolchain.local_docker_dynamic_user,
        ).replace(
            "{statement}",
            _cmd_escape(ctx.attr.statement),
        ),
    )

    runfiles = ctx.runfiles(files = [launcher.file] + extra_runfiles).merge_all([
        launcher.runfiles,
    ])
    return [DefaultInfo(executable = out, runfiles = runfiles)]

# The `# --- begin runfiles.bash …` block is the canonical preamble from
# @bazel_tools//tools/bash/runfiles, so `rlocation` works whether the wrapper is
# launched via `bazel run`/`test` (RUNFILES_* set) or directly.
_WRAPPER_TEMPLATE = """\
#!/usr/bin/env bash
set -euo pipefail
# --- begin runfiles.bash initialization v3 ---
# Copy-pasted from the Bazel Bash runfiles library v3.
set +e
f=bazel_tools/tools/bash/runfiles/runfiles.bash
source "${{RUNFILES_DIR:-/dev/null}}/$f" 2>/dev/null || \\
  source "$(grep -sm1 "^$f " "${{RUNFILES_MANIFEST_FILE:-/dev/null}}" | cut -f2- -d' ')" 2>/dev/null || \\
  source "$0.runfiles/$f" 2>/dev/null || \\
  source "$(grep -sm1 "^$f " "$0.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null || \\
  source "$(grep -sm1 "^$f " "$0.exe.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null || \\
  {{ echo>&2 "ERROR: cannot find $f"; exit 1; }}; f=; set -e
# --- end runfiles.bash initialization v3 ---

launcher="$(rlocation "{launcher_rlocation}")" || true
if [[ -z "${{launcher:-}}" || ! -x "${{launcher}}" ]]; then
  echo "{rule_name}: launcher not found in runfiles: {launcher_rlocation}" >&2
  exit 1
fi
{tools_setup}

# Toolchain-provided defaults, each overridable by the caller's environment
# (--action_env/--test_env/--run_env or an exported var), so licensing and provisioning
# mode can be steered per-invocation without rebuilding. MATLAB_LOCAL_DOCKER_IMAGE and
# MATLAB_LOCAL_DOCKER_ENV_FILE are empty on the container-exec-platform path and set for
# local-docker dev mode. MLM_LICENSE_TOKEN is never baked in (secret) and flows purely
# through the action/test/run env.
export MATLAB_LAUNCH_CMD="${{MATLAB_LAUNCH_CMD:-{launch_cmd}}}"{build_id_setup}
export MATLAB_LOCAL_DOCKER_IMAGE="${{MATLAB_LOCAL_DOCKER_IMAGE:-{local_docker_image}}}"
export MATLAB_LOCAL_DOCKER_ENV_FILE="${{MATLAB_LOCAL_DOCKER_ENV_FILE:-{local_docker_env_file}}}"
export MATLAB_LOCAL_DOCKER_LICENSE_FILE="${{MATLAB_LOCAL_DOCKER_LICENSE_FILE:-{local_docker_license_file}}}"
export MATLAB_LOCAL_DOCKER_DYNAMIC_USER="${{MATLAB_LOCAL_DOCKER_DYNAMIC_USER:-{local_docker_dynamic_user}}}"
exec "${{launcher}}" {statement}
"""

def _shell_escape(s):
    return "'" + s.replace("'", "'\\''") + "'"

# Windows `.cmd` wrapper. There is no runfiles.bash here and the runfiles TREE is not
# materialized (only a MANIFEST maps rlocation -> real path), so the wrapper parses the
# manifest itself to find the PowerShell launcher, then runs it via `powershell -File`.
# DELAYED EXPANSION IS DELIBERATELY NOT ENABLED, so a `!` in a MATLAB statement stays
# literal; the variable set inside the for-loop is read on the following lines, which is
# safe without it. The statement is baked in, as in the POSIX wrapper. Emitted with CRLF
# line endings for cmd.exe.
_WINDOWS_WRAPPER_TEMPLATE = "\r\n".join([
    "@echo off",
    "setlocal",
    "rem Locate the runfiles manifest. `bazel run`/`test` sets the RUNFILES_* env vars",
    "rem (and a test wrapper is exec'd from INSIDE the runfiles tree, so there is no",
    "rem sibling `.runfiles` dir); a direct invocation has neither, so fall back to the",
    "rem sibling of this .cmd.",
    "rem NOTE: no `(` `)` in echoed text inside these if-blocks — a literal `)` closes",
    "rem the block early, so `exit /b` would run unconditionally.",
    "set \"MF=\"",
    "if defined RUNFILES_MANIFEST_FILE if exist \"%RUNFILES_MANIFEST_FILE%\" set \"MF=%RUNFILES_MANIFEST_FILE%\"",
    "if not defined MF if defined RUNFILES_DIR if exist \"%RUNFILES_DIR%\\MANIFEST\" set \"MF=%RUNFILES_DIR%\\MANIFEST\"",
    "if not defined MF if exist \"%~f0.runfiles\\MANIFEST\" set \"MF=%~f0.runfiles\\MANIFEST\"",
    "if not defined MF if exist \"%~f0.runfiles_manifest\" set \"MF=%~f0.runfiles_manifest\"",
    "if not defined MF (",
    "  echo {rule_name}: runfiles manifest not found via RUNFILES_MANIFEST_FILE, RUNFILES_DIR, or next to %~f0 1>&2",
    "  exit /b 1",
    ")",
    "set \"LAUNCHER=\"",
    "for /f \"usebackq tokens=1,* delims= \" %%A in (\"%MF%\") do (",
    "  if \"%%A\"==\"{launcher_manifest_key}\" set \"LAUNCHER=%%B\"",
    ")",
    "if not defined LAUNCHER (",
    "  echo {rule_name}: launcher not found in runfiles: {launcher_rlocation} 1>&2",
    "  exit /b 1",
    ")",
    "{tools_setup}",
    "rem Toolchain-provided defaults, each overridable by the caller's env",
    "rem (--run_env/--test_env or an exported var). Empty on the container path, set for",
    "rem local-docker dev mode. MLM_LICENSE_TOKEN is never baked in (secret) and flows",
    "rem purely through the run/test env.",
    "if not defined MATLAB_LAUNCH_CMD set \"MATLAB_LAUNCH_CMD={launch_cmd}\"{build_id_setup}",
    "if not defined MATLAB_LOCAL_DOCKER_IMAGE set \"MATLAB_LOCAL_DOCKER_IMAGE={local_docker_image}\"",
    "if not defined MATLAB_LOCAL_DOCKER_ENV_FILE set \"MATLAB_LOCAL_DOCKER_ENV_FILE={local_docker_env_file}\"",
    "if not defined MATLAB_LOCAL_DOCKER_LICENSE_FILE set \"MATLAB_LOCAL_DOCKER_LICENSE_FILE={local_docker_license_file}\"",
    "if not defined MATLAB_LOCAL_DOCKER_DYNAMIC_USER set \"MATLAB_LOCAL_DOCKER_DYNAMIC_USER={local_docker_dynamic_user}\"",
    "powershell -NoProfile -ExecutionPolicy Bypass -File \"%LAUNCHER%\" {statement}",
    "exit /b %ERRORLEVEL%",
    "",
])

def _cmd_escape(s):
    # Wrap the statement so it reaches PowerShell as a single argument. `%` is the only
    # cmd metacharacter that survives inside double quotes in a .cmd file, and doubling
    # it yields a literal `%`. An embedded double quote is not supported.
    return "\"" + s.replace("%", "%%") + "\""

def _matlab_run_impl(ctx):
    return _emit_wrapper(ctx)

def _matlab_test_impl(ctx):
    # `data` fixtures are staged alongside MATLAB so the baked statement can read them.
    return _emit_wrapper(ctx, extra_runfiles = ctx.files.data)

# Shared non-public attrs for both wrapper rules. EXEC_OS_ATTR decides which of the
# toolchain's launchers runs, and therefore which wrapper is emitted.
_COMMON_ATTRS = dict(
    EXEC_OS_ATTR,
    statement = attr.string(
        mandatory = True,
        doc = "MATLAB statement to run, e.g. 'disp(version)'.",
    ),
    # The runfiles.bash library the POSIX wrapper sources. The launcher itself comes
    # from the resolved toolchain.
    _runfiles_lib = attr.label(
        default = "@bazel_tools//tools/bash/runfiles",
    ),
)

matlab_run = rule(
    implementation = _matlab_run_impl,
    executable = True,
    attrs = dict(
        _COMMON_ATTRS,
        # Baked into the wrapper's error messages, so a failure names the rule.
        _rule_name = attr.string(default = "matlab_run"),
    ),
    toolchains = ["//matlab:toolchain_type"],
    doc = "Run an arbitrary MATLAB statement from `bazel run`.",
)

matlab_test = rule(
    implementation = _matlab_test_impl,
    test = True,
    attrs = dict(
        _COMMON_ATTRS,
        _rule_name = attr.string(default = "matlab_test"),
        data = attr.label_list(
            allow_files = True,
            doc = "Files (test fixtures, .m helpers, data) staged into the " +
                  "test's runfiles so the statement can read them at run time.",
        ),
    ),
    toolchains = ["//matlab:toolchain_type"],
    doc = "Run an arbitrary MATLAB statement as a Bazel test. The verdict is " +
          "exit-code-only: MATLAB's -batch exits nonzero on an uncaught error " +
          "or failed assert, which Bazel records as a test failure.",
)
