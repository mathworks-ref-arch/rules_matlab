# Copyright 2026 The MathWorks, Inc.

"""Unit tests for the `facts_name` attribute's default and its screen.

The value names a file in the user's own source tree and is interpolated into the
drift gate's and the update target's `sh` and `.cmd` scripts, so anything either shell
would interpret has to be refused rather than mis-copied.

The rule's `fail()` is not reachable from a unit test, which is why the reason is returned
rather than raised — see `internal/facts_name.bzl`.
"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(
    "//matlab/rules/internal:facts_name.bzl",
    "facts_file_name",
    "facts_name_problem",
)

def _default_is_the_target_name(ctx):
    env = unittest.begin(ctx)

    # Unset must reproduce today's name exactly: every committed facts file in the repo
    # depends on it.
    asserts.equals(env, "counter_code_facts.bzl", facts_file_name(None, "counter_code"))
    asserts.equals(env, "counter_code_facts.bzl", facts_file_name("", "counter_code"))

    asserts.equals(env, "my_facts.bzl", facts_file_name("my_facts.bzl", "counter_code"))
    return unittest.end(env)

default_is_the_target_name_test = unittest.make(_default_is_the_target_name)

def _accepts_plain_names(ctx):
    env = unittest.begin(ctx)
    for facts_name in [
        "counter_code_facts.bzl",
        "controller_mode1.bzl",
        "a.bzl",
        "mode-1_facts.bzl",
        "facts.v2.bzl",
        "UPPER_Facts.bzl",
        # A folder beside the BUILD file, for models kept in subfolders of one package.
        "models/a/a_code_facts.bzl",
        "sub/facts.bzl",
        "a-b/c.d/e.bzl",
        # Shares the target's name as a prefix, but is not inside its folder.
        "counter_code_v2/facts.bzl",
    ]:
        asserts.equals(
            env,
            None,
            facts_name_problem(facts_name, "counter_code"),
            "%r is a plain .bzl path and must be accepted" % facts_name,
        )
    return unittest.end(env)

accepts_plain_names_test = unittest.make(_accepts_plain_names)

def _rejects_and_says_why(ctx):
    env = unittest.begin(ctx)

    asserts.equals(env, "is empty", facts_name_problem("", "counter_code"))

    for facts_name in ["facts", "facts.bzl.txt", "facts.BZL", "sub/"]:
        problem = facts_name_problem(facts_name, "counter_code")
        asserts.true(env, problem != None, "%r must be rejected" % facts_name)
        asserts.true(
            env,
            "load()" in problem,
            "the reason for %r must say why the suffix matters: %r" % (facts_name, problem),
        )

    # A folder must stay inside the package, and out of the target's own output folder.
    for facts_name, reason in [
        ("../facts.bzl", "dot"),
        ("sub/../facts.bzl", "dot"),
        ("./facts.bzl", "dot"),
        (".hidden/facts.bzl", "dot"),
        ("/abs/facts.bzl", "empty"),
        ("sub//facts.bzl", "empty"),
        ("counter_code/facts.bzl", "generated code"),
    ]:
        problem = facts_name_problem(facts_name, "counter_code")
        asserts.true(env, problem != None, "%r must be rejected" % facts_name)
        asserts.true(
            env,
            reason in problem,
            "the reason for %r must mention %r: %r" % (facts_name, reason, problem),
        )

    # Shell metacharacters, glob metacharacters, quotes, spaces, backslashes and
    # non-ASCII all fail the same whitelist.
    for facts_name in [
        "sub\\facts.bzl",
        "my facts.bzl",
        "my'facts.bzl",
        "my\"facts.bzl",
        "my$facts.bzl",
        "my*facts.bzl",
        "my?facts.bzl",
        "my[1]facts.bzl",
        "my;facts.bzl",
        "my%facts.bzl",
        "ampère.bzl",
    ]:
        problem = facts_name_problem(facts_name, "counter_code")
        asserts.true(env, problem != None, "%r must be rejected" % facts_name)
        asserts.true(
            env,
            "letters, digits" in problem,
            "the reason for %r must name the allowed set: %r" % (facts_name, problem),
        )

    # A leading dot leaves no stem, and `.bzl` alone is not a usable module name.
    for facts_name in [".bzl", ".hidden.bzl", "sub/.bzl"]:
        asserts.true(
            env,
            facts_name_problem(facts_name, "counter_code") != None,
            "%r must be rejected" % facts_name,
        )
    return unittest.end(env)

rejects_and_says_why_test = unittest.make(_rejects_and_says_why)

def facts_name_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        default_is_the_target_name_test,
        accepts_plain_names_test,
        rejects_and_says_why_test,
    )
