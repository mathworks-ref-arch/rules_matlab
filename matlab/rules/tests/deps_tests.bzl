# Copyright 2026 The MathWorks, Inc.

"""Unit tests for `matlab_deps`'s name and path guards and its `code_target` check.

Everything asserted here protects a value that LEAVES Starlark: the symbol is written into
a generated `.bzl` a user will `load()`, and the paths are interpolated into an `sh`
script and a `cmd.exe` script. Neither failure mode is loud — a bad symbol reports its
error from the BUILD file that loads it, and a metacharacter in a path makes a tool that
writes into the source tree write somewhere else in it.

The rule's `fail()` calls are not reachable from a unit test, which is why the reasons are
returned rather than raised — see `internal/deps_names.bzl`.
"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(
    "//matlab/rules/internal:deps_names.bzl",
    "CODE_TARGETS",
    "UNSAFE_CHARS",
    "code_target_problem",
    "default_symbol",
    "shell_unsafe_char",
    "symbol_problem",
)

def _symbol_accepts_what_starlark_accepts(ctx):
    env = unittest.begin(ctx)
    for symbol in ["MODEL_B_DEPS", "A", "_PRIVATE", "M1", "x", "A_1_B"]:
        asserts.equals(
            env,
            None,
            symbol_problem(symbol),
            "%r is a usable Starlark name and must be accepted" % symbol,
        )
    return unittest.end(env)

symbol_accepts_what_starlark_accepts_test = unittest.make(_symbol_accepts_what_starlark_accepts)

def _symbol_rejects_and_says_why(ctx):
    env = unittest.begin(ctx)

    asserts.equals(env, "is empty", symbol_problem(""))

    # A leading digit is the ordering trap: it is alphanumeric, so a character loop alone
    # lets it through and the file fails to parse in the BUILD file that loads it.
    asserts.equals(env, "starts with a digit", symbol_problem("2FAST"))

    # The forms a target name plausibly takes. A dot and a dash are the ones that actually
    # happen, both being legal in a Bazel target name.
    for symbol in ["MODEL.B", "MODEL-B", "MODEL B", "MODEL:B", "MODEL/B", "MODEL$B"]:
        problem = symbol_problem(symbol)
        asserts.true(env, problem != None, "%r must be rejected" % symbol)
        asserts.true(
            env,
            "cannot appear in a Starlark name" in problem,
            "the reason for %r must name the offending character: %r" % (symbol, problem),
        )
    return unittest.end(env)

symbol_rejects_and_says_why_test = unittest.make(_symbol_rejects_and_says_why)

def _default_symbol_is_the_upper_cased_name(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, "MODEL_B_DEPS", default_symbol("model_b_deps"))
    asserts.equals(env, "MODEL_B_DEPS", default_symbol("MODEL_B_DEPS"))

    # Upper-casing does not sanitize, so a target name Bazel allows but Starlark does not
    # must reach `symbol_problem` and be reported rather than quietly rewritten.
    for name in ["model.b_deps", "model-b-deps", "2fast_deps"]:
        asserts.true(
            env,
            symbol_problem(default_symbol(name)) != None,
            "target name %r upper-cases into an unusable symbol and must be reported" % name,
        )
    return unittest.end(env)

default_symbol_is_the_upper_cased_name_test = unittest.make(_default_symbol_is_the_upper_cased_name)

def _shell_guard_passes_ordinary_paths(ctx):
    env = unittest.begin(ctx)
    for path in [
        "codegen/modelref/model_b.slx",
        "model_b_deps.bzl",
        "a/b-c/d_e.2/f.slx",
        "codegen/modelref/model_b_deps.bzl",

        # The `project` path is screened by the same guard as `model` and `out`, but has
        # its own row because a `.prj` sits at a project's ROOT — a short path in a
        # directory named after the product, not the model.
        "codegen/ProcessAdvisor/ProcessAdvisorExample.prj",

        # The `test` subject, same guard again. The deepest shape of the four and the one
        # most likely to be typed by hand: a `.mldatx` lives with the test cases, folders
        # away from the model it tests.
        "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/test_cases/" +
        "OuterLoop_Control_REQ_Based_Test.mldatx",
    ]:
        asserts.equals(
            env,
            None,
            shell_unsafe_char(path),
            "%r is an ordinary Bazel path and must be accepted" % path,
        )
    return unittest.end(env)

shell_guard_passes_ordinary_paths_test = unittest.make(_shell_guard_passes_ordinary_paths)

def _shell_guard_catches_every_listed_character(ctx):
    env = unittest.begin(ctx)

    # Every listed character, in a path shape, so the list cannot rot into something the
    # loop no longer looks at.
    for c in UNSAFE_CHARS.elems():
        found = shell_unsafe_char("codegen/a%sb/model.slx" % c)
        asserts.equals(
            env,
            c,
            found,
            "%r is listed as unsafe but was not reported (got %r)" % (c, found),
        )

    # The ones with a concrete consequence: `$` and a backtick substitute in `sh`; `%`
    # substitutes in `cmd.exe`; `!` would substitute in `cmd.exe` if delayed expansion
    # were ever switched on.
    for path in [
        "codegen/$HOME/model.slx",
        "codegen/`id`/model.slx",
        "codegen/%RANDOM%/model.slx",
        "codegen/a!b/model.slx",
        "codegen/a&b/model.slx",
    ]:
        asserts.true(
            env,
            shell_unsafe_char(path) != None,
            "%r reaches two shells and must be refused" % path,
        )
    return unittest.end(env)

shell_guard_catches_every_listed_character_test = unittest.make(_shell_guard_catches_every_listed_character)

def _shell_guard_covers_both_shells(ctx):
    env = unittest.begin(ctx)

    # A contract on the LIST rather than the function: the same value is interpolated into
    # an `sh` script and into a `.cmd`, so a character that is syntax in either has to be
    # on it, and dropping one is silent on the other platform.
    for c in ["\t", "'", "\"", "`", "$", "&", "|", ";", "<", ">", "^", "%", "!", "\\", "*", "?", "(", ")"]:
        asserts.true(
            env,
            c in UNSAFE_CHARS,
            "%r is shell syntax and must stay in UNSAFE_CHARS" % c,
        )

    # And the converse: what ordinary Bazel paths are made of must NOT be on it. That
    # includes a space, which every rule consuming the generated list accepts.
    for c in ["/", "-", "_", ".", " "]:
        asserts.true(
            env,
            c not in UNSAFE_CHARS,
            "%r appears in ordinary Bazel paths and must not be refused" % c,
        )
    return unittest.end(env)

shell_guard_covers_both_shells_test = unittest.make(_shell_guard_covers_both_shells)

def _code_target_applies_only_to_model_codegen(ctx):
    env = unittest.begin(ctx)

    # Unset is valid everywhere: it is what every existing target has.
    for mode, depth in [("model", "static"), ("test", "run"), ("advisor", "run")]:
        asserts.equals(env, None, code_target_problem(mode, depth, ""))

    for code_target in CODE_TARGETS:
        asserts.equals(env, None, code_target_problem("model", "codegen", code_target))

    # Refused, not ignored: each case names what is wrong.
    for mode, depth, code_target, expected in [
        ("model", "codegen", "reference", "is not a code target"),
        ("test", "run", "model_reference", "the only one that generates code"),
        ("model", "compile", "model_reference", "only depth = \"codegen\""),
    ]:
        problem = code_target_problem(mode, depth, code_target)
        asserts.true(
            env,
            problem != None and expected in problem,
            "code_target = %r on a %s target at depth %r: %r" % (code_target, mode, depth, problem),
        )
    return unittest.end(env)

code_target_applies_only_to_model_codegen_test = unittest.make(_code_target_applies_only_to_model_codegen)

def deps_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        symbol_accepts_what_starlark_accepts_test,
        symbol_rejects_and_says_why_test,
        default_symbol_is_the_upper_cased_name_test,
        shell_guard_passes_ordinary_paths_test,
        shell_guard_catches_every_listed_character_test,
        shell_guard_covers_both_shells_test,
        code_target_applies_only_to_model_codegen_test,
    )
