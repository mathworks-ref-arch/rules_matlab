# Copyright 2026 The MathWorks, Inc.

"""Tests for the MATLAB statement `simulink_modeladvisor_test` bakes into its wrapper.

The runner's optional arguments are positional, so the risk is an argument landing one slot
early. Two layers guard it:

  * unit tests on `advisor_call_tail`, the one function that orders them, covering every
    shape a target can take;
  * analysis tests on two real targets, showing the rule wires that function up: one with
    no `setup`, whose statement must be exactly what it was before `setup` existed, and one
    with a `setup`, whose generated script must be staged and passed in the sixth slot.

The analysis tests reuse the stub toolchain `simbuild_tests.bzl` declares in this package;
see that file for why it exists and why every fixture is `manual`.
"""

load("@bazel_skylib//lib:partial.bzl", "partial")
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("//matlab/rules:test.bzl", "advisor_call_tail", "simulink_modeladvisor_test")

_WITH_STUB_TOOLCHAIN = {
    "//command_line_option:extra_toolchains": [
        str(Label("//matlab/rules/tests:stub_matlab_toolchain")),
    ],
}

# ---------------------------------------------------------------------------
# advisor_call_tail
# ---------------------------------------------------------------------------

def _existing_shapes_are_unchanged(ctx):
    env = unittest.begin(ctx)

    # What the rule emitted before `setup` existed, one case per branch of the old code.
    # A change here changes the wrapper of every existing target and discards its cached
    # result.
    for kwargs, expected in [
        ({}, ", {'a'}"),
        ({"config": "c.json"}, ", {'a'}, 'c.json'"),
        ({"project": "p.prj"}, ", {'a'}, '', 'p.prj'"),
        ({"observed": "o.json"}, ", {'a'}, '', '', 'o.json'"),
        ({"config": "c.json", "project": "p.prj"}, ", {'a'}, 'c.json', 'p.prj'"),
        ({"config": "c.json", "observed": "o.json"}, ", {'a'}, 'c.json', '', 'o.json'"),
        (
            {"config": "c.json", "project": "p.prj", "observed": "o.json"},
            ", {'a'}, 'c.json', 'p.prj', 'o.json'",
        ),
    ]:
        asserts.equals(env, expected, advisor_call_tail(["a"], **kwargs), "for %r" % kwargs)

    asserts.equals(env, ", {}", advisor_call_tail([]), "empty check_ids is `{}`")
    return unittest.end(env)

existing_shapes_are_unchanged_test = unittest.make(_existing_shapes_are_unchanged)

def _setup_is_always_the_sixth_argument(ctx):
    env = unittest.begin(ctx)

    # Model, check_ids, config, project, observed, setup: whatever else is unset, the
    # setup path must be preceded by exactly three slots after check_ids.
    for kwargs, expected in [
        ({}, ", {'a'}, '', '', '', 's.m'"),
        ({"config": "c.json"}, ", {'a'}, 'c.json', '', '', 's.m'"),
        ({"project": "p.prj"}, ", {'a'}, '', 'p.prj', '', 's.m'"),
        ({"observed": "o.json"}, ", {'a'}, '', '', 'o.json', 's.m'"),
        (
            {"config": "c.json", "project": "p.prj", "observed": "o.json"},
            ", {'a'}, 'c.json', 'p.prj', 'o.json', 's.m'",
        ),
    ]:
        asserts.equals(
            env,
            expected,
            advisor_call_tail(["a"], setup = "s.m", **kwargs),
            "for setup plus %r" % kwargs,
        )
    return unittest.end(env)

setup_is_always_the_sixth_argument_test = unittest.make(_setup_is_always_the_sixth_argument)

def _model_dirs_is_always_the_seventh_argument(ctx):
    env = unittest.begin(ctx)
    for kwargs, expected in [
        ({}, ", {'a'}, '', '', '', '', 'x;y'"),
        ({"setup": "s.m"}, ", {'a'}, '', '', '', 's.m', 'x;y'"),
        (
            {"config": "c.json", "project": "p.prj", "observed": "o.json", "setup": "s.m"},
            ", {'a'}, 'c.json', 'p.prj', 'o.json', 's.m', 'x;y'",
        ),
    ]:
        asserts.equals(
            env,
            expected,
            advisor_call_tail(["a"], model_dirs = "x;y", **kwargs),
            "for model_dirs plus %r" % kwargs,
        )

    # No folders to add is the same as unset.
    asserts.equals(env, ", {'a'}", advisor_call_tail(["a"], model_dirs = ""))
    return unittest.end(env)

model_dirs_is_always_the_seventh_argument_test = unittest.make(_model_dirs_is_always_the_seventh_argument)

# ---------------------------------------------------------------------------
# The rule
# ---------------------------------------------------------------------------

def _matlab_text(env):
    """Every FileWrite content and action argv of the target, as one string.

    Same approach as `simbuild_tests.bzl`: the statement sits in the wrapper the rule
    writes, which is a `.sh` or a `.cmd` depending on the exec platform.
    """
    parts = []
    for action in analysistest.target_actions(env):
        if action.mnemonic == "FileWrite":
            parts.append(action.content)
        elif action.argv:
            parts.extend(action.argv)
    return "\n".join(parts)

def _rlocation(ctx, basename):
    """The runfiles-root-relative path of a file in this package."""
    return "%s/%s/%s" % (ctx.workspace_name, ctx.label.package, basename)

def _without_setup_is_unchanged(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)
    expected = "run_modeladvisor_check('%s', {'mathworks.design.OptimizationSettings'})" % (
        _rlocation(ctx, "advisor_model.slx")
    )
    asserts.true(
        env,
        expected in text,
        "a target with no `setup` must call the runner exactly as before. " +
        "Expected %s in: %r" % (expected, text),
    )
    asserts.true(env, "bazel_setup.m" not in text, "no setup script may be named: %r" % text)
    return analysistest.end(env)

without_setup_is_unchanged_test = analysistest.make(
    _without_setup_is_unchanged,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

def _setup_is_staged_and_passed(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)
    setup = _rlocation(ctx, "advisor_with_setup_setup/bazel_setup.m")
    expected = "run_modeladvisor_check('%s', {'mathworks.design.OptimizationSettings'}, '', '', '', '%s')" % (
        _rlocation(ctx, "advisor_model.slx"),
        setup,
    )
    asserts.true(
        env,
        expected in text,
        "the setup script goes in the sixth slot. Expected %s in: %r" % (expected, text),
    )

    # Expanded as a runfiles path, because the runner runs the setup from the runfiles root.
    calibration = "load('%s')" % _rlocation(ctx, "advisor_cal.mat")
    asserts.true(
        env,
        calibration in text,
        "`$(location ...)` must expand to a runfiles path. Expected %s in: %r" % (calibration, text),
    )

    runfiles = analysistest.target_under_test(env)[DefaultInfo].default_runfiles
    staged = [f.short_path for f in runfiles.files.to_list()]
    for short_path in [
        "%s/advisor_with_setup_setup/bazel_setup.m" % ctx.label.package,
        "%s/advisor_cal.mat" % ctx.label.package,
    ]:
        asserts.true(env, short_path in staged, "%s must be staged: %r" % (short_path, staged))
    return analysistest.end(env)

setup_is_staged_and_passed_test = analysistest.make(
    _setup_is_staged_and_passed,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

def _library_elsewhere_adds_its_folder(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)
    expected = "run_modeladvisor_check('%s', {'mathworks.design.OptimizationSettings'}, '', '', '', '', '%s')" % (
        _rlocation(ctx, "advisor_model.slx"),
        _rlocation(ctx, "sub"),
    )
    asserts.true(env, expected in text, "expected %s in: %r" % (expected, text))
    return analysistest.end(env)

library_elsewhere_adds_its_folder_test = analysistest.make(
    _library_elsewhere_adds_its_folder,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

# ---------------------------------------------------------------------------
# Fixtures and the suite
# ---------------------------------------------------------------------------

def _fixtures():
    for out in ["advisor_model.slx", "advisor_cal.mat", "sub/advisor_lib.slx"]:
        native.genrule(
            name = out.replace(".", "_").replace("/", "_") + "_placeholder",
            outs = [out],
            cmd = "echo placeholder > $@",
            cmd_bat = "echo placeholder > $@",
            tags = ["manual"],
        )

    simulink_modeladvisor_test(
        name = "advisor_without_setup",
        test = "advisor_model.slx",
        check_ids = ["mathworks.design.OptimizationSettings"],
        tags = ["manual"],
    )
    simulink_modeladvisor_test(
        name = "advisor_with_setup",
        test = "advisor_model.slx",
        check_ids = ["mathworks.design.OptimizationSettings"],
        setup = "load('$(location :advisor_cal.mat)')",
        data = [":advisor_cal.mat"],
        tags = ["manual"],
    )
    simulink_modeladvisor_test(
        name = "advisor_with_library",
        test = "advisor_model.slx",
        check_ids = ["mathworks.design.OptimizationSettings"],
        data = ["sub/advisor_lib.slx"],
        tags = ["manual"],
    )

def advisor_test_suite(name):
    """Declares the fixtures, every test above, and the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    _fixtures()
    unittest.suite(
        name,
        existing_shapes_are_unchanged_test,
        setup_is_always_the_sixth_argument_test,
        model_dirs_is_always_the_seventh_argument_test,
        partial.make(without_setup_is_unchanged_test, target_under_test = ":advisor_without_setup"),
        partial.make(setup_is_staged_and_passed_test, target_under_test = ":advisor_with_setup"),
        partial.make(library_elsewhere_adds_its_folder_test, target_under_test = ":advisor_with_library"),
    )
