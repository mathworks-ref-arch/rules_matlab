# Copyright 2026 The MathWorks, Inc.

"""Name, path and attribute checks for `matlab_deps`, separated so they can be tested.

Small functions, none of which touches Bazel state. The first three guard a value that
leaves Starlark and is interpreted by something else — two shells and a `.bzl` file the
user will `load()` — where a mistake is silent in a way an analysis error is not:

  * a shell metacharacter in a path means the tool writes somewhere nobody asked for,
    in the user's own source tree;
  * an unusable symbol produces a generated file that parses as nothing, and the error
    surfaces in the BUILD file that loads it rather than in the target that wrote it.

`code_target_problem` refuses a `code_target` the run would ignore.

`fail()` stays in the rule; these return the reason instead, which is what makes them
assertable from a unit test.
"""

# Characters rejected in an interpolated path. Anything either `sh` or `cmd.exe` would
# treat as syntax is refused rather than escaped: the value is a file path under the
# user's workspace, so refusing an exotic one costs nothing and mis-quoting writes to
# the wrong place.
#
# A SPACE IS NOT ON IT. Both wrappers carry the statement inside double quotes, where a
# space is literal, and the rules that consume the generated list accept such a path, so
# refusing it here would block the step that prepares their `srcs`.
UNSAFE_CHARS = "'\"`$&|;<>^*?()[]{}%!\\\t\n"

def shell_unsafe_char(value):
    """The first character of `value` a shell would interpret, or `None`.

    Args:
      value: the path to check.

    Returns:
      The offending character, or `None` if every character is safe.
    """
    for c in UNSAFE_CHARS.elems():
        if c in value:
            return c
    return None

def symbol_problem(symbol):
    """Why `symbol` is unusable as a Starlark name, or `None` if it is fine.

    Args:
      symbol: the candidate list name the generated file will assign.

    Returns:
      A phrase completing "symbol %r ...", or `None`.
    """
    if not symbol:
        return "is empty"
    for c in symbol.elems():
        if not (c.isalnum() or c == "_"):
            return "contains %r, which cannot appear in a Starlark name" % c
    if symbol[0].isdigit():
        return "starts with a digit"
    return None

def default_symbol(target_name):
    """The list name a target gets when `symbol` is not set.

    Args:
      target_name: the `matlab_deps` target's name.

    Returns:
      The upper-cased name, e.g. `model_b_deps` -> `MODEL_B_DEPS`.

    Upper-casing only, and deliberately NOT sanitizing: a target name that upper-cases
    into something Starlark cannot use is reported by `symbol_problem` and named in the
    error, where silently rewriting it would leave the user looking for a symbol the
    file does not define.
    """
    return target_name.upper()

# The `slbuild` targets `code_target` names, as on `simulink_codegen`.
CODE_TARGETS = ["top_model", "model_reference"]

def code_target_problem(mode, depth, code_target):
    """Why `code_target` cannot apply to this target, or `None` if it can.

    Args:
      mode: the target's mode, `model`, `test` or `advisor`.
      depth: the rung the target runs to.
      code_target: the attribute's value; empty when unset.

    Returns:
      A phrase completing "code_target = %r ...", or `None`.

    Refused rather than ignored, like `setup`: only the codegen rung of a `model` target
    runs `slbuild`.
    """
    if not code_target:
        return None
    if code_target not in CODE_TARGETS:
        return ("is not a code target. Use \"top_model\" (the default) or " +
                "\"model_reference\", as on `simulink_codegen`.")
    if mode != "model":
        return ("belongs to `model` mode, the only one that generates code. " +
                "This target is in `%s` mode." % mode)
    if depth != "codegen":
        return ("does nothing at depth = %r: only depth = \"codegen\" runs " +
                "`slbuild`. Remove code_target, or set depth = \"codegen\".") % depth
    return None
