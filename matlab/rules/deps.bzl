# Copyright 2026 The MathWorks, Inc.

"""matlab_deps — derive a file list from MATLAB and write it as a loadable `.bzl`.

Optional bootstrap tooling. Nothing in `simulink_codegen` needs it; it exists for the
one moment the build facts cannot help you — a model that has never built. Run it,
review the diff, commit the emitted file.

Three modes, selected by WHICH SUBJECT ATTRIBUTE IS SET. Each is named for the rule
that consumes what it writes:

| Attribute | Feeds | `depth` rungs (default) |
|---|---|---|
| `model` | a `simulink_codegen`'s `srcs` | `static` → `compile` → `codegen` (`compile`) |
| `test` | a `simulink_test`'s `data` | `static` → `run` (`run`) |
| `advisor` | a `simulink_modeladvisor_test`'s `data` | `run` only (`run`) |

Mode is the ACTIVITY, not the file type, which is why two of the three take a model:
the same model reads different files depending on what you do to it, and no single
analysis finds all three sets.

```console
$ bazel run //codegen/modelref:model_b_deps
matlab_deps: wrote codegen/modelref/model_b_deps.bzl with 5 dependencies
```

```starlark
MODEL_B_DEPS = [
    "//codegen/modelref:mdlref_banner.cgt",
    "//codegen/modelref:model_b_extra.m",
    "//codegen/modelref:model_b_params.m",
    "//codegen/modelref:shared_util.slx",
    "//codegen/modelref:shared_util_data.mat",
]
```

`load(":model_b_deps.bzl", "MODEL_B_DEPS")` puts that list in a `srcs`. READ IT FIRST:
it reports what the MODEL depends on, which is not the same as what one target should
declare. Here the last two entries belong to the target that generates `shared_util`
and arrive through `deps`, so naming them again would give one file two producers —
which is why `//codegen/modelref:model_b_code` spells its `srcs` out rather than
loading this list.

Then reconcile a `model` list against `inputs[]` in the build facts, which record what
code generation actually read; a run reports only the files THIS configuration reached,
and the emitted header says which caveat applies. The two `data` modes have nothing to
reconcile against — no test rule writes build facts, which is why they exist — so their
lists are `data` FRAGMENTS and say so in their header.

A model in a MATLAB project needs `project`, or the list comes out short rather than
wrong. `bazel run` has no sandbox: the project opens in your working copy, so read
`git status` too.

Why `bazel run` and not a build rule: the files this looks for are the ones nobody has
declared yet, so no action could be given them as inputs and a sandboxed action would
find nothing. Same shape as a Gazelle-style generator.
"""

load(
    "//matlab/rules/internal:deps_names.bzl",
    "code_target_problem",
    "default_symbol",
    "shell_unsafe_char",
    "symbol_problem",
)
load("//matlab/rules/internal:launcher.bzl", "EXEC_OS_ATTR", "resolve_launcher", "tools_cmd_lines", "tools_posix_lines")
load("//matlab/rules/internal:project.bzl", "PROJECT_HELPER_ATTR", "project_definition")
load("//matlab/rules/internal:runfiles.bzl", "manifest_key", "rlocation_path")
load("//matlab/rules/internal:setup.bzl", "DEPS_SETUP_ATTR", "setup_script")

# The copied name of the `setup` script, and the name the statement calls it by. Fixed,
# because only one setup folder ever reaches the MATLAB path.
_SETUP_NAME = "bazel_setup"

def _setup_stage_posix(ctx, setup_file):
    """The `sh` lines that copy a `setup` script into the temporary directory.

    Built here with the runfiles path already interpolated, rather than as a nested
    `{...}` key, so it does not depend on the order the substitutions are applied in.

    Args:
      ctx: the rule context.
      setup_file: the generated `.m`, or `None`.

    Returns:
      Shell lines, or a comment when the target has no `setup`.
    """
    if not setup_file:
        return "# This target has no `setup`."
    path = rlocation_path(ctx, setup_file)
    return "\n".join([
        "setup=\"$(rlocation \"%s\")\" || true" % path,
        "if [[ -z \"${setup:-}\" || ! -f \"${setup}\" ]]; then",
        "  echo \"matlab_deps: setup script not found in runfiles: %s\" >&2" % path,
        "  exit 1",
        "fi",
        "cp -- \"${setup}\" \"${tmp}/%s.m\"" % _SETUP_NAME,
        "chmod u+w \"${tmp}/%s.m\"" % _SETUP_NAME,
    ])

def _setup_manifest_cmd(ctx, setup_file):
    """The one manifest-loop line that reads a `setup` script's path.

    It goes INSIDE the `for /f ... do (` block, so it carries no parenthesis: a literal
    `)` there closes the block early. A `rem` rather than a blank line when there is no
    setup, for the same reason.

    Args:
      ctx: the rule context.
      setup_file: the generated `.m`, or `None`.

    Returns:
      One `cmd.exe` line.
    """
    if not setup_file:
        return "  rem This target has no setup."
    return "  if \"%%A\"==\"{}\" set \"SETUP=%%B\"".format(manifest_key(rlocation_path(ctx, setup_file)))

def _setup_stage_cmd(ctx, setup_file):
    """The `cmd.exe` lines that copy a `setup` script into the temporary directory.

    Args:
      ctx: the rule context.
      setup_file: the generated `.m`, or `None`.

    Returns:
      `cmd.exe` lines, or a `rem` when the target has no `setup`.
    """
    if not setup_file:
        return "rem This target has no setup."
    path = rlocation_path(ctx, setup_file)
    return "\r\n".join([
        "if not defined SETUP (",
        "  rd /s /q \"%TMPD%\"",
        "  echo matlab_deps: setup script not found in runfiles: " + path + " 1>&2",
        "  exit /b 1",
        ")",
        # The same forward-slash flip the other three need, for the same reason.
        "set \"SETUP=%SETUP:/=\\%\"",
        "copy /y \"%SETUP%\" \"%TMPD%\\" + _SETUP_NAME + ".m\" >nul",
        "if errorlevel 1 (",
        "  rd /s /q \"%TMPD%\"",
        "  echo matlab_deps: could not stage the setup script in %TMPD% 1>&2",
        "  exit /b 1",
        ")",
        "attrib -r \"%TMPD%\\" + _SETUP_NAME + ".m\" >nul",
    ])

def _quoted(value):
    """`value` as a MATLAB char literal.

    Args:
      value: an already-screened string.

    Returns:
      The value in single quotes. No escaping is needed: `shell_unsafe_char` has already
      refused a `'`, a `"` and a `\\` outright.
    """
    return "'" + value + "'"

def _matlab_cell(strings):
    """A MATLAB cell-array literal over `strings`.

    Args:
      strings: the already-screened strings.

    Returns:
      e.g. `["a", "b"]` -> `{'a', 'b'}`; empty -> `{}`. An empty cell is what
      `ModelAdvisor.run` is given when the selection comes from a configuration file or
      from `getCheckAll`, the same as in `simulink_modeladvisor_test`.
    """
    return "{" + ", ".join([_quoted(s) for s in strings]) + "}"

# The MODE is chosen by WHICH ATTRIBUTE HOLDS THE SUBJECT, not by a `mode = "..."`
# string, and each name is the rule that consumes what it writes. Mode is the ACTIVITY,
# not the file type: code generation reads TLC templates and `rtwmakecfg.m`, Model Advisor
# reads `sl_customization.m` and check callbacks, a Simulink Test reads baseline
# spreadsheets, and no single analysis finds all three.
_MODES = ["model", "test", "advisor"]

# The rungs of `depth` each mode has. ONE VOCABULARY ACROSS ALL THREE, so `static` means
# the same thing everywhere — nothing executed. The ladders differ because the rungs that
# exist differ: nothing compiles a `.mldatx`, and a Model Advisor run has nothing below it
# (see `_depth_problem`). ORDER IS THE LADDER, and a depth names a CEILING: every rung up
# to and including it runs, with the answers UNIONED.
_LADDERS = {
    "model": ["static", "compile", "codegen"],
    "test": ["static", "run"],
    "advisor": ["run"],
}

# Deep enough to be worth running on a machine that has Simulink. A license this MATLAB
# does not have NAMES the shallower rung in the failure.
_DEFAULT_DEPTHS = {
    "model": "compile",
    "test": "run",
    "advisor": "run",
}

# What each mode's rungs ARE, for the failure message. Written out rather than derived
# from `_LADDERS` because a bare list of four words does not say what they buy.
_LADDER_PROSE = {
    "model": "\"static\" (nothing executed), \"compile\" (an update-diagram compile) " +
             "or \"codegen\" (a full `slbuild`)",
    "test": "\"static\" (deserialize the `.mldatx`) or \"run\" (execute the cases)",
    "advisor": "\"run\", and only \"run\"",
}

def _mode_of(ctx):
    """The one mode this target's subject attribute selects.

    Args:
      ctx: the rule context.

    Returns:
      One of `_MODES`.

    More-than-one and none-at-all are caught HERE rather than left to MATLAB, so the
    failure names the target and arrives before a project is opened in the working copy.
    """
    set_attrs = [m for m in _MODES if getattr(ctx.file, m)]
    if len(set_attrs) > 1:
        fail(("%s: model, test and advisor are alternatives, and %s are set. They are " +
              "three different questions about what a file reads — what a model reads, " +
              "what a `.mldatx`'s cases read, what a Model Advisor run reads — and no " +
              "one analysis answers more than one of them. Use one target per mode and " +
              "load each list.") % (str(ctx.label), " and ".join(set_attrs)))
    if not set_attrs:
        fail(("%s: none of model, test or advisor is set. Name the model to analyse " +
              "(`model`), the `.mldatx` whose case data to read (`test`), or the model " +
              "to run Model Advisor over (`advisor`).") % str(ctx.label))
    return set_attrs[0]

def _depth_problem(mode, depth):
    """Why `depth` is not a rung of `mode`'s ladder, or `None` if it is.

    Args:
      mode: one of `_MODES`.
      depth: the requested rung.

    Returns:
      A sentence completing "depth = %r ...", or `None`.

    The advisor case gets its own explanation, because `static` there is not a typo but
    the reasonable thing to reach for.
    """
    if depth in _LADDERS[mode]:
        return None
    if mode == "advisor" and depth in ["static", "compile", "codegen"]:
        return ("is not available on an advisor target. A static closure of the model " +
                "omits `sl_customization.m` and every custom check callback — the files " +
                "this mode exists to find, because the check side of a run is not " +
                "reachable from the model at all. Running the checks is the only thing " +
                "that reports them, so " + _LADDER_PROSE["advisor"] + " is available here.")
    return ("is not a rung of a %s target's ladder. It has %s." %
            (mode, _LADDER_PROSE[mode]))

def _matlab_deps_impl(ctx):
    toolchain = ctx.toolchains["//matlab:toolchain_type"].matlabinfo
    launcher = resolve_launcher(ctx, toolchain)

    # Exactly one subject, and which one is settled HERE. `allow_single_file` has already
    # refused anything but a model to `model` and `advisor` and anything but a `.mldatx`
    # to `test`, so this needs no second look at the extension.
    mode = _mode_of(ctx)
    src = getattr(ctx.file, mode)

    # How hard to try, defaulted per mode and validated against that mode's ladder. Both
    # checks are Starlark-only, so a target that cannot work never costs a MATLAB startup.
    depth = ctx.attr.depth or _DEFAULT_DEPTHS[mode]
    problem = _depth_problem(mode, depth)
    if problem:
        fail("%s: depth = %r %s" % (str(ctx.label), depth, problem))

    # The check selection belongs to `advisor` and to nothing else. Rejected rather than
    # ignored, because a `config` silently dropped from a `model` target reads as a rule
    # that considered it and decided it did not matter.
    if mode != "advisor" and (ctx.file.config or ctx.attr.check_ids):
        fail(("%s: config and check_ids select which Model Advisor checks run, so they " +
              "belong to an `advisor` target. This one is a %s target, and nothing here " +
              "runs a check.") % (str(ctx.label), mode))
    if ctx.file.config and ctx.attr.check_ids:
        fail(("%s: config and check_ids are mutually exclusive — a configuration file " +
              "already names its checks. Set one, not both, exactly as " +
              "`simulink_modeladvisor_test` requires.") % str(ctx.label))

    # `setup` binds the state the model is read under, so it belongs to the mode that
    # reads a model, and to a depth that reads one. Both refused rather than ignored, for
    # the same reason `config` is: an attribute silently dropped reads as a rule that
    # considered it and decided it did not matter.
    if ctx.attr.setup.strip():
        if mode != "model":
            fail(("%s: setup binds the state a model is analysed under, so it belongs " +
                  "to a `model` target. This one is a %s target.") %
                 (str(ctx.label), mode))
        if depth == "static":
            fail(("%s: setup does nothing at depth = \"static\" — static analysis " +
                  "reports the files behind EVERY variant, so no value a setup binds " +
                  "can change this list. Remove the setup, or raise the depth to " +
                  "\"compile\".") % str(ctx.label))

    # The `slbuild` the codegen rung runs, as on `simulink_codegen`. Refused where no
    # rung would use it.
    code_target = ctx.attr.code_target
    problem = code_target_problem(mode, depth, code_target)
    if problem:
        fail("%s: code_target = %r %s" % (str(ctx.label), code_target, problem))

    # One entry point per mode. What the three share is downstream of the answer (paths to
    # labels, the license preflight, the observed-file collector, writing the `.bzl`) and
    # lives in `depsCommon.m`, staged for all three. The ATTRIBUTE NAME IS DERIVED FROM THE
    # MODE and the FUNCTION NAME FROM THE FILE NAME, so neither can drift.
    runner = getattr(ctx.file, "_" + mode + "_runner")
    entry_fn = runner.basename[:-len(".m")]
    src_rel = src.short_path

    # `short_path`, like the subject above, because MATLAB resolves this against the SOURCE
    # TREE the wrapper cd's to and not against an execroot. Only the definition file (the
    # `.prj` or `matlab.toml`) is used;
    # `project_definition`'s second return value matters to a sandboxed action, not to this.
    project_file, _ = project_definition(ctx)
    project_rel = project_file.short_path if project_file else ""

    # `short_path` for the same reason: a Model Advisor configuration is read after the
    # wrapper has cd'd to the source tree, where an execroot path would not resolve.
    config_rel = ctx.file.config.short_path if ctx.file.config else ""

    out = ctx.attr.out or (ctx.label.name + ".bzl")
    if not out.endswith(".bzl"):
        fail("%s: out = %r does not end in .bzl, so a BUILD file could not load() it." %
             (str(ctx.label), out))
    out_rel = ctx.label.package + "/" + out if ctx.label.package else out

    # Default the symbol from the target name, which is what makes the common case a
    # two-attribute rule: `model_b_deps` -> `MODEL_B_DEPS`.
    symbol = ctx.attr.symbol or default_symbol(ctx.label.name)
    problem = symbol_problem(symbol)
    if problem:
        fail("%s: symbol = %r %s." % (str(ctx.label), symbol, problem))

    # This target's own label: the runner puts it in the emitted header as the way to
    # regenerate the file, and the wrapper in its "only `bazel run` can do this" message.
    label_str = "//{}:{}".format(ctx.label.package, ctx.label.name)

    # Every value that reaches the statement is screened at the same trust level: each is
    # interpolated into an `sh` script and a `cmd.exe` script. No branch for the unset
    # cases — `shell_unsafe_char("")` has no character to object to. The check IDs are here
    # too, and get the same refusal rather than an escape: a check ID is
    # `mathworks.jmaab.db_0042`, and one that needs quoting is a typo.
    screened = [
        (mode, src_rel),
        ("out", out_rel),
        ("project", project_rel),
        ("config", config_rel),
    ]
    for check_id in ctx.attr.check_ids:
        screened.append(("check_ids entry", check_id))
    for name, value in screened:
        c = shell_unsafe_char(value)
        if c:
            fail("%s: the %s value %r contains %r, which a shell would interpret." %
                 (str(ctx.label), name, value, c))

    # THE WHOLE ARGUMENT LIST IS ONE SUBSTITUTION, so the templates below do not know how
    # many arguments there are or that the number varies by mode. Single-quoting is enough
    # because every value has just been screened. The first seven are the same for every
    # mode, in the same order; only `advisor` has a tail.
    call_args = [
        _quoted(src_rel),
        "'.'",
        _quoted(out_rel),
        _quoted(symbol),
        _quoted(label_str),
        _quoted(project_rel),
        _quoted(depth),
    ]
    if mode == "advisor":
        call_args.append(_quoted(config_rel))
        call_args.append(_matlab_cell(ctx.attr.check_ids))

    # `model` mode only, so position 8 is free — the `advisor` tail above already holds 8
    # and 9. A NAME, not a path: the statement's `addpath('${tmp}')` already covers the
    # directory the wrapper copies it into. Keep that in mind before giving `advisor` a
    # setup; it cannot reuse position 8.
    setup_file = setup_script(ctx)
    if setup_file:
        call_args.append(_quoted(_SETUP_NAME))

    # Position 9, so position 8 is passed empty when there is no setup. Unset adds
    # nothing, which keeps the statement of every other target as it was.
    if code_target:
        if not setup_file:
            call_args.append("''")
        call_args.append(_quoted(code_target))

    # One exec-platform probe picks both the launcher and the wrapper flavour. A
    # `.ps1` launcher (native Windows) needs a `.cmd` wrapper `bazel run` can exec;
    # the POSIX sh_binary gets the `.sh`. Both cd to the same anchor — the source tree
    # root — and build the same statement from paths relative to it.
    is_windows = launcher.is_windows
    script = ctx.actions.declare_file(ctx.label.name + (".cmd" if is_windows else ".sh"))
    substitutions = {
        "{launcher_rlocation}": rlocation_path(ctx, launcher.file),
        "{launcher_manifest_key}": manifest_key(rlocation_path(ctx, launcher.file)),
        "{runner_rlocation}": rlocation_path(ctx, runner),
        "{runner_manifest_key}": manifest_key(rlocation_path(ctx, runner)),
        "{runner_name}": runner.basename,
        "{common_rlocation}": rlocation_path(ctx, ctx.file._deps_common),
        "{common_manifest_key}": manifest_key(rlocation_path(ctx, ctx.file._deps_common)),
        "{common_name}": ctx.file._deps_common.basename,
        "{helper_rlocation}": rlocation_path(ctx, ctx.file._project_helper),
        "{helper_manifest_key}": manifest_key(rlocation_path(ctx, ctx.file._project_helper)),
        "{helper_name}": ctx.file._project_helper.basename,
        "{entry_fn}": entry_fn,
        "{call_args}": ", ".join(call_args),
        "{label}": label_str,
        "{launch_cmd}": toolchain.launch_cmd,
        "{local_docker_image}": toolchain.local_docker_image,
        "{local_docker_env_file}": toolchain.local_docker_env_file,
        "{local_docker_license_file}": toolchain.local_docker_license_file,
        "{local_docker_dynamic_user}": toolchain.local_docker_dynamic_user,
        "{setup_manifest_cmd}": _setup_manifest_cmd(ctx, setup_file),
        "{setup_stage_cmd}": _setup_stage_cmd(ctx, setup_file),
        "{setup_stage_posix}": _setup_stage_posix(ctx, setup_file),
        "{tools_setup_posix}": tools_posix_lines(ctx, launcher, "matlab_deps"),
        "{tools_setup_cmd}": "\r\n".join(tools_cmd_lines(ctx, launcher, "matlab_deps", "%MF%")),
    }
    template = _WINDOWS_TEMPLATE if is_windows else _POSIX_TEMPLATE
    for key, value in substitutions.items():
        template = template.replace(key, value)
    ctx.actions.write(output = script, is_executable = True, content = template)

    # The subject, the project definition and the Model Advisor `config` are staged for ONE
    # reason:
    # `bazel run` then fails on a missing or misspelled path before MATLAB starts. The
    # analysis itself reads the source tree.
    #
    # And only the definition file, not the rest of what `project` supplies — unlike
    # `simulink_codegen`, whose action reads the project out of the sandbox. One file buys
    # the analysis-time label check; a staged `resources/` tree is several hundred
    # runfiles entries nothing reads.
    #
    # The three `.m` files are different: the wrapper physically reads each one out of the
    # runfiles to copy it. Only ONE of the three entry points is staged — the one this
    # target's mode selects.
    staged = [
        launcher.file,
        runner,
        ctx.file._deps_common,
        ctx.file._project_helper,
        src,
    ]
    if project_file:
        staged.append(project_file)
    if ctx.file.config:
        staged.append(ctx.file.config)
    if setup_file:
        staged.append(setup_file)

    inherited = [launcher.runfiles]
    if not is_windows:
        inherited.append(ctx.attr._runfiles_lib[DefaultInfo].default_runfiles)

    runfiles = ctx.runfiles(files = staged).merge_all(inherited)
    return [DefaultInfo(executable = script, runfiles = runfiles)]

# THREE `.m` FILES are COPIED into a temporary directory inside the source tree rather
# than added to the MATLAB path where they lie: the selected entry point, the shared
# machinery it calls, and the shared project helper. cwd here is the source tree root and
# the launcher's docker branch bind-mounts exactly that cwd at /bazel/work, so a path
# outside it (the runfiles tree) does not exist for a containerized MATLAB. A copy inside
# the tree resolves identically on both lanes, and is removed on the way out, including
# on failure. All three are staged unconditionally — a conditional copy on the `cmd.exe`
# side is an if-block a literal `)` can close early.
#
# A `setup` script is a FOURTH copy, and the only conditional one. It is resolved at
# ANALYSIS time into `{setup_stage_posix}` / `{setup_stage_cmd}`, so the generated script
# still holds no runtime branch around a copy: the lines are either there or they are not.
# MATLAB here runs under `bazel run` rather than in a cached action, so a wrapper that
# differs between a target with a setup and one without costs nothing.
#
# WHICH ENTRY POINT varies by SUBSTITUTION, not by a branch: `{runner_rlocation}` and
# `{runner_name}` name whichever of the three the rule picked, `{entry_fn}` is that file's
# name without `.m`, and `{call_args}` is its whole argument list. So the templates below
# do not know there are three modes.
_POSIX_TEMPLATE = """\
#!/usr/bin/env bash
set -euo pipefail
# --- begin runfiles.bash initialization v3 ---
# Copy-pasted from the Bazel Bash runfiles library v3.
set +e
f=bazel_tools/tools/bash/runfiles/runfiles.bash
source "${RUNFILES_DIR:-/dev/null}/$f" 2>/dev/null || \\
  source "$(grep -sm1 "^$f " "${RUNFILES_MANIFEST_FILE:-/dev/null}" | cut -f2- -d' ')" 2>/dev/null || \\
  source "$0.runfiles/$f" 2>/dev/null || \\
  source "$(grep -sm1 "^$f " "$0.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null || \\
  source "$(grep -sm1 "^$f " "$0.exe.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null || \\
  { echo>&2 "ERROR: cannot find $f"; exit 1; }; f=; set -e
# --- end runfiles.bash initialization v3 ---

launcher="$(rlocation "{launcher_rlocation}")" || true
if [[ -z "${launcher:-}" || ! -x "${launcher}" ]]; then
  echo "matlab_deps: launcher not found in runfiles: {launcher_rlocation}" >&2
  exit 1
fi
{tools_setup_posix}
runner="$(rlocation "{runner_rlocation}")" || true
if [[ -z "${runner:-}" || ! -f "${runner}" ]]; then
  echo "matlab_deps: runner not found in runfiles: {runner_rlocation}" >&2
  exit 1
fi
common="$(rlocation "{common_rlocation}")" || true
if [[ -z "${common:-}" || ! -f "${common}" ]]; then
  echo "matlab_deps: shared runner module not found in runfiles: {common_rlocation}" >&2
  exit 1
fi
helper="$(rlocation "{helper_rlocation}")" || true
if [[ -z "${helper:-}" || ! -f "${helper}" ]]; then
  echo "matlab_deps: project helper not found in runfiles: {helper_rlocation}" >&2
  exit 1
fi

# Set by `bazel run` and by nothing else. Its absence means this was invoked
# directly, where there is no source tree to analyse and no safe guess at one.
if [[ -z "${BUILD_WORKSPACE_DIRECTORY:-}" ]]; then
  echo "matlab_deps: BUILD_WORKSPACE_DIRECTORY is not set." >&2
  echo "This target reads and writes your source tree, which only 'bazel run' can do:" >&2
  echo "    bazel run {label}" >&2
  exit 1
fi
cd "${BUILD_WORKSPACE_DIRECTORY}"

tmp=".matlab_deps.$$"
cleanup() { rm -rf "${tmp}"; }
trap cleanup EXIT
mkdir -p "${tmp}"
cp -- "${runner}" "${tmp}/{runner_name}"
cp -- "${common}" "${tmp}/{common_name}"
cp -- "${helper}" "${tmp}/{helper_name}"
# Runfiles are read-only, and `cp` carries that mode to a destination it creates.
chmod u+w "${tmp}/{runner_name}" "${tmp}/{common_name}" "${tmp}/{helper_name}"
{setup_stage_posix}

# Toolchain-provided defaults, each overridable by the caller's environment
# (--run_env or an exported var). MLM_LICENSE_TOKEN is never baked in (secret) and
# flows purely through the run env.
export MATLAB_LAUNCH_CMD="${MATLAB_LAUNCH_CMD:-{launch_cmd}}"
export MATLAB_LOCAL_DOCKER_IMAGE="${MATLAB_LOCAL_DOCKER_IMAGE:-{local_docker_image}}"
export MATLAB_LOCAL_DOCKER_ENV_FILE="${MATLAB_LOCAL_DOCKER_ENV_FILE:-{local_docker_env_file}}"
export MATLAB_LOCAL_DOCKER_LICENSE_FILE="${MATLAB_LOCAL_DOCKER_LICENSE_FILE:-{local_docker_license_file}}"
export MATLAB_LOCAL_DOCKER_DYNAMIC_USER="${MATLAB_LOCAL_DOCKER_DYNAMIC_USER:-{local_docker_dynamic_user}}"

# `.` is the source tree root on both lanes: the host branch keeps this cwd, and the
# docker branch mounts it at /bazel/work and works there — which is why the second
# argument inside `{call_args}` is always `'.'`. `{entry_fn}` and `{call_args}` are
# whichever entry point this target's mode selected and its whole argument list.
statement="addpath('${tmp}'); {entry_fn}({call_args})"
# Not `exec`: the trap has to run so the temporary directory does not survive.
"${launcher}" "${statement}"
"""

# Native-Windows `.cmd`. No runfiles.bash here, and the runfiles TREE may not be
# materialized, so the manifest is parsed directly. Delayed expansion is deliberately
# NOT enabled, so a `!` in a path stays literal. Emitted with CRLF for cmd.exe.
_WINDOWS_TEMPLATE = "\r\n".join([
    "@echo off",
    "setlocal",
    "rem Locate the runfiles manifest: the RUNFILES_* vars under `bazel run`, else",
    "rem the sibling of this .cmd for a direct invocation.",
    "rem NOTE: no `(` or `)` in echoed text inside an if-block - a literal `)` closes",
    "rem the block early, so what follows would run unconditionally.",
    "set \"MF=\"",
    "if defined RUNFILES_MANIFEST_FILE if exist \"%RUNFILES_MANIFEST_FILE%\" set \"MF=%RUNFILES_MANIFEST_FILE%\"",
    "if not defined MF if defined RUNFILES_DIR if exist \"%RUNFILES_DIR%\\MANIFEST\" set \"MF=%RUNFILES_DIR%\\MANIFEST\"",
    "if not defined MF if exist \"%~f0.runfiles\\MANIFEST\" set \"MF=%~f0.runfiles\\MANIFEST\"",
    "if not defined MF if exist \"%~f0.runfiles_manifest\" set \"MF=%~f0.runfiles_manifest\"",
    "if not defined MF (",
    "  echo matlab_deps: runfiles manifest not found via RUNFILES_MANIFEST_FILE, RUNFILES_DIR, or next to %~f0 1>&2",
    "  exit /b 1",
    ")",
    "set \"LAUNCHER=\"",
    "set \"RUNNER=\"",
    "set \"COMMON=\"",
    "set \"HELPER=\"",
    "set \"SETUP=\"",
    "rem One pass, five keys. Every read of these variables is AFTER the closing `)`:",
    "rem without delayed expansion a %VAR% inside the loop body would yield the value",
    "rem it had before the loop started. %%B is a for-variable, so it is per-iteration.",
    "for /f \"usebackq tokens=1,* delims= \" %%A in (\"%MF%\") do (",
    "  if \"%%A\"==\"{launcher_manifest_key}\" set \"LAUNCHER=%%B\"",
    "  if \"%%A\"==\"{runner_manifest_key}\" set \"RUNNER=%%B\"",
    "  if \"%%A\"==\"{common_manifest_key}\" set \"COMMON=%%B\"",
    "  if \"%%A\"==\"{helper_manifest_key}\" set \"HELPER=%%B\"",
    "{setup_manifest_cmd}",
    ")",
    "if not defined LAUNCHER (",
    "  echo matlab_deps: launcher not found in runfiles: {launcher_rlocation} 1>&2",
    "  exit /b 1",
    ")",
    "{tools_setup_cmd}",
    "if not defined RUNNER (",
    "  echo matlab_deps: runner not found in runfiles: {runner_rlocation} 1>&2",
    "  exit /b 1",
    ")",
    "if not defined COMMON (",
    "  echo matlab_deps: shared runner module not found in runfiles: {common_rlocation} 1>&2",
    "  exit /b 1",
    ")",
    "if not defined HELPER (",
    "  echo matlab_deps: project helper not found in runfiles: {helper_rlocation} 1>&2",
    "  exit /b 1",
    ")",
    "rem Set by `bazel run` and by nothing else.",
    "if not defined BUILD_WORKSPACE_DIRECTORY (",
    "  echo matlab_deps: BUILD_WORKSPACE_DIRECTORY is not set. 1>&2",
    "  echo This target reads and writes your source tree, which only 'bazel run' can do: 1>&2",
    "  echo     bazel run {label} 1>&2",
    "  exit /b 1",
    ")",
    "rem The manifest writes paths with FORWARD slashes; `copy` reads one as the start",
    "rem of a command switch, so it must see neither. Omitting either line gives an",
    "rem `Invalid switch` from `copy`, not a missing-file error.",
    "set \"RUNNER=%RUNNER:/=\\%\"",
    "set \"COMMON=%COMMON:/=\\%\"",
    "set \"HELPER=%HELPER:/=\\%\"",
    "cd /d \"%BUILD_WORKSPACE_DIRECTORY%\" || exit /b 1",
    "set \"TMPD=.matlab_deps.%RANDOM%\"",
    "md \"%TMPD%\" || exit /b 1",
    "copy /y \"%RUNNER%\" \"%TMPD%\\{runner_name}\" >nul",
    "if errorlevel 1 (",
    "  rd /s /q \"%TMPD%\"",
    "  echo matlab_deps: could not stage the runner in %TMPD% 1>&2",
    "  exit /b 1",
    ")",
    "copy /y \"%COMMON%\" \"%TMPD%\\{common_name}\" >nul",
    "if errorlevel 1 (",
    "  rd /s /q \"%TMPD%\"",
    "  echo matlab_deps: could not stage the shared runner module in %TMPD% 1>&2",
    "  exit /b 1",
    ")",
    "copy /y \"%HELPER%\" \"%TMPD%\\{helper_name}\" >nul",
    "if errorlevel 1 (",
    "  rd /s /q \"%TMPD%\"",
    "  echo matlab_deps: could not stage the project helper in %TMPD% 1>&2",
    "  exit /b 1",
    ")",
    "rem Runfiles are read-only, and `copy` carries that attribute to the new file.",
    "attrib -r \"%TMPD%\\{runner_name}\" >nul",
    "attrib -r \"%TMPD%\\{common_name}\" >nul",
    "attrib -r \"%TMPD%\\{helper_name}\" >nul",
    "{setup_stage_cmd}",
    "rem Toolchain-provided defaults, each overridable by the caller's env. No secret",
    "rem is baked in; MLM_LICENSE_TOKEN flows purely through the run env.",
    "if not defined MATLAB_LAUNCH_CMD set \"MATLAB_LAUNCH_CMD={launch_cmd}\"",
    "if not defined MATLAB_LOCAL_DOCKER_IMAGE set \"MATLAB_LOCAL_DOCKER_IMAGE={local_docker_image}\"",
    "if not defined MATLAB_LOCAL_DOCKER_ENV_FILE set \"MATLAB_LOCAL_DOCKER_ENV_FILE={local_docker_env_file}\"",
    "if not defined MATLAB_LOCAL_DOCKER_LICENSE_FILE set \"MATLAB_LOCAL_DOCKER_LICENSE_FILE={local_docker_license_file}\"",
    "if not defined MATLAB_LOCAL_DOCKER_DYNAMIC_USER set \"MATLAB_LOCAL_DOCKER_DYNAMIC_USER={local_docker_dynamic_user}\"",
    "rem `.` is the source tree root on both lanes: the host branch keeps this cwd,",
    "rem and the docker branch mounts it at /bazel/work and works there, which is why",
    "rem the second argument inside {call_args} is always '.'. {entry_fn} and {call_args}",
    "rem are whichever entry point this target's mode selected and its argument list.",
    "set \"STMT=addpath('%TMPD%'); {entry_fn}({call_args})\"",
    "powershell -NoProfile -ExecutionPolicy Bypass -File \"%LAUNCHER%\" \"%STMT%\"",
    "set \"RC=%ERRORLEVEL%\"",
    "rd /s /q \"%TMPD%\"",
    "exit /b %RC%",
    "",
])

matlab_deps = rule(
    implementation = _matlab_deps_impl,
    executable = True,
    attrs = dict(
        EXEC_OS_ATTR,
        model = attr.label(
            allow_single_file = [".slx", ".mdl"],
            doc = "The model to analyse, for a list to review into a " +
                  "`simulink_codegen`'s `srcs`. Read from your source tree at run time, " +
                  "not from the build's inputs. Exactly one of `model`, `test` or " +
                  "`advisor` is required, and which one you set is what selects the " +
                  "mode.\n\n" +
                  "A model in a MATLAB project needs `project` as well, or the list " +
                  "comes out short.\n\n" +
                  "This mode has the deepest ladder: `depth` may be `static`, " +
                  "`compile` or `codegen`, and defaults to `compile`.",
        ),
        test = attr.label(
            allow_single_file = [".mldatx"],
            doc = "The Simulink Test file to read, for a list to review into a " +
                  "`simulink_test`'s `data`. Exactly one of `model`, `test` or " +
                  "`advisor` is required.\n\n" +
                  "`depth` may be `static` or `run` here, and defaults to `run`.\n\n" +
                  "`static` COVERS THE CASE DATA AND ONLY THAT: the input, baseline and " +
                  "parameter-set files the cases point at BY PATH, plus the test file's " +
                  "own `.slmx` requirement links. Those paths are recorded nowhere else " +
                  "— a test rule writes no build facts — so this replaces the `glob()` " +
                  "over a spreadsheet naming convention that otherwise stands in for " +
                  "one.\n\n" +
                  "IT CANNOT COVER what the test file names WITHOUT a path: its model, " +
                  "its harnesses, its requirement sets. A name cannot become a label, so " +
                  "those stay hand-declared; the run prints each one it saw.\n\n" +
                  "`run` is the default because executing the cases makes those names " +
                  "resolve to files MATLAB opened. The two depths are unioned, never " +
                  "swapped — a case that did not run still contributes its statically " +
                  "recorded data.\n\n" +
                  "`project` IS REQUIRED AT `run` AND NOT AT `static`: loading a test " +
                  "file opens no project and simulates nothing, while running the cases " +
                  "resolves the model, which for a model in a project means the project " +
                  "is open. A licensed Simulink Test is the cost at either depth.",
        ),
        advisor = attr.label(
            allow_single_file = [".slx", ".mdl"],
            doc = "The model to run Model Advisor over, for a list to review into a " +
                  "`simulink_modeladvisor_test`'s `data`. Exactly one of `model`, `test` or " +
                  "`advisor` is required.\n\n" +
                  "A DIFFERENT MODE FROM `model` EVEN THOUGH BOTH TAKE A MODEL: a run " +
                  "reads `sl_customization.m` and every enabled check's callback, and " +
                  "the check side of a run is not reachable from the model at all, so " +
                  "analysing the model finds none of them.\n\n" +
                  "`depth` is `run` here and there is no other rung.\n\n" +
                  "Name the same check selection the `simulink_modeladvisor_test` you are " +
                  "feeding uses — `config` or `check_ids` — or neither, which runs " +
                  "every available check exactly as the test rule does. The list " +
                  "describes the run it did: a narrower selection loads less.\n\n" +
                  "`project` matters here for the same reason it does on `model`, and " +
                  "with the same consequence for your working copy.",
        ),
        depth = attr.string(
            doc = "How hard to try, as a ceiling on a per-mode ladder. Defaults to " +
                  "`compile` on a `model`, `run` on a `test`, `run` on an `advisor`.\n\n" +
                  "| `depth` | Available on | What it does |\n" +
                  "|---|---|---|\n" +
                  "| `static` | `model`, `test` | nothing is executed |\n" +
                  "| `compile` | `model` | an update-diagram compile |\n" +
                  "| `codegen` | `model` | a full `slbuild` |\n" +
                  "| `run` | `test`, `advisor` | executes the activity |\n\n" +
                  "EVERY RUNG UP TO THE CEILING RUNS, and their answers are UNIONED. " +
                  "Static analysis reports the files behind EVERY variant of a variant " +
                  "subsystem while an active run reports only the variant that was " +
                  "active, so a deeper collector is a DIFFERENT one and not a better " +
                  "one. The emitted header records the depth reached.\n\n" +
                  "THE DEFAULTS ASSUME MATLAB + SIMULINK. A model that has never " +
                  "compiled fails at `compile`; `depth = \"static\"` is the way down, " +
                  "and the failure says so. A license this MATLAB does not have also " +
                  "fails the target, naming the product and the shallower rung that " +
                  "does not need it — the list is never silently shortened.",
        ),
        code_target = attr.string(
            doc = "Which `slbuild` the `codegen` rung runs, as on `simulink_codegen`: " +
                  "`top_model` (the default when unset) or `model_reference`, which " +
                  "builds the model as a referenced model. Set it to what the " +
                  "`simulink_codegen` you are feeding sets, so the list describes the " +
                  "build that target does.\n\n" +
                  "`model` targets at `depth = \"codegen\"` only. Set anywhere else it " +
                  "is refused rather than ignored.",
        ),
        config = attr.label(
            allow_single_file = True,
            doc = "A Model Advisor configuration file (`.json`), for an `advisor` " +
                  "target. Mutually exclusive with `check_ids`, exactly as in " +
                  "`simulink_modeladvisor_test` — a configuration already names its " +
                  "checks.\n\n" +
                  "Point it at the same file the `simulink_modeladvisor_test` you are " +
                  "feeding uses, or the list will describe a different run from the one the " +
                  "`data` has to satisfy.",
        ),
        check_ids = attr.string_list(
            doc = "Model Advisor check IDs to run, for an `advisor` target. Mutually " +
                  "exclusive with `config`; leaving both unset runs every available " +
                  "check, which is the widest possible discovery and the slowest.\n\n" +
                  "THE RULE DOES NOT MAP THESE TO PRODUCTS, and cannot: which toolbox " +
                  "a check comes from is not derivable from its ID, and the check set " +
                  "varies between installs. It preflights Simulink and leaves the rest " +
                  "to MATLAB — without Simulink Check the `mathworks.jmaab.*` IDs do " +
                  "not resolve and the run fails with\n\n" +
                  "    The following Check IDs are invalid\n\n" +
                  "NAMING THE CHECKS, whether the selection came from here or from " +
                  "`config`.",
        ),
        out = attr.string(
            doc = "Destination, relative to this target's package. Defaults to " +
                  "`<name>.bzl`. Must end in `.bzl`, since a BUILD file has to be " +
                  "able to `load()` it.",
        ),
        symbol = attr.string(
            doc = "Name of the list the emitted file assigns. Defaults to the " +
                  "target name upper-cased, e.g. `model_b_deps` -> `MODEL_B_DEPS`.",
        ),
        project = attr.label(
            allow_files = True,
            doc = "The MATLAB project this model belongs to: its `.prj` file and the " +
                  "`resources/` tree that defines it, as one `filegroup` over both.\n\n" +
                  "    filegroup(\n" +
                  "        name = \"project\",\n" +
                  "        srcs = [\"MyProject.prj\", \"tools/prjCleanup.m\"] + " +
                  "glob([\"resources/**\"]),\n" +
                  "    )\n\n" +
                  "A project defined by a `matlab.toml` (R2026b and newer) names " +
                  "that file in place of the `.prj` and `resources/`.\n\n" +
                  "The project is opened before the analysis runs, so the model " +
                  "resolves what it resolves in the desktop: its folders are on the " +
                  "MATLAB path and its startup code has run.\n\n" +
                  "WITHOUT IT THE ANALYSIS DOES NOT FAIL, IT UNDER-REPORTS. A model " +
                  "in a project finds its data dictionary, its configuration set and " +
                  "its block libraries by NAME on that path, and a lookup that misses " +
                  "is a warning:\n\n" +
                  "    Warning: Model 'MyModel' unable to find data dictionary " +
                  "'DD_MyModel.sldd'.\n\n" +
                  "so the emitted list comes out short and still looks like an " +
                  "answer.\n\n" +
                  "RUNNING THIS OPENS THE PROJECT IN YOUR WORKING COPY. `bazel run` " +
                  "has no sandbox to throw away: the project's startup code runs " +
                  "against your real tree, its cache folder is a real folder in it, " +
                  "and MATLAB may rewrite the project's own bookkeeping under " +
                  "`resources/`. Read `git status`, not just the emitted file.\n\n" +
                  "Exactly one `.prj` or `matlab.toml` must be in the label, and every target in one " +
                  "project should use the same label. The project's own definition files " +
                  "are not candidates for the emitted list — the runner skips them.\n\n" +
                  "AN `advisor` TARGET NEEDS IT FOR ONE MORE REASON: an " +
                  "`sl_customization.m` inside the project is registered by the project " +
                  "opening, and without that the custom checks it declares are not there " +
                  "to run.\n\n" +
                  "A `test` TARGET NEEDS IT AT `run` AND NOT AT `static`: a `.mldatx` " +
                  "gives up its recorded paths without a project, a model or a " +
                  "simulation, while running the cases resolves the model and harness BY " +
                  "NAME, and a name resolves on the project's path or not at all.",
        ),
        # Three entry points and one shared module: a `.m` file exposes exactly one
        # function to the outside, so the three modes cannot be three functions in one
        # file and still all be callable — which is also why `depsCommon.m` is a classdef
        # of statics. The attribute names are `_<mode>_runner` because the implementation
        # looks them up from the mode, so a fourth mode needs no new branch.
        _model_runner = attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:model_deps.m",
            doc = "The MATLAB entry point for a `model`: dependency analysis, then the " +
                  "compile and codegen rungs when `depth` asks for them.",
        ),
        _test_runner = attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:simulink_test_deps.m",
            doc = "The MATLAB entry point for a `test`: reads the `.mldatx`'s case data, " +
                  "then runs the cases when `depth` asks for it.",
        ),
        _advisor_runner = attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:advisor_deps.m",
            doc = "The MATLAB entry point for an `advisor`: runs Model Advisor and " +
                  "reports what the run loaded.",
        ),
        _deps_common = attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:depsCommon.m",
            doc = "What all three entry points share: the license preflight, the " +
                  "observed-file collector, paths to labels, and writing the `.bzl`.",
        ),
        _runfiles_lib = attr.label(
            default = "@bazel_tools//tools/bash/runfiles",
        ),
        **dict(PROJECT_HELPER_ATTR, **DEPS_SETUP_ATTR)
    ),
    toolchains = ["//matlab:toolchain_type"],
    doc = "Derive a file list from MATLAB and write it as a loadable `.bzl`. Three " +
          "modes, one per consuming rule, selected by which subject attribute you " +
          "set: a `model`'s dependencies for a `simulink_codegen`'s `srcs`, a Simulink " +
          "`test` file's case data for a `simulink_test`'s `data`, or what an " +
          "`advisor` run reads for a `simulink_modeladvisor_test`'s `data`. `depth` says " +
          "how hard to try, per mode, and the emitted header records what it reached.\n\n" +
          "Optional bootstrap tooling — run it with `bazel run`, review the diff, " +
          "commit it. A `model` list is then reconciled against the `inputs` list the " +
          "first build records, and needs `project` when the model is in one or it " +
          "comes out short rather than wrong; the two `data` lists have no build " +
          "facts to reconcile against, because no test rule writes any, which is why " +
          "they exist.",
)
