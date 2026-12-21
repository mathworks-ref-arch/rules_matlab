# Copyright 2026 The MathWorks, Inc.

"""Public API for rules_matlab. Consumers load rules from here.

    load("@rules_matlab//matlab:defs.bzl", "matlab_run", "matlab_build", "matlab_test", "simulink_codegen", "simulink_codegen_files", "simulink_build", "simulink_test", "simulink_modeladvisor_test")

The `codegen_*` functions are load-time helpers, not rules: they read the `FACTS`
struct from a generated, committed `<name>_facts.bzl` and project it into `cc_*`
attributes. See `matlab/rules/codegen_facts.bzl`.
"""

load("//matlab:toolchain.bzl", _MatlabToolchainInfo = "MatlabToolchainInfo", _matlab_toolchain = "matlab_toolchain")
load("//matlab/rules:build.bzl", _matlab_build = "matlab_build")
load("//matlab/rules:codegen.bzl", _SimulinkCodegenInfo = "SimulinkCodegenInfo", _facts_file_name = "facts_file_name", _facts_name_problem = "facts_name_problem", _simulink_codegen = "simulink_codegen")
load(
    "//matlab/rules:codegen_facts.bzl",
    _codegen_defines = "codegen_defines",
    _codegen_hdrs = "codegen_hdrs",
    _codegen_includes = "codegen_includes",
    _codegen_main_srcs = "codegen_main_srcs",
    _codegen_srcs = "codegen_srcs",
    _model_inputs = "model_inputs",
)
load(
    "//matlab/rules:codegen_files.bzl",
    _CODEGEN_HDRS_SUFFIX = "CODEGEN_HDRS_SUFFIX",
    _CODEGEN_MAIN_SRCS_SUFFIX = "CODEGEN_MAIN_SRCS_SUFFIX",
    _CODEGEN_SRCS_SUFFIX = "CODEGEN_SRCS_SUFFIX",
    _simulink_codegen_files = "simulink_codegen_files",
)
load(
    "//matlab/rules:codegen_update.bzl",
    _UPDATE_FACTS_SUFFIX = "UPDATE_FACTS_SUFFIX",
    _simulink_codegen_facts_update = "simulink_codegen_facts_update",
)
load("//matlab/rules:deps.bzl", _matlab_deps = "matlab_deps")
load("//matlab/rules:run.bzl", _matlab_run = "matlab_run", _matlab_test = "matlab_test")
load("//matlab/rules:simbuild.bzl", _SimulinkBuildInfo = "SimulinkBuildInfo", _simulink_build = "simulink_build")
load("//matlab/rules:test.bzl", _simulink_modeladvisor_test = "simulink_modeladvisor_test", _simulink_test = "simulink_test")

def simulink_codegen(name, facts = None, **kwargs):
    """Generate code from a Simulink model, plus the targets that make it usable.

    A wrapper over the `simulink_codegen` rule (documented in
    `matlab/rules/codegen.bzl`) that also declares:

    * `<name>.update_facts` — a `simulink_codegen_facts_update` target which copies the
      generated `<name>_facts.bzl` into your source tree for committing.

    ```console
    $ bazel run //codegen/counter:counter_code.update_facts --run_validations=false
    ```

    Pass `facts` — the struct loaded from the committed file — and that file is **gated
    on every build**: the codegen target grows a validation action that fails when the
    file no longer matches what code generation reports. That gate is why the refresh
    command carries `--run_validations=false` — it runs for everything depending on the
    codegen target, `.update_facts` included. It is a Bazel option, so it goes before
    any `--`.

    `facts` also makes this macro declare `<name>.srcs`, `<name>.hdrs` and
    `<name>.main_srcs`, each a `simulink_codegen_files` whose `paths` is the projection
    helper for that role:

    ```starlark
    load(":counter_code_facts.bzl", "FACTS")

    simulink_codegen(name = "counter_code", model = "counter.slx", facts = FACTS)

    cc_library(
        name = "counter",
        srcs = [":counter_code.srcs"],
        hdrs = [":counter_code.hdrs"],
        defines = codegen_defines(FACTS),
        includes = codegen_includes(FACTS, codegen = "counter_code"),
    )
    ```

    A role the closure has nothing for is **omitted rather than declared empty**: an
    AUTOSAR component defines no `main()`, so it gets no `<name>.main_srcs`.

    The declared targets are ordinary labels: put your own sources in the same `srcs`
    list, keep your own `copts`, `linkopts` and `deps`, and write further
    `simulink_codegen_files` targets by hand for a list no helper projects — a subset of
    the closure, an `.arxml`, a generated makefile. Each extraction target roots its
    outputs under its own name, so a hand-written one does not collide with these.

    A symbolic macro can call this one. It cannot take a struct attribute, so hand it
    `json.encode(FACTS)` and pass `struct(**json.decode(...))` on as `facts`; and it can
    only reach the committed file if the `BUILD` file exports it or passes it in as
    `committed_facts`. See `docs/rules.md`.

    Args:
      name: target name. The extra targets are `<name>.update_facts` and — with
        `facts` — `<name>.srcs`, `<name>.hdrs` and `<name>.main_srcs`.
      facts: the `FACTS` struct from this target's committed `<name>_facts.bzl` — or
        from whatever `facts_name` calls it — loaded in the `BUILD` file. Optional: on
        a first run the file does not exist yet. Omit it and you get the codegen
        target plus `<name>.update_facts`, and no drift gate.
      **kwargs: passed to the `simulink_codegen` rule. `visibility` is applied to
        every target this macro declares; everything else belongs to the rule.
    """

    # `facts_bzl` is the FILE; the `facts` argument above is the struct loaded out of it.
    # Read, not popped: the rule declares its generated output under the same name.
    facts_name = kwargs.get("facts_name")
    if facts_name:
        problem = _facts_name_problem(facts_name, name)
        if problem:
            fail("%s: facts_name = %r %s." % (name, facts_name, problem))
    facts_bzl = _facts_file_name(facts_name, name)

    # Loaded `facts` mean the committed file exists, so that is what the gate compares.
    # Not `glob`, which a symbolic macro cannot call.
    committed = kwargs.pop("committed_facts", None)
    if committed == None and facts != None:
        committed = facts_bzl
    elif committed != None and facts_name and (
        native.package_relative_label(committed) != native.package_relative_label(facts_bzl)
    ):
        fail(("%s: `facts_name` and `committed_facts` name two different files for one " +
              "target. Set one of them.") % name)

    _simulink_codegen(
        name = name,
        committed_facts = committed,
        **kwargs
    )
    _simulink_codegen_facts_update(
        name = name + _UPDATE_FACTS_SUFFIX,
        codegen = ":" + name,
        out = facts_bzl,
        visibility = kwargs.get("visibility"),
    )

    if facts != None:
        _codegen_extraction_targets(name, facts, kwargs.get("visibility"))

def _codegen_extraction_targets(name, facts, visibility):
    """Declare `<name>.srcs`, `.hdrs` and `.main_srcs` from a committed facts struct.

    Args:
      name: the `simulink_codegen` target's name.
      facts: its `FACTS` struct.
      visibility: applied to each declared target.

    One `simulink_codegen_files` per role, skipped where the role has no files: `paths` is
    `allow_empty = False`, so declaring an empty role would be an analysis error on a
    target nobody asked for.

    On a stale facts file each projection returns a one-element marker list rather than no
    paths, so the target is still declared and fails during analysis naming
    `.update_facts`.
    """
    for suffix, paths in [
        (_CODEGEN_SRCS_SUFFIX, _codegen_srcs(facts)),
        (_CODEGEN_HDRS_SUFFIX, _codegen_hdrs(facts)),
        (_CODEGEN_MAIN_SRCS_SUFFIX, _codegen_main_srcs(facts)),
    ]:
        if not paths:
            continue
        _simulink_codegen_files(
            name = name + suffix,
            codegen = ":" + name,
            paths = paths,
            visibility = visibility,
        )

matlab_run = _matlab_run
matlab_build = _matlab_build
matlab_test = _matlab_test
simulink_codegen_files = _simulink_codegen_files
simulink_codegen_facts_update = _simulink_codegen_facts_update
matlab_deps = _matlab_deps
codegen_srcs = _codegen_srcs
codegen_main_srcs = _codegen_main_srcs
codegen_hdrs = _codegen_hdrs
codegen_includes = _codegen_includes
codegen_defines = _codegen_defines
model_inputs = _model_inputs
simulink_build = _simulink_build
simulink_test = _simulink_test
simulink_modeladvisor_test = _simulink_modeladvisor_test
matlab_toolchain = _matlab_toolchain
MatlabToolchainInfo = _MatlabToolchainInfo
SimulinkBuildInfo = _SimulinkBuildInfo
SimulinkCodegenInfo = _SimulinkCodegenInfo
