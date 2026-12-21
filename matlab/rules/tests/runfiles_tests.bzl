# Copyright 2026 The MathWorks, Inc.

"""Unit tests for `manifest_key`, the MANIFEST spelling the `.cmd` wrappers compare against.

Bazel escapes a runfiles path holding a space, so a wrapper comparing the raw path never
finds a model, launcher or tool whose path has one.
"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//matlab/rules/internal:runfiles.bzl", "manifest_key")

def _plain_paths_are_unchanged(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, "_main/pkg/model.slx", manifest_key("_main/pkg/model.slx"))
    asserts.equals(env, "rules_matlab+/matlab/x.m", manifest_key("rules_matlab+/matlab/x.m"))
    return unittest.end(env)

plain_paths_are_unchanged_test = unittest.make(_plain_paths_are_unchanged)

def _escapes_what_bazel_escapes(ctx):
    env = unittest.begin(ctx)

    # The spelling Bazel 8 writes, as read back from a real MANIFEST.
    asserts.equals(
        env,
        "_main/tmp/my\\stest.mldatx",
        manifest_key("_main/tmp/my test.mldatx"),
    )
    asserts.equals(
        env,
        "_main/Test\\sFiles/a\\sb.slx",
        manifest_key("_main/Test Files/a b.slx"),
    )

    # Backslash first, so the `\` of an inserted `\s` is not escaped again.
    asserts.equals(env, "_main/a\\bb\\sc", manifest_key("_main/a\\b c"))
    asserts.equals(env, "_main/a\\nb", manifest_key("_main/a\nb"))
    return unittest.end(env)

escapes_what_bazel_escapes_test = unittest.make(_escapes_what_bazel_escapes)

def runfiles_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        plain_paths_are_unchanged_test,
        escapes_what_bazel_escapes_test,
    )
