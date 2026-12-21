# Copyright 2026 The MathWorks, Inc.

"""simulink_codegen_facts_update — copy a generated facts `.bzl` into the source tree.

`simulink_codegen` writes `<name>_facts.bzl` into `bazel-bin` like any other output.
That file has to be **committed**, because `cc_library` needs `File` objects while Bazel
is still analysing. Only `bazel run` can write into the source tree, and
`simulink_codegen` creates one of these targets for you, named after itself:

```console
$ bazel run //codegen/counter:counter_code.update_facts --run_validations=false
simulink_codegen_facts_update: wrote codegen/counter/counter_code_facts.bzl
```

Then `git diff` shows what code generation changed, and you commit it.

THE FLAG IS PART OF THE COMMAND, not an option: once the BUILD file passes the committed
file as `facts` the codegen target carries a drift gate on it, validation actions run for
everything that depends on the gated target, and this is one of them — so without the flag
the refresh is blocked by the staleness it exists to clear. Bazel reads the flag, so it
goes before any `--`; this target takes no arguments and rejects any it is given.

Instantiate the rule directly only to override the destination, or to write the facts
somewhere other than beside the `simulink_codegen` target.
"""

load("//matlab/rules:codegen.bzl", "SimulinkCodegenInfo")
load("//matlab/rules/internal:runfiles.bzl", "manifest_key", "rlocation_path")
load("//matlab/rules/internal:suffixes.bzl", _UPDATE_FACTS_SUFFIX = "UPDATE_FACTS_SUFFIX")

# The `.update_facts` suffix, re-exported: this is where the ruleset reads it from. The
# string lives in `internal/suffixes.bzl` so `codegen.bzl`, which this module loads, can
# load it without a cycle.
UPDATE_FACTS_SUFFIX = _UPDATE_FACTS_SUFFIX

# Characters rejected in `out`. The value is interpolated into both a `sh` and a `.cmd`
# script, and it names a path in the user's own source tree, so anything either shell
# would interpret is refused up front. `%` and `!` are cmd's; the rest are sh's or
# common to both.
_UNSAFE_CHARS = "'\"`$&|;<>^*?()[]{}%!\\ \t\n"

def _out_problem(out):
    """Why `out` is unusable as a source-tree-relative path, or `None` if it is."""
    if out.startswith("/"):
        return "is an absolute path"
    if ":" in out:
        return "looks absolute or drive-qualified"
    if out.endswith("/"):
        return "names a directory, not a file"
    for c in _UNSAFE_CHARS.elems():
        if c in out:
            return "contains %r, which a shell would interpret" % c
    for part in out.split("/"):
        if part == "" or part == "." or part == "..":
            return "has an empty or relative path segment"
    if not out.endswith(".bzl"):
        return "does not end in .bzl, so `load()` could not read it"
    return None

def _simulink_codegen_facts_update_impl(ctx):
    facts_bzl = ctx.attr.codegen[SimulinkCodegenInfo].facts_bzl

    # Default to the generated file's own name, so the committed copy and the
    # `bazel-bin` original share a filename.
    out = ctx.attr.out or facts_bzl.basename
    problem = _out_problem(out)
    if problem:
        fail("%s: out = %r %s." % (str(ctx.label), out, problem))

    # Relative to THIS target's package, not the codegen target's, so a file a BUILD
    # file `load()`s sits next to that BUILD file. For the target simulink_codegen
    # creates, the two packages are the same anyway.
    dest = ctx.label.package + "/" + out if ctx.label.package else out

    is_windows = ctx.file._exec_os.extension == "windows"
    script = ctx.actions.declare_file(
        ctx.label.name + (".cmd" if is_windows else ".sh"),
    )
    label = "//{}:{}".format(ctx.label.package, ctx.label.name)
    if is_windows:
        content = _windows_script(rlocation_path(ctx, facts_bzl), dest, label)
    else:
        content = _posix_script(rlocation_path(ctx, facts_bzl), dest, label)
    ctx.actions.write(output = script, is_executable = True, content = content)

    # The generated file reaches the script through the runfiles MANIFEST rather than a
    # `bazel-bin` path, so the script needs neither the convenience symlinks (absent
    # under `--symlink_prefix`) nor a particular launch directory.
    runfiles = ctx.runfiles(files = [facts_bzl])
    if not is_windows:
        runfiles = runfiles.merge(
            ctx.attr._runfiles_lib[DefaultInfo].default_runfiles,
        )
    return [DefaultInfo(executable = script, runfiles = runfiles)]

# The `# --- begin runfiles.bash …` block is the canonical preamble from
# @bazel_tools//tools/bash/runfiles, so `rlocation` works whether the script is launched
# via `bazel run` (RUNFILES_* set) or directly.
_POSIX_TEMPLATE = """\
#!/usr/bin/env bash
set -euo pipefail
# Arguments after `--` reach this script, not Bazel, so a Bazel option put there would
# be silently ignored.
if [[ $# -gt 0 ]]; then
  echo "simulink_codegen_facts_update: takes no arguments. Bazel options such as" >&2
  echo "--run_validations=false go before --:" >&2
  echo "    bazel run {label} --run_validations=false" >&2
  exit 2
fi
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

src="$(rlocation "{facts_rlocation}")" || true
if [[ -z "${{src:-}}" || ! -f "${{src}}" ]]; then
  echo "simulink_codegen_facts_update: generated facts not found in runfiles: {facts_rlocation}" >&2
  exit 1
fi

# Set by `bazel run` and by nothing else. Its absence means this script was invoked
# directly, where there is no source tree to write to and no safe guess at one.
if [[ -z "${{BUILD_WORKSPACE_DIRECTORY:-}}" ]]; then
  echo "simulink_codegen_facts_update: BUILD_WORKSPACE_DIRECTORY is not set." >&2
  echo "This target writes into your source tree, which only 'bazel run' can do:" >&2
  echo "    bazel run {label}" >&2
  exit 1
fi

dest="${{BUILD_WORKSPACE_DIRECTORY}}/{dest}"
mkdir -p "$(dirname "${{dest}}")"
cp -- "${{src}}" "${{dest}}"
# Everything under bazel-bin is read-only and `cp` carries that mode to a destination it
# CREATES, which would make the next update, and any editor, fail.
chmod u+w "${{dest}}"
echo "simulink_codegen_facts_update: wrote {dest}"
"""

def _posix_script(facts_rlocation, dest, label):
    return _POSIX_TEMPLATE.format(
        facts_rlocation = facts_rlocation,
        dest = dest,
        label = label,
    )

# Windows `.cmd`. There is no runfiles.bash here and the runfiles TREE is not
# materialized — only a MANIFEST mapping rlocation -> real path — so the script parses
# the manifest itself. DELAYED EXPANSION IS DELIBERATELY NOT ENABLED; SRC is set inside
# the for-loop and read on later lines, which is safe without it.
#
# NOTE: no `(` or `)` in echoed text inside an if-block — a literal `)` closes the block
# early, so what follows would run unconditionally. Emitted with CRLF for cmd.exe.
_WINDOWS_TEMPLATE = "\r\n".join([
    "@echo off",
    "setlocal",
    "rem Arguments after `--` reach this script, not Bazel, so a Bazel option put there",
    "rem would be silently ignored.",
    "if \"%~1\"==\"\" goto :no_args",
    "echo simulink_codegen_facts_update: takes no arguments. Bazel options such as 1>&2",
    "echo --run_validations=false go before --: 1>&2",
    "echo     bazel run {label} --run_validations=false 1>&2",
    "exit /b 2",
    ":no_args",
    "rem Locate the runfiles manifest: the RUNFILES_* vars under `bazel run`, else",
    "rem the sibling of this .cmd for a direct invocation.",
    "set \"MF=\"",
    "if defined RUNFILES_MANIFEST_FILE if exist \"%RUNFILES_MANIFEST_FILE%\" set \"MF=%RUNFILES_MANIFEST_FILE%\"",
    "if not defined MF if defined RUNFILES_DIR if exist \"%RUNFILES_DIR%\\MANIFEST\" set \"MF=%RUNFILES_DIR%\\MANIFEST\"",
    "if not defined MF if exist \"%~f0.runfiles\\MANIFEST\" set \"MF=%~f0.runfiles\\MANIFEST\"",
    "if not defined MF if exist \"%~f0.runfiles_manifest\" set \"MF=%~f0.runfiles_manifest\"",
    "if not defined MF (",
    "  echo simulink_codegen_facts_update: runfiles manifest not found via RUNFILES_MANIFEST_FILE, RUNFILES_DIR, or next to %~f0 1>&2",
    "  exit /b 1",
    ")",
    "set \"SRC=\"",
    "for /f \"usebackq tokens=1,* delims= \" %%A in (\"%MF%\") do (",
    "  if \"%%A\"==\"{facts_manifest_key}\" set \"SRC=%%B\"",
    ")",
    "if not defined SRC (",
    "  echo simulink_codegen_facts_update: generated facts not found in runfiles: {facts_rlocation} 1>&2",
    "  exit /b 1",
    ")",
    "rem Set by `bazel run` and by nothing else. Its absence means this script was",
    "rem invoked directly, where there is no source tree to write to.",
    "if not defined BUILD_WORKSPACE_DIRECTORY (",
    "  echo simulink_codegen_facts_update: BUILD_WORKSPACE_DIRECTORY is not set. 1>&2",
    "  echo This target writes into your source tree, which only 'bazel run' can do: 1>&2",
    "  echo     bazel run {label} 1>&2",
    "  exit /b 1",
    ")",
    "set \"DEST=%BUILD_WORKSPACE_DIRECTORY%\\{dest_win}\"",
    "rem Both of these arrive with FORWARD slashes - the runfiles manifest writes",
    "rem them that way, and so does bazel for BUILD_WORKSPACE_DIRECTORY. `copy` reads",
    "rem a forward slash as the start of a command switch, so it must see neither.",
    "set \"SRC=%SRC:/=\\%\"",
    "set \"DEST=%DEST:/=\\%\"",
    "{mkdir_lines}",
    "copy /y \"%SRC%\" \"%DEST%\" >nul",
    "if errorlevel 1 (",
    "  echo simulink_codegen_facts_update: could not write %DEST% 1>&2",
    "  exit /b 1",
    ")",
    "rem Everything under bazel-bin is read-only and `copy` carries that attribute to a",
    "rem destination it creates, which would make the next update, and any editor, fail.",
    "attrib -r \"%DEST%\" >nul",
    "echo simulink_codegen_facts_update: wrote {dest}",
    "exit /b 0",
    "",
])

def _windows_script(facts_rlocation, dest, label):
    # The parent is normally the package directory, which exists already; created
    # anyway so an `out` naming a subdirectory works.
    parent = dest.rsplit("/", 1)[0] if "/" in dest else ""
    if parent:
        mkdir_lines = "\r\n".join([
            "set \"DESTDIR=%BUILD_WORKSPACE_DIRECTORY%\\" + parent.replace("/", "\\") + "\"",
            "set \"DESTDIR=%DESTDIR:/=\\%\"",
            "if not exist \"%DESTDIR%\" md \"%DESTDIR%\"",
        ])
    else:
        mkdir_lines = "rem destination is at the workspace root; no directory to create"
    return _WINDOWS_TEMPLATE.replace(
        "{facts_manifest_key}",
        manifest_key(facts_rlocation),
    ).replace(
        "{facts_rlocation}",
        facts_rlocation,
    ).replace(
        "{dest_win}",
        dest.replace("/", "\\"),
    ).replace(
        "{mkdir_lines}",
        mkdir_lines,
    ).replace(
        "{label}",
        label,
    ).replace(
        "{dest}",
        dest,
    )

simulink_codegen_facts_update = rule(
    implementation = _simulink_codegen_facts_update_impl,
    executable = True,
    attrs = {
        "codegen": attr.label(
            mandatory = True,
            providers = [SimulinkCodegenInfo],
            doc = "The `simulink_codegen` target whose generated `<name>_facts.bzl` " +
                  "is copied into the source tree.",
        ),
        "out": attr.string(
            doc = "Destination, relative to this target's package. Defaults to the " +
                  "generated file's own name — `<codegen name>_facts.bzl`, or " +
                  "whatever that target's `facts_name` calls it. Must end in " +
                  "`.bzl`, since a BUILD file has to be able to `load()` it.",
        ),
        "_exec_os": attr.label(
            default = "//matlab/rules/internal:exec_os",
            allow_single_file = True,
            cfg = "exec",
            doc = "Marker whose extension names the exec platform's OS, so the " +
                  "emitted script is a `.cmd` or a `.sh` as required. See " +
                  "//matlab/rules/internal:BUILD.bazel.",
        ),
        "_runfiles_lib": attr.label(
            default = "@bazel_tools//tools/bash/runfiles",
            doc = "The runfiles.bash library the POSIX script sources to resolve " +
                  "the generated file through the runfiles manifest.",
        ),
    },
    doc = "Copy a simulink_codegen target's generated facts `.bzl` into the source " +
          "tree, so a BUILD file can `load()` the file list while Bazel analyses " +
          "the build. Run it with `bazel run`, review the diff, commit the result.",
)
