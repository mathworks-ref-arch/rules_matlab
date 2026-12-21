# Copyright 2026 The MathWorks, Inc.

"""The `setup` attribute: MATLAB a target runs before it loads its model.

The value is MATLAB source, so the rule writes it to a `.m` and passes the runner a path
rather than splicing it into the statement the launcher runs. The runner evaluates it in
the base workspace, which is where Simulink resolves a variant control.

`setup_attr()` serves the rules that stage their inputs into an action —
`simulink_codegen`, `simulink_build`, `simulink_test` — and differ only in which
attribute `$(location ...)` resolves against. `DEPS_SETUP_ATTR` is separate because
`matlab_deps` promises different things: no `$(location ...)`, `model` mode only, and a
working copy rather than a sandbox.

`fail()` stays in the rule; `setup_problem` returns the reason instead, so it can be
unit tested.
"""

load("//matlab/rules/internal:location.bzl", "expand_location_for_matlab")

def setup_attr(files_attr):
    """The `setup` attribute for a rule that stages its inputs into an action.

    Args:
      files_attr: the name of the attribute `$(location ...)` resolves against, and the
        one the doc tells the reader to declare files in — `srcs` or `data`.

    Returns:
      A one-entry attribute dict.
    """
    return {
        "setup": attr.string(
            doc = ("MATLAB to run before the model loads, for state the model file " +
                   "cannot hold — typically the variant control a variant subsystem " +
                   "selects on.\n\n" +
                   "    setup = \"assignin('base', 'ctrlMode', 2)\"\n\n" +
                   "It runs after `project` opens and before the model loads, in the " +
                   "base workspace. Multiple statements and multiple lines are both " +
                   "fine.\n\n" +
                   "Bind something Simulink reads: `assignin('base', ...)` or a data " +
                   "dictionary assign. A bare assignment inside a function you call " +
                   "binds a name nothing reads, and the build then proceeds against " +
                   "the default variant without failing.\n\n" +
                   "Declare what it reaches in `{files}`. A `.m` beside the model is " +
                   "already on the MATLAB path and can be called by name; " +
                   "`$(location ...)` resolves against `{files}` and is what a data " +
                   "file argument needs:\n\n" +
                   "    setup = \"set_variants('model_a', 'highspeed', 400); \" +\n" +
                   "            \"set_calibration('$(location :cal_highspeed.mat)')\"" +
                   "\n\n" +
                   "It applies to this target's model only — a referenced model is " +
                   "handled by its own target, under its own `setup`. Do not " +
                   "`select()` it: two variants of one model are two targets.").format(
                files = files_attr,
            ),
        ),
    }

DEPS_SETUP_ATTR = {
    "setup": attr.string(
        doc = "MATLAB to run before anything reads the model, for state the model " +
              "file cannot hold — typically the variant control a variant " +
              "subsystem selects on. Without it a variant model cannot be analysed " +
              "at all: the compile rungs fail on the unbound control.\n\n" +
              "    setup = \"assignin('base', 'ctrlMode', 2)\"\n\n" +
              "It runs once, after `project` opens and before the first rung, in the " +
              "base workspace. Bind something Simulink reads — " +
              "`assignin('base', ...)` or a data dictionary assign.\n\n" +
              "`kind = \"model\"` only, and not at `depth = \"static\"`: static " +
              "analysis reports the files behind every variant, so nothing a setup " +
              "binds could change that list. Both are refused rather than ignored.\n\n" +
              "THIS RULE RUNS IN YOUR WORKING COPY, not a sandbox, and the current " +
              "directory changes once a rung starts. Call functions by a name on the " +
              "MATLAB path, or use absolute paths. `$(location ...)` is not expanded " +
              "here — this rule declares no `srcs`.",
    ),
}

def setup_script(ctx, files_attr = None, runfiles_relative = False):
    """The `.m` holding this target's `setup`, or `None` when it declares none.

    Args:
      ctx: the rule context. The rule must carry a `setup` attribute.
      files_attr: the name of the attribute `$(location ...)` resolves against, or
        `None` for a rule that does not expand it.
      runfiles_relative: expand `$(location ...)` as `$(rlocationpath ...)`, for a test,
        which runs from its runfiles root where an execroot path does not resolve.

    Returns:
      The generated `File`, or `None`.
    """
    setup = ctx.attr.setup.strip()
    if not setup:
        return None

    if files_attr:
        # expand_location resolves `$(location ...)` against real Targets and fails on a
        # label this target does not declare. Without its shell quoting: MATLAB reads this.
        setup = expand_location_for_matlab(
            ctx,
            setup,
            getattr(ctx.attr, files_attr),
            {"location": "rlocationpath"} if runfiles_relative else {},
        )

    problem = setup_problem(setup, files_attr = files_attr)
    if problem:
        fail("%s: `setup` %s. It reads:\n\n%s\n" % (str(ctx.label), problem, setup))

    # A fixed script name in a directory named after the target. Only this target's
    # setup folder reaches the MATLAB path, so the name cannot collide, and a fixed one
    # stays callable from a target whose name is not a legal MATLAB identifier.
    script = ctx.actions.declare_file("{}_setup/bazel_setup.m".format(ctx.label.name))
    ctx.actions.write(
        output = script,
        content = setup_script_content(
            setup,
            "//{}:{}".format(ctx.label.package, ctx.label.name),
        ),
    )
    return script

def setup_problem(setup, files_attr = "srcs"):
    """Why `setup` cannot be written to a script file, or `None` if it is fine.

    Args:
      setup: the attribute's value, already location-expanded and known non-blank.
      files_attr: the attribute `$(location ...)` resolves against, named in the
        message. `None` for a rule that does not expand it — `matlab_deps`.

    Returns:
      A phrase completing "`setup` ...", or `None`.
    """
    if "$(" in setup:
        if files_attr:
            return ("has an unexpanded $( — check that every $(location ...) names a " +
                    "label declared in this target's `%s`" % files_attr)
        return ("contains $(, which this rule does not expand — it declares no " +
                "`srcs`, so write the path as it appears in your source tree")

    if _starts_with_function_keyword(_first_code_line(setup)):
        return ("is a function file, so its assignments would land in that " +
                "function's own workspace instead of where Simulink looks. Drop the " +
                "`function` line, or keep the function in a declared file and call it " +
                "from here")

    return None

def setup_script_content(setup, label):
    """The bytes of the `.m` the rule writes for `setup`.

    Line endings are normalized to `\\n`, so a CRLF working tree and an LF one write the
    same bytes for the same attribute.

    Args:
      setup: the location-expanded attribute value.
      label: the target's label, named in the generated header.

    Returns:
      The file content.
    """
    body = setup.replace("\r\n", "\n").replace("\r", "\n")
    return "\n".join([
        "% Generated by rules_matlab from the `setup` attribute of",
        "% " + label + ". Do not edit.",
        "%",
        "% A script, with no `function` line, so its assignments reach the base workspace.",
        body.strip(),
        "",
    ])

def _starts_with_function_keyword(line):
    """Whether `line` opens with the `function` keyword, not a call that starts with it.

    `functionThatSetsVariants()` is a call; `function out = f()` is a function file.
    """
    if not line.startswith("function"):
        return False
    rest = line[len("function"):]
    if not rest:
        return True
    return not (rest[0].isalnum() or rest[0] == "_")

def _first_code_line(setup):
    """The first line that is neither blank nor a whole-line `%` comment, stripped.

    Returns `""` when there is none. A `%{ %}` block comment is not understood, so a
    `function` line inside one is refused — an analysis error rather than a wrong build.
    """
    for line in setup.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        stripped = line.strip()
        if stripped and not stripped.startswith("%"):
            return stripped
    return ""
