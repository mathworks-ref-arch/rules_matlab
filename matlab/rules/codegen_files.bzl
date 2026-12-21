# Copyright 2026 The MathWorks, Inc.

"""simulink_codegen_files — name individual files inside a simulink_codegen tree.

`simulink_codegen` captures the code generation folder as a **tree artifact**, whose
contents Bazel cannot enumerate during loading or analysis: a `glob()` over it matches
nothing and a label pointing into it does not resolve. `cc_library(srcs = ...)` needs
`File`s at analysis time, so the file list crosses that boundary in a committed `.bzl`.

Given that list, `simulink_codegen_files` declares one ordinary output file per entry and
copies it out of the tree, so the files become labels any rule can consume:

    load(":controller_code_facts.bzl", "FACTS")

    simulink_codegen_files(
        name = "controller_srcs",
        codegen = ":controller_code",
        paths = codegen_srcs(FACTS),
    )

    simulink_codegen_files(
        name = "controller_hdrs",
        codegen = ":controller_code",
        paths = codegen_hdrs(FACTS),
    )

    cc_library(
        name = "controller",
        srcs = [":controller_srcs"],
        hdrs = [":controller_hdrs"],
        defines = codegen_defines(FACTS),
        includes = codegen_includes(FACTS, prefix = "controller_hdrs/"),
    )

Two instantiations, one per role, because `cc_library` distinguishes sources from public
headers and this rule does not — it copies what it is told to copy. The two path lists
are disjoint, so no file is copied twice.

**You normally do not write them.** Hand the loaded `FACTS` to `simulink_codegen`
instead — `simulink_codegen(name = "controller_code", facts = FACTS, ...)` — and the
macro declares the same instantiations as `:controller_code.srcs`,
`:controller_code.hdrs` and `:controller_code.main_srcs` (see `matlab/defs.bzl`). Write
them out by hand for a list no helper projects: a subset, an `.arxml`, a generated
makefile. Both forms coexist in one package, since each target roots its outputs under
its own name.

Outputs land under `<name>/` at their tree-relative paths, which is why `includes`
carries the `controller_hdrs/` prefix above, and what keeps two targets apart when two
trees contain the same tree-relative path. Extracting the same path twice **in one
package** is a duplicate-output error.

**Where the path list comes from.** The `<name>_buildinfo.json` written alongside the
tree records the dependency closure, each file's role, the preprocessor defines and the
include directories in precedence order; the committed facts `.bzl` is generated from it.
See `docs/rules.md`.

**Caching.** This action re-runs whenever the tree changes, which is whenever code
generation actually re-runs — a freshly captured slbuild folder always differs, because
MAT-file headers and Simulink's own bookkeeping carry timestamps. With a banner template
that leaves out the date and version tokens (see `docs/rules.md`) the extracted *copies*
are byte-stable across those re-runs, `_sharedutils/const_params.c` aside, so the
`cc_library` compiles behind them still hit, and a warm build restores the tree
bit-identically so this action hits too.
"""

load("//matlab/rules:codegen.bzl", "SimulinkCodegenInfo")
load("//matlab/rules/internal:stale_facts.bzl", "stale_facts_diagnostic")

# The names the `simulink_codegen` macro gives the three extraction targets it declares
# when handed a `facts` struct. Declared next to the rule that decides the output layout:
# outputs are rooted under `<name>/`, and `codegen_includes` prepends the same string.
CODEGEN_SRCS_SUFFIX = ".srcs"

CODEGEN_HDRS_SUFFIX = ".hdrs"

CODEGEN_MAIN_SRCS_SUFFIX = ".main_srcs"

# Characters that would change the MEANING of a generated `cp` / `copy` line rather than
# name a file in it. These paths come from a generated, committed `.bzl`, so a bad one is
# rejected rather than escaped. Backslash is in here because tree-relative paths use `/`
# on every platform (see build_facts.m), so a backslash means the list was hand-edited
# on Windows.
_FORBIDDEN_CHARS = [
    "\"",
    "'",
    "`",
    "$",
    "%",
    "!",
    "&",
    "|",
    "<",
    ">",
    "^",
    "*",
    "?",
    ";",
    "\\",
    "\n",
    "\r",
    "\t",
]

# The same fixed, minimal PATH the launcher installs (matlab_launcher.sh): `cp` and
# `mkdir` are not shell builtins and the action inherits no host environment. Hardcoded,
# so the action key stays stable across machines.
_POSIX_PATH = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

def _path_problem(p):
    """Why `p` is not usable as a tree-relative path, or None if it is."""
    if not p:
        return "is empty"
    if p.startswith("/"):
        return "is an absolute path"
    if len(p) > 1 and p[1] == ":":
        return "is an absolute path (a Windows drive letter)"
    for c in _FORBIDDEN_CHARS:
        if c in p:
            return "contains the character %r" % c
    for seg in p.split("/"):
        if not seg:
            return "has an empty path segment"
        if seg == "." or seg == "..":
            return "has a %r segment; paths must not climb out of the tree" % seg
    return None

def _windows_script(dirs, pairs):
    """A `.cmd` that creates the output directories and copies the files.

    `cmd.exe` reads `/` as a switch prefix, so every path is written with backslashes
    even though Bazel hands them over with forward slashes.
    """
    lines = ["@echo off", "setlocal"]
    for d in dirs:
        w = d.replace("/", "\\")
        lines.append("if not exist \"{d}\" md \"{d}\"".format(d = w))
    for src, dst in pairs:
        lines.append("copy /y \"{src}\" \"{dst}\" >nul".format(
            src = src.replace("/", "\\"),
            dst = dst.replace("/", "\\"),
        ))

        # One label rather than a message per copy: `copy` has already written its own
        # reason to stderr.
        lines.append("if errorlevel 1 goto :failed")
    lines.extend([
        "exit /b 0",
        ":failed",
        "echo Could not extract a file from the code generation tree. 1>&2",
        "exit /b 1",
        "",
    ])

    # CRLF: a `.cmd` with bare LF line endings is mis-parsed by cmd.exe.
    return "\r\n".join(lines)

def _posix_script(dirs, pairs):
    """A `/bin/sh` script that creates the output directories and copies the files."""
    lines = [
        "#!/bin/sh",
        "set -eu",
        "export PATH=\"{path}\"".format(path = _POSIX_PATH),
    ]
    for d in dirs:
        lines.append("mkdir -p '{d}'".format(d = d))
    for src, dst in pairs:
        lines.append("cp '{src}' '{dst}'".format(src = src, dst = dst))
    lines.append("")
    return "\n".join(lines)

def _simulink_codegen_files_impl(ctx):
    # A schema mismatch is carried here in `paths` rather than raised where it was found,
    # so the `.update_facts` target that fixes it stays loadable. This is where it becomes
    # an error. See internal/stale_facts.bzl.
    stale = stale_facts_diagnostic(ctx.attr.paths)
    if stale:
        fail("%s: %s." % (str(ctx.label), stale))

    gen_dir = ctx.attr.codegen[SimulinkCodegenInfo].gen_dir

    outs = []
    pairs = []
    dirs = {}  # ordered set: declaration order, no duplicates
    seen = {}
    for p in ctx.attr.paths:
        problem = _path_problem(p)
        if problem:
            fail(("%s: paths entry %r %s. Entries are relative to the root of " +
                  "%s's captured tree, with `/` separators.") %
                 (str(ctx.label), p, problem, str(ctx.attr.codegen.label)))
        if p in seen:
            fail("%s: paths lists %r twice." % (str(ctx.label), p))
        seen[p] = True

        out = ctx.actions.declare_file(ctx.label.name + "/" + p)
        outs.append(out)
        pairs.append((gen_dir.path + "/" + p, out.path))
        dirs[out.dirname] = True

    # The tree artifact is an input, so this action re-runs when anything in the
    # folder changes — including the bookkeeping that always does.
    is_windows = ctx.file._exec_os.extension == "windows"
    script = ctx.actions.declare_file(
        ctx.label.name + "_extract" + (".cmd" if is_windows else ".sh"),
    )
    ctx.actions.write(
        output = script,
        is_executable = True,
        content = _windows_script(dirs, pairs) if is_windows else _posix_script(dirs, pairs),
    )

    ctx.actions.run(
        executable = script,
        inputs = depset([gen_dir]),
        outputs = outs,
        mnemonic = "MatlabCodegenExtract",
        progress_message = "Extracting %d file(s) from %s" % (len(outs), gen_dir.short_path),
        use_default_shell_env = False,
    )

    return [DefaultInfo(files = depset(outs))]

simulink_codegen_files = rule(
    implementation = _simulink_codegen_files_impl,
    attrs = {
        "codegen": attr.label(
            mandatory = True,
            providers = [SimulinkCodegenInfo],
            doc = "The `simulink_codegen` target whose captured tree the files are " +
                  "taken from.",
        ),
        "paths": attr.string_list(
            mandatory = True,
            allow_empty = False,
            doc = "Files to extract, as paths relative to the root of the " +
                  "captured tree, with `/` separators — the same form the " +
                  "`<name>_buildinfo.json` uses for the `codegen` anchor. Normally " +
                  "loaded from the generated, committed facts `.bzl` rather than " +
                  "written by hand.",
        ),
        "_exec_os": attr.label(
            default = "//matlab/rules/internal:exec_os",
            allow_single_file = True,
            cfg = "exec",
            doc = "Marker whose extension names the exec platform's OS, so the " +
                  "copy script can be a `.cmd` or a `.sh` as required. See " +
                  "//matlab/rules/internal:BUILD.bazel.",
        ),
    },
    doc = "Copy named files out of a simulink_codegen tree artifact so they can be " +
          "used as ordinary sources and headers.",
)
