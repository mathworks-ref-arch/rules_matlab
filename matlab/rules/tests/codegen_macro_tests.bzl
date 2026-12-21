# Copyright 2026 The MathWorks, Inc.

"""Analysis tests for the `simulink_codegen` macro in `matlab/defs.bzl`.

What is under test is what the macro DECLARES: whether the codegen target carries the
drift gate and on which committed file, whether the extraction targets exist, and where
`.update_facts` writes. Each case is declared from a `BUILD` file and from a symbolic
macro, because the macro has to work from both.

The fixtures resolve `stub_matlab_toolchain`, declared by `simbuild_tests.bzl` in this
package. They are incompatible unless `:codegen_fixtures` is set, which only these tests
set: the targets the macro adds beside the codegen target are not `manual`, and a plain
`bazel build //...` could not resolve a MATLAB toolchain for them.
"""

load("@bazel_skylib//lib:partial.bzl", "partial")
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("@bazel_skylib//rules:common_settings.bzl", "bool_flag")
load("//matlab:defs.bzl", "simulink_codegen")
load(":gated_facts.bzl", "FACTS")
load(":sub/in_folder_facts.bzl", FOLDER_FACTS = "FACTS")

_UNDER_TEST = {
    "//command_line_option:extra_toolchains": [
        str(Label("//matlab/rules/tests:stub_matlab_toolchain")),
    ],
    str(Label("//matlab/rules/tests:codegen_fixtures")): True,
}

def _gate(ctx):
    env = analysistest.begin(ctx)
    gates = [a for a in analysistest.target_actions(env) if a.mnemonic == "MatlabFactsGate"]
    if not ctx.attr.committed:
        asserts.equals(env, 0, len(gates), "no `facts` were passed, so there is no gate")
        return analysistest.end(env)

    asserts.equals(env, 1, len(gates), "one drift gate")
    if len(gates) != 1:
        return analysistest.end(env)

    # The generated copy has the same short path, so only the source file counts.
    compared = [f.short_path for f in gates[0].inputs.to_list() if f.is_source]
    asserts.equals(env, [ctx.label.package + "/" + ctx.attr.committed], compared)
    return analysistest.end(env)

gate_test = analysistest.make(
    _gate,
    config_settings = _UNDER_TEST,
    attrs = {
        "committed": attr.string(
            doc = "The committed file the gate compares, relative to this package; " +
                  "empty when there must be no gate.",
        ),
    },
)

def _extraction(ctx):
    env = analysistest.begin(ctx)
    files = analysistest.target_under_test(env)[DefaultInfo].files.to_list()
    asserts.equals(env, ["codegen_fixture.c"], [f.basename for f in files])
    return analysistest.end(env)

extraction_test = analysistest.make(_extraction, config_settings = _UNDER_TEST)

def _update_facts(ctx):
    env = analysistest.begin(ctx)
    script = "\n".join([
        a.content
        for a in analysistest.target_actions(env)
        if a.mnemonic == "FileWrite"
    ])
    dest = ctx.label.package + "/" + ctx.attr.dest
    asserts.true(env, dest in script, "the script must write %s" % dest)
    asserts.true(
        env,
        "takes no arguments" in script,
        "the script must reject arguments, which `bazel run` passes after `--`",
    )
    return analysistest.end(env)

update_facts_test = analysistest.make(
    _update_facts,
    config_settings = _UNDER_TEST,
    attrs = {
        "dest": attr.string(doc = "Where the script writes, relative to this package."),
    },
)

def _only_under_test():
    return select({
        Label("//matlab/rules/tests:codegen_fixtures_on"): [],
        "//conditions:default": [Label("@platforms//:incompatible")],
    })

def _wrapper_impl(name, visibility, model, facts_json, facts_name, committed_facts):
    simulink_codegen(
        name = name,
        model = model,
        facts = struct(**json.decode(facts_json)) if facts_json else None,
        facts_name = facts_name,
        committed_facts = committed_facts,
        tags = ["manual"],
        target_compatible_with = _only_under_test(),
        visibility = visibility,
    )

# The shape a user's own wrapper takes: a struct cannot be a macro attribute, so the
# facts arrive as JSON.
_wrapper = macro(
    implementation = _wrapper_impl,
    attrs = {
        "model": attr.label(mandatory = True, configurable = False),
        "facts_json": attr.string(configurable = False),
        "facts_name": attr.string(configurable = False),
        "committed_facts": attr.label(configurable = False),
    },
)

def _fixtures():
    bool_flag(
        name = "codegen_fixtures",
        build_setting_default = False,
    )
    native.config_setting(
        name = "codegen_fixtures_on",
        flag_values = {":codegen_fixtures": "true"},
    )
    native.genrule(
        name = "codegen_fixture_slx_placeholder",
        outs = ["codegen_fixture.slx"],
        cmd = "echo placeholder > $@",
        cmd_bat = "echo placeholder > $@",
        tags = ["manual"],
    )

    # Called from a BUILD file.
    for name, facts, facts_name in [
        ("first_run", None, None),
        ("gated", FACTS, None),
        ("in_folder", FOLDER_FACTS, "sub/in_folder_facts.bzl"),
    ]:
        simulink_codegen(
            name = name,
            model = "codegen_fixture.slx",
            facts = facts,
            facts_name = facts_name,
            tags = ["manual"],
            target_compatible_with = _only_under_test(),
        )

    # Called from a symbolic macro. `wrapped` repeats the default `facts_name` only so the
    # macro has to check it names the same file as `committed_facts`.
    _wrapper(
        name = "wrapped_first_run",
        model = "codegen_fixture.slx",
    )
    _wrapper(
        name = "wrapped",
        model = "codegen_fixture.slx",
        facts_json = json.encode(FACTS),
        facts_name = "wrapped_facts.bzl",
        committed_facts = "wrapped_facts.bzl",
    )
    native.exports_files(["wrapped_exported_facts.bzl"])
    _wrapper(
        name = "wrapped_exported",
        model = "codegen_fixture.slx",
        facts_json = json.encode(FACTS),
    )

def codegen_macro_test_suite(name):
    """Declares the fixtures, every test above, and the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    _fixtures()
    unittest.suite(
        name,
        partial.make(gate_test, target_under_test = ":first_run", committed = ""),
        partial.make(gate_test, target_under_test = ":gated", committed = "gated_facts.bzl"),
        partial.make(
            gate_test,
            target_under_test = ":in_folder",
            committed = "sub/in_folder_facts.bzl",
        ),
        partial.make(gate_test, target_under_test = ":wrapped_first_run", committed = ""),
        partial.make(gate_test, target_under_test = ":wrapped", committed = "wrapped_facts.bzl"),
        partial.make(
            gate_test,
            target_under_test = ":wrapped_exported",
            committed = "wrapped_exported_facts.bzl",
        ),
        partial.make(extraction_test, target_under_test = ":wrapped.srcs"),
        partial.make(
            update_facts_test,
            target_under_test = ":in_folder.update_facts",
            dest = "sub/in_folder_facts.bzl",
        ),
        partial.make(
            update_facts_test,
            target_under_test = ":wrapped.update_facts",
            dest = "wrapped_facts.bzl",
        ),
    )
