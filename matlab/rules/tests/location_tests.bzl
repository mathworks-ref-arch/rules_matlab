# Copyright 2026 The MathWorks, Inc.

"""Unit tests for `$(location ...)` expansion into MATLAB text.

`_bazel_quote` reproduces how `ctx.expand_location` quotes a path (Bazel's
`ShellEscaper`), so the tests can check that the quoting is undone exactly.
"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//matlab/rules/internal:location.bzl", "expand_single_paths", "shell_unquote")

_SAFE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%-_+:,./"

def _bazel_quote(s):
    for c in s.elems():
        if c not in _SAFE:
            return "'" + s.replace("'", "'\\''") + "'"
    return s

_PATHS = {
    "$(location :plain.mat)": "bazel-out/k8-fastbuild/bin/pkg/plain.mat",
    "$(location out file.txt)": "bazel-out/k8-fastbuild/bin/My Models/out file.txt",
    "$(execpath :t.mldatx)": "Tests (1)/t.mldatx",
    "$(rootpath :cal.mat)": "My Models/cal.mat",
    "$(location :odd)": "pkg/it's #1 & more.mat",
    "$(rlocationpath :cal.mat)": "_main/My Models/cal.mat",
}

def _expand(token):
    return _bazel_quote(_PATHS[token])

def _quoting_round_trips(ctx):
    env = unittest.begin(ctx)
    for path in _PATHS.values():
        asserts.equals(env, path, shell_unquote(_bazel_quote(path)))
    return unittest.end(env)

quoting_round_trips_test = unittest.make(_quoting_round_trips)

def _safe_paths_are_unchanged(ctx):
    env = unittest.begin(ctx)

    # What every existing target expands today must come out byte for byte the same.
    asserts.equals(
        env,
        "load('bazel-out/k8-fastbuild/bin/pkg/plain.mat')",
        expand_single_paths("load('$(location :plain.mat)')", _expand),
    )
    return unittest.end(env)

safe_paths_are_unchanged_test = unittest.make(_safe_paths_are_unchanged)

def _special_paths_arrive_raw(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        "fid = fopen('bazel-out/k8-fastbuild/bin/My Models/out file.txt', 'w');",
        expand_single_paths("fid = fopen('$(location out file.txt)', 'w');", _expand),
    )
    asserts.equals(
        env,
        "a('Tests (1)/t.mldatx'); b('My Models/cal.mat'); c('pkg/it's #1 & more.mat')",
        expand_single_paths(
            "a('$(execpath :t.mldatx)'); b('$(rootpath :cal.mat)'); c('$(location :odd)')",
            _expand,
        ),
    )
    return unittest.end(env)

special_paths_arrive_raw_test = unittest.make(_special_paths_arrive_raw)

def _other_placeholders_are_left_alone(ctx):
    env = unittest.begin(ctx)

    # Plural forms and the rule's own tokens are not single paths, so they stay for the
    # native pass and for the rule.
    text = "x = '$(OUT_DIR)'; y = '$(locations :many)'; z = 'no placeholder'"
    asserts.equals(env, text, expand_single_paths(text, _expand))
    return unittest.end(env)

other_placeholders_are_left_alone_test = unittest.make(_other_placeholders_are_left_alone)

def _rename_expands_as_another_function(ctx):
    env = unittest.begin(ctx)

    # A test runs from its runfiles root, so its `$(location)` is the runfiles path.
    asserts.equals(
        env,
        "load('_main/My Models/cal.mat')",
        expand_single_paths(
            "load('$(location :cal.mat)')",
            _expand,
            {"location": "rlocationpath"},
        ),
    )

    # Only the named function is renamed.
    asserts.equals(
        env,
        "'My Models/cal.mat'",
        expand_single_paths("'$(rootpath :cal.mat)'", _expand, {"location": "rlocationpath"}),
    )
    return unittest.end(env)

rename_expands_as_another_function_test = unittest.make(_rename_expands_as_another_function)

def location_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        quoting_round_trips_test,
        safe_paths_are_unchanged_test,
        special_paths_arrive_raw_test,
        other_placeholders_are_left_alone_test,
        rename_expands_as_another_function_test,
    )
