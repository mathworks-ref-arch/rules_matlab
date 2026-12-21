# Copyright 2026 The MathWorks, Inc.

"""Analysis tests for `matlab_toolchain`: optional launchers, `tools`, `MATLAB_TOOLS`, `launch_cmd`, and `build_id`.

Like `simbuild_tests.bzl`, each target under test gets a stub toolchain through
`config_settings`, every fixture is `manual`, and nothing executes.
"""

load("@bazel_skylib//lib:partial.bzl", "partial")
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("//matlab:toolchain.bzl", "matlab_toolchain")
load("//matlab/rules:build.bzl", "matlab_build")
load("//matlab/rules:run.bzl", "matlab_run")

_TOOL = "toolchain_tool.txt"

def _with_toolchain(name, exec_platform = None):
    # Through `Label()`, as in simbuild_tests.bzl, so the labels resolve in this repository.
    settings = {
        "//command_line_option:extra_toolchains": [
            str(Label("//matlab/rules/tests:%s_toolchain" % name)),
        ],
    }
    if exec_platform:
        settings["//command_line_option:extra_execution_platforms"] = [
            str(Label("//matlab/rules/tests:" + exec_platform)),
        ]
    return settings

def _toolchain_without_a_launcher_fails(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "set launcher_posix, launcher_windows, or both")
    return analysistest.end(env)

toolchain_without_a_launcher_fails_test = analysistest.make(
    _toolchain_without_a_launcher_fails,
    expect_failure = True,
)

def _missing_exec_launcher_fails(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "has no launcher_posix")
    return analysistest.end(env)

# A POSIX exec platform is forced, so the Windows-only toolchain lacks the launcher on
# every host.
missing_exec_launcher_fails_test = analysistest.make(
    _missing_exec_launcher_fails,
    expect_failure = True,
    config_settings = _with_toolchain("windows_only_matlab", exec_platform = "posix_exec"),
)

def _tools_reach_the_build_action(ctx):
    env = analysistest.begin(ctx)
    actions = [a for a in analysistest.target_actions(env) if a.mnemonic == "MatlabBuild"]
    asserts.equals(env, 1, len(actions))
    inputs = {f.basename: f for f in actions[0].inputs.to_list()}
    asserts.true(env, _TOOL in inputs, "tools must be action inputs: %r" % inputs.keys())
    asserts.true(
        env,
        any([b.startswith("matlab_launcher") for b in inputs]),
        "the launcher must be an action input: %r" % inputs.keys(),
    )
    asserts.equals(env, "", actions[0].env["MATLAB_LAUNCH_CMD"])
    if _TOOL in inputs:
        asserts.equals(env, inputs[_TOOL].path, actions[0].env.get("MATLAB_TOOLS"))
    return analysistest.end(env)

tools_reach_the_build_action_test = analysistest.make(
    _tools_reach_the_build_action,
    config_settings = _with_toolchain("tools_matlab"),
)

def _tools_reach_the_wrapper_runfiles(ctx):
    env = analysistest.begin(ctx)
    runfiles = analysistest.target_under_test(env)[DefaultInfo].default_runfiles
    staged = [f.basename for f in runfiles.files.to_list()]
    asserts.true(env, _TOOL in staged, "tools must be in the runfiles: %r" % staged)

    # The wrapper is a `.sh` or a `.cmd` by exec OS; both name MATLAB_TOOLS and the
    # tool's runfiles path.
    script = "\n".join([
        a.content
        for a in analysistest.target_actions(env)
        if a.mnemonic == "FileWrite"
    ])
    rel = "%s/%s/%s" % (ctx.workspace_name, ctx.label.package, _TOOL)
    asserts.true(env, "MATLAB_TOOLS" in script, "the wrapper must set MATLAB_TOOLS")
    asserts.true(env, rel in script, "the wrapper must resolve %s" % rel)
    return analysistest.end(env)

tools_reach_the_wrapper_runfiles_test = analysistest.make(
    _tools_reach_the_wrapper_runfiles,
    config_settings = _with_toolchain("tools_matlab"),
)

def _no_tools_no_env(ctx):
    env = analysistest.begin(ctx)
    actions = [a for a in analysistest.target_actions(env) if a.mnemonic == "MatlabBuild"]
    asserts.equals(env, 1, len(actions))
    asserts.false(
        env,
        "MATLAB_TOOLS" in actions[0].env,
        "MATLAB_TOOLS must be absent without tools, so the action key does not move",
    )
    return analysistest.end(env)

no_tools_no_env_test = analysistest.make(
    _no_tools_no_env,
    config_settings = _with_toolchain("plain_matlab"),
)

def _build_id_reaches_the_build_action(ctx):
    env = analysistest.begin(ctx)
    actions = [a for a in analysistest.target_actions(env) if a.mnemonic == "MatlabBuild"]
    asserts.equals(env, 1, len(actions))
    asserts.equals(env, "R0000a_u2", actions[0].env.get("MATLAB_BUILD_ID"))
    return analysistest.end(env)

build_id_reaches_the_build_action_test = analysistest.make(
    _build_id_reaches_the_build_action,
    config_settings = _with_toolchain("build_id_matlab"),
)

def _no_build_id_no_env(ctx):
    env = analysistest.begin(ctx)
    actions = [a for a in analysistest.target_actions(env) if a.mnemonic == "MatlabBuild"]
    asserts.equals(env, 1, len(actions))
    asserts.false(
        env,
        "MATLAB_BUILD_ID" in actions[0].env,
        "MATLAB_BUILD_ID must be absent when unset, so existing action keys do not move",
    )
    return analysistest.end(env)

no_build_id_no_env_test = analysistest.make(
    _no_build_id_no_env,
    config_settings = _with_toolchain("plain_matlab"),
)

def _fixtures():
    native.genrule(
        name = "toolchain_tool_placeholder",
        outs = [_TOOL],
        cmd = "echo placeholder > $@",
        cmd_bat = "echo placeholder > $@",
        tags = ["manual"],
    )

    native.platform(
        name = "posix_exec",
        constraint_values = ["@platforms//os:linux"],
    )

    matlab_toolchain(
        name = "no_launcher_matlab",
        release = "R0000a",
        tags = ["manual"],
    )
    matlab_toolchain(
        name = "windows_only_matlab",
        release = "R0000a",
        launcher_windows = "//matlab/private/launcher:matlab_launcher_ps1",
        tags = ["manual"],
    )
    matlab_toolchain(
        name = "tools_matlab",
        release = "R0000a",
        launcher_posix = "//matlab/private/launcher:matlab_launcher",
        launcher_windows = "//matlab/private/launcher:matlab_launcher_ps1",
        tools = [":" + _TOOL],
        tags = ["manual"],
    )
    matlab_toolchain(
        name = "plain_matlab",
        release = "R0000a",
        launcher_posix = "//matlab/private/launcher:matlab_launcher",
        launcher_windows = "//matlab/private/launcher:matlab_launcher_ps1",
        tags = ["manual"],
    )
    matlab_toolchain(
        name = "build_id_matlab",
        release = "R0000a",
        build_id = "R0000a_u2",
        launcher_posix = "//matlab/private/launcher:matlab_launcher",
        launcher_windows = "//matlab/private/launcher:matlab_launcher_ps1",
        tags = ["manual"],
    )
    for name in ["windows_only_matlab", "tools_matlab", "plain_matlab", "build_id_matlab"]:
        native.toolchain(
            name = name + "_toolchain",
            toolchain = ":" + name,
            toolchain_type = "//matlab:toolchain_type",
        )

    matlab_run(
        name = "run_fixture",
        statement = "disp(1)",
        tags = ["manual"],
    )
    matlab_build(
        name = "build_fixture",
        outs = ["toolchain_out.txt"],
        statement = "disp(1)",
        tags = ["manual"],
    )

def toolchain_test_suite(name):
    """Declares the fixtures, every test above, and the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    _fixtures()
    unittest.suite(
        name,
        partial.make(
            toolchain_without_a_launcher_fails_test,
            target_under_test = ":no_launcher_matlab",
        ),
        partial.make(
            missing_exec_launcher_fails_test,
            target_under_test = ":run_fixture",
        ),
        partial.make(
            tools_reach_the_build_action_test,
            target_under_test = ":build_fixture",
        ),
        partial.make(
            tools_reach_the_wrapper_runfiles_test,
            target_under_test = ":run_fixture",
        ),
        partial.make(
            no_tools_no_env_test,
            target_under_test = ":build_fixture",
        ),
        partial.make(
            build_id_reaches_the_build_action_test,
            target_under_test = ":build_fixture",
        ),
        partial.make(
            no_build_id_no_env_test,
            target_under_test = ":build_fixture",
        ),
    )
