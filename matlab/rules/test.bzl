# Copyright 2026 The MathWorks, Inc.

"""simulink_test / simulink_modeladvisor_test — run MATLAB quality gates as Bazel tests.

Both rules run a MATLAB entry point in a hermetic action via the same launcher
path as `matlab_run` / `simulink_codegen` (one MATLAB statement as argv[1]) and
report pass/fail to Bazel. They are Bazel **test rules** (`test = True`), so
`bazel test` runs them, caches a green result, and surfaces JUnit the runner
writes to `XML_OUTPUT_FILE`:

  * `simulink_test` runs a Test-Manager `.mldatx` — every case in the file.
    Seam: `run_simulink_test.m`.

    `deps` names `simulink_build` targets, whose `.slxc` files the runner copies into
    the cache folder before the suite runs, so a model this harness simulates in
    **Accelerator** mode restores its model-reference simulation target instead of
    rebuilding the MEX. That artifact is release-, platform- AND compiler-specific, so
    it is an optimisation within one fleet of identically configured machines and not a
    portable one; where it does not match, the target is simply rebuilt.
  * `simulink_modeladvisor_test` runs Model Advisor checks against a model — an
    explicit `check_ids` list, ALL available checks (empty `check_ids`), or a
    `config` file. Seam: `run_modeladvisor_check.m`. The gate is red ONLY on a
    hard check failure; warnings are reported but do not fail, and
    not-applicable checks count as skipped, so an incomplete `data` list quietly
    checks less than it claims to. `observed` is what catches that. `setup` binds
    state, such as a variant control, before the model loads.

Unlike `matlab_run` (which bakes its statement in at analysis time), the input file's
path is resolved from **runfiles at wrapper runtime** (`rlocation`), so the model and
supporting data are reachable whether the runfiles tree is materialized (Linux) or
manifest-only (Windows), and whether the target is `bazel test`-ed or run as a
dependency.

Scope: a single input file plus its `data`, declared explicitly. Test-Manager and
Model-Advisor execution needs a licensed MATLAB with the relevant products installed,
wherever the action runs.

**`project` opens a MATLAB project first.** A `.mldatx` names its model, harnesses and
external data by name rather than by path, and a model in a project reaches its data
dictionaries and configuration sets through the project's path folders. The runner opens
the project before it loads anything, so those lookups resolve as they do in the desktop.
"""

load("//matlab/rules:simbuild.bzl", "SimulinkBuildInfo")
load("//matlab/rules/internal:launcher.bzl", "EXEC_OS_ATTR", "resolve_launcher", "tools_cmd_lines", "tools_posix_lines")
load("//matlab/rules/internal:model_path.bzl", "model_folders")
load("//matlab/rules/internal:project.bzl", "PROJECT_HELPER_ATTR", "project_definition")
load("//matlab/rules/internal:setup.bzl", "setup_attr", "setup_script")
load("//matlab/rules/internal:windows.bzl", "cmd_escape", "powershell_invoke_line")

def _rlocation_path(ctx, file):
    """Runfiles-root-relative path for `rlocation` (repo-mapping aware).

    Same helper as matlab_run: `short_path` is `pkg/file` for a same-repo File and
    `../repo/pkg/file` for a foreign one, while `rlocation` wants
    `<apparent_repo>/<pkg>/<file>`. It cannot hardcode `_main/…`, which breaks when the
    ruleset is consumed as a dependency.
    """
    if file.short_path.startswith("../"):
        return file.short_path[len("../"):]
    return ctx.workspace_name + "/" + file.short_path

def _mldatx_list(strings):
    """Render a Starlark list of strings as a MATLAB cell array literal.

    e.g. ["a", "b"] -> "{'a', 'b'}". Empty -> "{}".
    """
    return "{" + ", ".join(["'%s'" % s for s in strings]) + "}"

def _dirname(path):
    """Runfiles-root-relative parent dir of a `/`-separated path ("." if none)."""
    if "/" in path:
        return path.rsplit("/", 1)[0]
    return "."

def positional_tail(values):
    """Render optional positional MATLAB arguments as call-tail text.

    Trailing unset values are dropped, so a target that sets none of them keeps the
    statement — and the cached result — it had before they existed. A gap before the
    last set value becomes `''`, because a positional argument cannot be skipped.

    Args:
      values: runfiles-relative paths, in the runner's argument order, with `None` or
        `""` for an unset one.

    Returns:
      The text to append, e.g. `, '', 'p.prj'` for `[None, "p.prj", None]`; `""` when
      every value is unset.
    """
    last = -1
    for i, value in enumerate(values):
        if value:
            last = i
    return "".join([", '%s'" % (value or "") for value in values[:last + 1]])

def advisor_call_tail(check_ids, config = None, project = None, observed = None, setup = None, model_dirs = None):
    """The text after the model path in `run_modeladvisor_check(...)`.

    The ONE place that orders the runner's optional arguments, so a new one cannot
    shift an existing one into the wrong slot.

    Args:
      check_ids: the check IDs, rendered as a MATLAB cell array.
      config: runfiles-relative path of the configuration file, or `None`.
      project: runfiles-relative path of the `.prj` or `matlab.toml`, or `None`.
      observed: runfiles-relative path of the committed report, or `None`.
      setup: runfiles-relative path of the generated setup script, or `None`.
      model_dirs: runfiles-relative folders of files found by name outside the model's
        own, joined with `;`, or `None`.

    Returns:
      The call-tail text, starting with `, ` and the check-ID cell array.
    """
    return ", " + _mldatx_list(check_ids) + positional_tail([config, project, observed, setup, model_dirs])

def _emit_test_wrapper(ctx, rule_name, runner_name, call_tail, extra_runfiles = [], tail_after_project = "", project_in_tail = True):
    """Shared wrapper emitter for both test rules.

    `runner_name` is the MATLAB function to call; `call_tail` is the MATLAB text
    inserted after the resolved file path inside the call (e.g. "" for simulink_test,
    ", {'id1'}" for simulink_modeladvisor_test). `extra_runfiles` is any additional input
    files the call tail references at runtime (e.g. a Model Advisor config), staged so
    the wrapper can rlocation them. `tail_after_project` is call-tail text for arguments
    that come AFTER the project one, which is appended here rather than by the callers.
    `project_in_tail = False` is for a caller whose `call_tail` already carries the
    project argument; the project's files are staged either way.

    Returns [DefaultInfo] with the executable + runfiles.
    """
    toolchain = ctx.toolchains["//matlab:toolchain_type"].matlabinfo

    # A project goes in as a runfiles-root-relative path like every other input. The
    # helper .m that opens it is staged beside the runner, so the wrapper's addpath of the
    # runner directory reaches it.
    project_file, project_files = project_definition(ctx)
    if project_in_tail:
        if project_file:
            call_tail += ", '%s'" % _rlocation_path(ctx, project_file)
        elif tail_after_project:
            # Positional arguments cannot be skipped: an unset project still needs its
            # slot filled once something sits behind it.
            call_tail += ", ''"
        call_tail += tail_after_project
    extra_runfiles = extra_runfiles + project_files + [ctx.file._project_helper]

    # One exec-platform probe picks both the launcher and the wrapper flavour, so the two
    # can never disagree. A `.ps1` launcher (native Windows) needs a `.cmd` test wrapper
    # `bazel test` can exec — a raw `.sh` fails there with error 193 — while the POSIX
    # sh_binary gets the `.sh`. Both cd to the SAME anchor (the runfiles root) and build
    # the SAME relative-path statement.
    launcher = resolve_launcher(ctx, toolchain)
    if launcher.is_windows:
        return _windows_test_wrapper(ctx, rule_name, runner_name, call_tail, toolchain, launcher, extra_runfiles)

    # MATLAB_LAUNCH_CMD is the on-PATH name (in-image), overridable by --test_env
    # or an exported var — same contract as matlab_run.
    batch_setup = 'export MATLAB_LAUNCH_CMD="${{MATLAB_LAUNCH_CMD:-{launch_cmd}}}"'.format(
        launch_cmd = toolchain.launch_cmd,
    )

    # The build id is written into the wrapper so that changing it re-runs the test, as
    # it re-runs the build actions. Nothing reads it, and it is left out when empty.
    if toolchain.build_id:
        batch_setup += "\n" + 'export MATLAB_BUILD_ID="{}"'.format(toolchain.build_id)

    out = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(
        output = out,
        is_executable = True,
        content = _TEST_WRAPPER_TEMPLATE.format(
            rule_name = rule_name,
            runner = runner_name,
            call_tail = call_tail,
            launcher_rlocation = _rlocation_path(ctx, launcher.file),
            tools_setup = tools_posix_lines(ctx, launcher, rule_name),
            runner_rlocation = _rlocation_path(ctx, ctx.file._runner),
            runner_dir_rel = _dirname(_rlocation_path(ctx, ctx.file._runner)),
            test_rlocation = _rlocation_path(ctx, ctx.file.test),
            batch_setup = batch_setup,
            local_docker_image = toolchain.local_docker_image,
            local_docker_env_file = toolchain.local_docker_env_file,
            local_docker_license_file = toolchain.local_docker_license_file,
            local_docker_dynamic_user = toolchain.local_docker_dynamic_user,
        ),
    )

    # Everything the wrapper resolves via rlocation must be in runfiles: the
    # launcher (+ its own runfiles and the toolchain's `tools`), the
    # runner .m, the input file, its supporting data, any extra call-tail inputs
    # (e.g. a Model Advisor config), and the runfiles.bash lib.
    runfiles = ctx.runfiles(
        files = [launcher.file, ctx.file._runner, ctx.file.test] + ctx.files.data + extra_runfiles,
    ).merge_all([
        launcher.runfiles,
        ctx.attr._runfiles_lib[DefaultInfo].default_runfiles,
    ])

    return [DefaultInfo(executable = out, runfiles = runfiles)]

def _windows_test_wrapper(ctx, rule_name, runner_name, call_tail, toolchain, launcher, extra_runfiles = []):
    """Native-Windows counterpart of `_emit_test_wrapper`.

    Emits a `.cmd` that `bazel test` can exec on Windows (a raw `.sh` fails there with
    error 193). It cd's to the runfiles ROOT — the same anchor the `.sh` wrapper uses —
    builds the SAME runfiles-root-relative statement, then invokes the PowerShell launcher
    via `powershell -File`. The launcher's docker branch bind-mounts that cwd, plus the
    drives it spans, so the relative paths resolve in-container.

    REQUIRES `--enable_runfiles`: on Windows the runfiles tree is manifest-only by
    default, so there is no root to cd into. The wrapper checks for the staged input and
    prints an actionable error when the flag is missing.

    matlab-batch stays a bare in-image name here, because on Windows the resolved
    toolchain is always the in-image/container one.
    """
    launcher_rel = _rlocation_path(ctx, launcher.file)
    runner_dir_rel = _dirname(_rlocation_path(ctx, ctx.file._runner))
    test_rel = _rlocation_path(ctx, ctx.file.test)
    statement = "addpath('{runner_dir}'); {runner}('{test}'{call_tail})".format(
        runner_dir = runner_dir_rel,
        runner = runner_name,
        test = test_rel,
        call_tail = call_tail,
    )

    out = ctx.actions.declare_file(ctx.label.name + ".cmd")
    ctx.actions.write(
        output = out,
        is_executable = True,
        content = "\r\n".join([
            "@echo off",
            "setlocal",
            "rem cd to the runfiles ROOT (RUNFILES_DIR): the same anchor the .sh",
            "rem wrapper uses, so the relative statement below is identical across",
            "rem OSes and the launcher mounts this cwd into the container.",
            "if not defined RUNFILES_DIR (",
            "  echo %s: RUNFILES_DIR is not set; run under `bazel test`. 1>&2" % rule_name,
            "  exit /b 1",
            ")",
            "cd /d \"%RUNFILES_DIR%\" || exit /b 1",
            "rem On Windows the runfiles tree is manifest-only unless materialized;",
            "rem the relative paths need a real tree. Fail loudly if it is absent.",
            "rem NOTE: no `(` `)` in echoed text inside these blocks — a literal `)`",
            "rem closes the if-block early (cmd: `. was unexpected at this time`).",
            "if not exist \"%s\" (" % test_rel.replace("/", "\\"),
            "  echo %s: staged input not found: %s 1>&2" % (rule_name, test_rel),
            "  echo Add --enable_runfiles -- Windows needs a materialized runfiles tree. 1>&2",
            "  exit /b 1",
            ")",
        ] + tools_cmd_lines(ctx, launcher, rule_name, "%RUNFILES_DIR%\\MANIFEST") + [
            "rem Toolchain-provided defaults, each overridable by --test_env / an",
            "rem exported var. Empty on the container path; set for local-docker dev.",
            "rem MLM_LICENSE_TOKEN is never baked in (secret); it flows through the",
            "rem test env. MATLAB_LAUNCH_CMD is a bare in-image name.",
            "if not defined MATLAB_LAUNCH_CMD set \"MATLAB_LAUNCH_CMD=%s\"" % toolchain.launch_cmd,
            "if not defined MATLAB_LOCAL_DOCKER_IMAGE set \"MATLAB_LOCAL_DOCKER_IMAGE=%s\"" % toolchain.local_docker_image,
            "if not defined MATLAB_LOCAL_DOCKER_ENV_FILE set \"MATLAB_LOCAL_DOCKER_ENV_FILE=%s\"" % toolchain.local_docker_env_file,
            "if not defined MATLAB_LOCAL_DOCKER_LICENSE_FILE set \"MATLAB_LOCAL_DOCKER_LICENSE_FILE=%s\"" % toolchain.local_docker_license_file,
            "if not defined MATLAB_LOCAL_DOCKER_DYNAMIC_USER set \"MATLAB_LOCAL_DOCKER_DYNAMIC_USER=%s\"" % toolchain.local_docker_dynamic_user,
        ] + (
            # Only when set, so a toolchain without one writes the same wrapper as before.
            ["set \"MATLAB_BUILD_ID=%s\"" % toolchain.build_id] if toolchain.build_id else []
        ) + [
            powershell_invoke_line(launcher_rel, cmd_escape(statement)),
            "exit /b %ERRORLEVEL%",
            "",
        ]),
    )

    runfiles = ctx.runfiles(
        files = [launcher.file, ctx.file._runner, ctx.file.test] + ctx.files.data + extra_runfiles,
    ).merge_all([
        launcher.runfiles,
        ctx.attr._runfiles_lib[DefaultInfo].default_runfiles,
    ])

    return [DefaultInfo(executable = out, runfiles = runfiles)]

def _simulink_test_impl(ctx):
    # `deps` are `simulink_build` targets. Each carries the `.slxc` holding its model's
    # model-reference simulation target — the compiled `<model>_msf` MEX a parent model
    # needs before it can simulate a Model block in Accelerator mode. Handing those files
    # to the runner, which copies them into the cache folder the suite uses, lets Simulink
    # RESTORE that MEX instead of compiling it again inside this test action.
    #
    # `postorder` puts a dependency ahead of the target that depends on it, matching the
    # order Simulink itself would produce them in and settling which copy lands last if
    # two targets somehow carry the same model basename into one cache folder.
    slxc = depset(
        transitive = [dep[SimulinkBuildInfo].transitive_slxc for dep in ctx.attr.deps],
        order = "postorder",
    )
    slxc_files = slxc.to_list()

    # NOTHING IS EMITTED WHEN `deps` IS EMPTY, deliberately. The MATLAB statement is baked
    # into the wrapper at analysis time, so appending even an empty `, {}` would change the
    # wrapper of every existing `simulink_test`, move its action key, and throw away every
    # cached result — for a feature those targets do not use. An absent third argument is
    # exactly what `run_simulink_test.m` defaults to `{}`, so the two agree.
    tail_after_project = ""
    extra_runfiles = []
    if slxc_files:
        tail_after_project = ", " + _mldatx_list(
            [_rlocation_path(ctx, f) for f in slxc_files],
        )

        # The `.slxc` files themselves, plus each dependency's `model` and `srcs`. Both
        # halves are needed: a `.slxc` only ever substitutes for a MISSING build output,
        # it does not spare the suite from LOADING the referenced models, so their `.slx`
        # and whatever those read still have to be in the runfiles tree.
        extra_runfiles = slxc_files + depset(
            transitive = [dep[SimulinkBuildInfo].source_closure for dep in ctx.attr.deps],
        ).to_list()

    # Appended last, and only when set, for the same reason the `.slxc` list is: the
    # statement is baked into the wrapper at analysis time. It sits behind the staged-cache
    # slot, so a target with a `setup` and no `deps` needs that slot filled first.
    setup_file = setup_script(ctx, "data", runfiles_relative = True)
    if setup_file:
        if not slxc_files:
            tail_after_project += ", {}"
        tail_after_project += ", '%s'" % _rlocation_path(ctx, setup_file)
        extra_runfiles = extra_runfiles + [setup_file]

    # The folders of files found by name outside the test file's own, last and only when
    # there are any, behind filled slots. The runner adds the generated setup script's
    # folder itself, so it is left out here.
    by_name = [f for f in ctx.files.data + extra_runfiles if f != setup_file]
    model_dirs = model_folders(
        _rlocation_path(ctx, ctx.file.test),
        [_rlocation_path(ctx, f) for f in by_name],
        project_definition(ctx)[0],
    )
    if model_dirs:
        if not slxc_files and not setup_file:
            tail_after_project += ", {}"
        if not setup_file:
            tail_after_project += ", ''"
        tail_after_project += ", '%s'" % ";".join(model_dirs)

    return _emit_test_wrapper(
        ctx,
        "simulink_test",
        "run_simulink_test",
        "",
        extra_runfiles = extra_runfiles,
        tail_after_project = tail_after_project,
    )

def _simulink_modeladvisor_test_impl(ctx):
    # Selection is one of three shapes, assembled into the runner call tail:
    #   * explicit check_ids           -> run_modeladvisor_check(model, {'id',..})
    #   * empty check_ids, no config   -> run_modeladvisor_check(model, {})
    #       the runner enumerates and runs EVERY available check (getCheckAll).
    #   * a config file                -> run_modeladvisor_check(model, {}, '<cfg>')
    # A config file and a non-empty check_ids list are mutually exclusive.
    #
    # The check IDs become a MATLAB cell-array literal baked in at analysis time. The
    # model path, and the config path when set, are runfiles-root-RELATIVE literals
    # resolved against the wrapper's cwd, so they work on either OS with no rewriting.
    if ctx.file.config and ctx.attr.check_ids:
        fail("simulink_modeladvisor_test '%s': `config` and `check_ids` are mutually " %
             ctx.label.name +
             "exclusive — a configuration file already names its checks. " +
             "Set one, not both.")

    # Every optional argument goes through `advisor_call_tail`, which fills the gaps.
    # `observed`, when set, makes the run compare what it observed against this committed
    # file and go red on a difference; see run_modeladvisor_check.m's "THE OBSERVATION
    # REPORT". `setup` runs after the project opens and before the model loads.
    files = {
        "config": ctx.file.config,
        "project": project_definition(ctx)[0],
        "observed": ctx.file.observed,
        "setup": setup_script(ctx, "data", runfiles_relative = True),
    }
    model_dirs = model_folders(
        _rlocation_path(ctx, ctx.file.test),
        [_rlocation_path(ctx, f) for f in ctx.files.data],
        files["project"],
    )
    call_tail = advisor_call_tail(
        ctx.attr.check_ids,
        model_dirs = ";".join(model_dirs),
        **{key: _rlocation_path(ctx, f) if f else None for key, f in files.items()}
    )

    # The project's own files are staged by the wrapper.
    extra_runfiles = [f for key, f in files.items() if f and key != "project"]
    return _emit_test_wrapper(
        ctx,
        "simulink_modeladvisor_test",
        "run_modeladvisor_check",
        call_tail,
        extra_runfiles = extra_runfiles,
        project_in_tail = False,
    )

# Resolves the launcher, the runner .m and the input file from runfiles, cd's to the
# runfiles root, builds the one MATLAB statement from runfiles-root-RELATIVE paths
# (addpath the runner dir, then call the runner on the input file plus any baked-in tail),
# and execs the launcher exactly like matlab_run.
#
# RELATIVE PATHS PLUS A cd, because the launcher's docker branch bind-mounts its cwd —
# this wrapper's cwd — into the container at /bazel/work and runs there. The same
# statement then resolves whether MATLAB runs on the host (cwd = runfiles root) or in the
# container (cwd = /bazel/work, same tree mounted), with no OS-specific rewriting. The
# rlocation lookups above stay for their existence checks and to anchor the cwd; the
# STATEMENT uses the analysis-time relative paths. MATLAB_LAUNCH_CMD is a bare on-PATH
# in-image name.
_TEST_WRAPPER_TEMPLATE = """\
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
testfile="$(rlocation "{test_rlocation}")" || true
if [[ -z "${{testfile:-}}" ]]; then
  echo "{rule_name}: input file not found in runfiles: {test_rlocation}" >&2
  exit 1
fi

# Anchor cwd at the runfiles ROOT so the relative paths below resolve — on the
# host (in-image) directly, and in the container (the launcher mounts this
# cwd at /bazel/work). Prefer RUNFILES_DIR; otherwise strip the known relative
# suffix from the absolute rlocation result.
if [[ -n "${{RUNFILES_DIR:-}}" && -d "${{RUNFILES_DIR}}" ]]; then
  cd "${{RUNFILES_DIR}}"
else
  cd "${{testfile%/{test_rlocation}}}"
fi

# Toolchain-provided defaults, each overridable by --test_env / an exported var
# (same contract as matlab_run). Empty on the container-exec path; set for
# local-docker dev. MLM_LICENSE_TOKEN is never baked in (secret) — it flows
# purely through the test env. MATLAB_LAUNCH_CMD is a bare on-PATH name (in-image).
{batch_setup}
export MATLAB_LOCAL_DOCKER_IMAGE="${{MATLAB_LOCAL_DOCKER_IMAGE:-{local_docker_image}}}"
export MATLAB_LOCAL_DOCKER_ENV_FILE="${{MATLAB_LOCAL_DOCKER_ENV_FILE:-{local_docker_env_file}}}"
export MATLAB_LOCAL_DOCKER_LICENSE_FILE="${{MATLAB_LOCAL_DOCKER_LICENSE_FILE:-{local_docker_license_file}}}"
export MATLAB_LOCAL_DOCKER_DYNAMIC_USER="${{MATLAB_LOCAL_DOCKER_DYNAMIC_USER:-{local_docker_dynamic_user}}}"

statement="addpath('{runner_dir_rel}'); {runner}('{test_rlocation}'{call_tail})"
exec "${{launcher}}" "${{statement}}"
"""

_TEST_ATTRS = dict(
    EXEC_OS_ATTR,
    data = attr.label_list(
        allow_files = True,
        doc = "The model(s) and supporting files the test references (staged as " +
              "runfiles so MATLAB can resolve them). Declared explicitly; nothing " +
              "is inferred from the test file.",
    ),
    project = attr.label(
        allow_files = True,
        doc = "The MATLAB project the model under test belongs to: its `.prj` " +
              "file and the `resources/` tree that defines it, usually as one " +
              "filegroup:\n\n" +
              "    filegroup(\n" +
              "        name = \"project\",\n" +
              "        srcs = [\"MyProject.prj\", \"tools/prjCleanup.m\"] + " +
              "glob([\"resources/**\"]),\n" +
              "    )\n\n" +
              "A project defined by a `matlab.toml` (R2026b and newer) names that " +
              "file in place of the `.prj` and `resources/`.\n\n" +
              "The runner opens the project before it loads anything, so its folders " +
              "are on the MATLAB path and its startup code has run: a test that names " +
              "a model, harness or data file BY NAME resolves it the way the desktop " +
              "does, and the model finds its data dictionaries and configuration sets. " +
              "Without it, a test whose files sit in project subfolders cannot find " +
              "them.\n\n" +
              "`project` DOES NOT REPLACE `data` — only declared files are staged. The " +
              "project decides where MATLAB LOOKS.\n\n" +
              "Give every target in one project the same label.",
    ),
    _runfiles_lib = attr.label(
        default = "@bazel_tools//tools/bash/runfiles",
    ),
    **PROJECT_HELPER_ATTR
)

simulink_test = rule(
    implementation = _simulink_test_impl,
    test = True,
    # `setup` is added per rule rather than in `_TEST_ATTRS`, so each rule's doc and
    # runner own what it means there.
    #
    # IT IS A DEFAULT HERE, not a guarantee, and the attribute's own doc says so: the
    # suite is loaded by `TestSuite.fromFile` and never enumerated, so a case carrying a
    # parameter override, an iteration or a `VariantConfiguration` applies it per case and
    # wins. Keep a variant selection in one place — the target or the test file.
    attrs = dict(_TEST_ATTRS, **dict(setup_attr("data"), **{
        "test": attr.label(
            allow_single_file = [".mldatx"],
            mandatory = True,
            doc = "The Simulink Test file (.mldatx) authored in the Test Manager.",
        ),
        "deps": attr.label_list(
            providers = [SimulinkBuildInfo],
            doc = "The `simulink_build` targets for the models this harness " +
                  "simulates in ACCELERATOR mode. Each dependency's `.slxc` — and " +
                  "every `.slxc` its own `deps` reached — is copied into the cache " +
                  "folder this action uses before the suite runs, so Simulink RESTORES " +
                  "the model-reference simulation target (the compiled " +
                  "`<model>_msf` MEX) from it instead of building it again here. A " +
                  "harness that simulates everything in Normal mode has nothing to " +
                  "restore and wants no `deps`.\n\n" +
                  "WHAT IS RESTORED IS RELEASE-, PLATFORM- AND COMPILER-SPECIFIC. The " +
                  "key Simulink matches a `.slxc` on names the MATLAB release, the " +
                  "platform and the C compiler that produced it, so one built with a " +
                  "different compiler is ignored and the MEX is rebuilt. Nothing breaks " +
                  "when that happens — the saving simply does not materialize — which " +
                  "makes this an optimisation across one fleet of identically " +
                  "configured machines rather than a portable artifact.\n\n" +
                  "`deps` DOES NOT REPLACE `data`. A `.slxc` only ever stands in for a " +
                  "MISSING build output; running the suite still opens the models, so " +
                  "every `.slx` the harness reaches has to be staged and reachable in " +
                  "its own right. A `deps` edge does bring each dependency's `model` " +
                  "and `srcs` along, so those particular files are declared once, by " +
                  "the `simulink_build` target that builds them.",
        ),
        "_runner": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:run_simulink_test.m",
            doc = "The MATLAB entry point invoked in the action.",
        ),
    })),
    toolchains = ["//matlab:toolchain_type"],
    doc = "Run a Simulink Test (.mldatx) as a Bazel test.",
)

simulink_modeladvisor_test = rule(
    implementation = _simulink_modeladvisor_test_impl,
    test = True,
    attrs = dict(_TEST_ATTRS, **dict(setup_attr("data"), **{
        "test": attr.label(
            allow_single_file = [".slx", ".mdl"],
            mandatory = True,
            doc = "The Simulink model (.slx / .mdl) to check.",
        ),
        "check_ids": attr.string_list(
            doc = "Model Advisor check IDs to run (e.g. " +
                  "\"mathworks.jmaab.jc_0011\"). Leave EMPTY to run every check " +
                  "available for the model (enumerated at runtime). Mutually " +
                  "exclusive with `config`. The gate is red only on a hard check " +
                  "FAILURE; warnings are reported but do not fail the test, and " +
                  "not-applicable checks count as skipped.",
        ),
        "config": attr.label(
            allow_single_file = True,
            doc = "A Model Advisor configuration file whose checks to run, in " +
                  "place of `check_ids` (ModelAdvisor.run 'Configuration' form). " +
                  "Staged as a runfile and resolved at runtime. Mutually " +
                  "exclusive with a non-empty `check_ids`.",
        ),
        "observed": attr.label(
            allow_single_file = [".json"],
            doc = "A committed observation report to compare this run against. " +
                  "Unset (the default) records nothing and compares nothing.\n\n" +
                  "THIS IS THE ONLY THING THAT CATCHES AN INCOMPLETE `data` LIST. The " +
                  "verdict cannot: a check whose input was never staged does not FAIL, " +
                  "it does not run, and a check that did not run counts as skipped, so " +
                  "the test stays green while checking less than it says it does. A " +
                  "difference against the committed copy is a red test naming the check " +
                  "that changed.\n\n" +
                  "Every run writes its own report to the target's undeclared outputs, " +
                  "so creating and refreshing the committed copy are the same copy:\n\n" +
                  "    bazel run //pkg:my_advisor\n" +
                  "    cp bazel-testlogs/pkg/my_advisor/test.outputs/" +
                  "modeladvisor_observed.json \\\n" +
                  "       pkg/my_advisor_observed.json\n\n" +
                  "GENERATE IT WHERE EVERY FILE IS REACHABLE AND VERIFY IT WHERE ONLY " +
                  "`data` IS: an unsandboxed run records what the checks can do with " +
                  "nothing withheld, and a sandboxed `bazel test` is what shows a check " +
                  "losing its input.\n\n" +
                  "Compared: each check's status, the check selection, and the MATLAB " +
                  "release. Recorded but NOT compared: the files the run was observed " +
                  "to load, which legitimately differ across platforms and releases. " +
                  "Read that list when writing `data`.",
        ),
        "_runner": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:run_modeladvisor_check.m",
            doc = "The MATLAB entry point invoked in the action.",
        ),
    })),
    toolchains = ["//matlab:toolchain_type"],
    doc = "Run Model Advisor checks on a model as a Bazel test. Runs an " +
          "explicit `check_ids` list, all available checks (empty `check_ids`), " +
          "or a `config` file; red only on a hard failure, or on a difference " +
          "against a committed `observed` report.",
)
