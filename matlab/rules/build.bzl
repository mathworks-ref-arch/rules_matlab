# Copyright 2026 The MathWorks, Inc.

"""matlab_build — run an arbitrary MATLAB statement as a hermetic build action.

`matlab_build` is the generic sibling of `simulink_codegen`: the same cached, hermetic
`bazel build` ACTION seam (`internal/action.bzl`, `use_default_shell_env = False`), but
the statement is yours and the outputs are whatever you declare. It is the
statement-driven `bazel build` verb, complementing `matlab_run` (`bazel run`) and
`matlab_test` (`bazel test`).

Outputs (at least one is required):
  * `outs` — explicit, genrule-style predeclared files. Each is label-
    addressable (`//pkg:out.mat`) and referenced in the statement via
    `$(location <out>)` / `$(execpath <out>)`.
  * `out_dir` — a single tree artifact (`declare_directory`) for the fan-out
    case where the statement emits an unknown-ahead-of-time set of files.
    Referenced in the statement via the literal `$(OUT_DIR)` token.

Placeholders expand at analysis time: `$(location <src>)` for a `srcs` label,
`$(location|execpath|rootpath <out>)` for an `outs` label, `$(OUT_DIR)` for the tree. A
`$(` left unexpanded fails the build rather than reaching MATLAB.

DETERMINISM CAVEAT: like any cached action, a `matlab_build` result is reused until a
declared input changes. Keep the statement deterministic — no wall-clock or hostname
banners baked into outputs — so what a later target reads is a function of the inputs.
"""

load("//matlab/rules/internal:action.bzl", "run_matlab_action")
load("//matlab/rules/internal:cfg.bzl", "pin_compilation_mode")
load("//matlab/rules/internal:launcher.bzl", "EXEC_OS_ATTR")
load("//matlab/rules/internal:location.bzl", "expand_location_for_matlab")

def _expand_outs(ctx, statement):
    """Expand `$(location|execpath|rootpath <out>)` against this rule's predeclared outs.

    `ctx.expand_location` cannot see a rule's predeclared outputs — they are Files, not
    Targets — so this pass zips `ctx.outputs.outs` (declaration order) with the parallel
    `ctx.attr.outs`. Accepted spellings per output: the canonical label, `:name`, the bare
    name, and `//pkg:name`. `location`/`execpath` map to the execroot path, `rootpath` to
    the runfiles-relative `short_path`.
    """
    for label, file in zip(ctx.attr.outs, ctx.outputs.outs):
        spellings = [
            str(label),  # canonical @repo//pkg:name
            ":" + label.name,
            label.name,
            "//" + label.package + ":" + label.name,
        ]
        for spelling in spellings:
            statement = statement.replace("$(location %s)" % spelling, file.path)
            statement = statement.replace("$(execpath %s)" % spelling, file.path)
            statement = statement.replace("$(rootpath %s)" % spelling, file.short_path)
    return statement

def _expand_statement(ctx, tree):
    """Expand placeholders in `statement` in three disjoint passes."""

    # 1. srcs — real Targets, so native expand_location resolves $(location <src>) and
    #    FAILS on an unknown label. Without its shell quoting: MATLAB reads this.
    statement = expand_location_for_matlab(ctx, ctx.attr.statement, ctx.attr.srcs)

    # 2. outs — this rule's own predeclared outputs (manual; see _expand_outs).
    statement = _expand_outs(ctx, statement)

    # 3. out_dir — the single tree artifact, referenced by a literal token.
    if tree != None:
        statement = statement.replace("$(OUT_DIR)", tree.path)

    # An unexpanded `$(` is almost always a typo'd label or token, which would otherwise
    # surface as an opaque MATLAB syntax error at run time.
    if "$(" in statement:
        fail("matlab_build: unresolved placeholder in `statement` after " +
             "expansion — check that every $(location ...) names a declared " +
             "`srcs`/`outs` label and that a tree token is exactly $(OUT_DIR):\n" +
             "  " + statement)
    return statement

def _matlab_build_impl(ctx):
    toolchain = ctx.toolchains["//matlab:toolchain_type"].matlabinfo

    if not ctx.outputs.outs and not ctx.attr.out_dir:
        fail("matlab_build: declare at least one output — `outs` (explicit " +
             "files) and/or `out_dir` (a tree-artifact directory).")

    tree = None
    if ctx.attr.out_dir:
        tree = ctx.actions.declare_directory(ctx.attr.out_dir)

    statement = _expand_statement(ctx, tree)

    outputs = list(ctx.outputs.outs)
    if tree != None:
        outputs.append(tree)

    run_matlab_action(
        ctx,
        toolchain = toolchain,
        statement = statement,
        direct_inputs = ctx.files.srcs,
        outputs = outputs,
        mnemonic = "MatlabBuild",
        progress_message = "Running MATLAB build for %s" % ctx.label,
    )

    return [DefaultInfo(files = depset(outputs))]

matlab_build = rule(
    implementation = _matlab_build_impl,
    attrs = dict(
        EXEC_OS_ATTR,
        statement = attr.string(
            mandatory = True,
            doc = "MATLAB statement to run. Reference inputs with " +
                  "$(location <src>), explicit outputs with $(location <out>), " +
                  "and the out_dir tree artifact with the literal $(OUT_DIR).",
        ),
        srcs = attr.label_list(
            allow_files = True,
            doc = "Input files staged as action inputs and resolvable in the " +
                  "statement via $(location ...).",
        ),
        outs = attr.output_list(
            doc = "Explicit predeclared output files, genrule-style. Each is " +
                  "label-addressable and referenced via $(location <out>).",
        ),
        out_dir = attr.string(
            doc = "Name of a single tree-artifact directory the action fills " +
                  "with an unknown-ahead-of-time set of files. Referenced in " +
                  "the statement via the literal $(OUT_DIR) token.",
        ),
    ),
    # As in simulink_codegen: a MATLAB statement cannot observe `-c`, so its action key
    # must not move with it.
    cfg = pin_compilation_mode,
    toolchains = ["//matlab:toolchain_type"],
    doc = "Run an arbitrary MATLAB statement as a hermetic, cached build " +
          "action producing declared outputs (the generic sibling of " +
          "simulink_codegen).",
)
