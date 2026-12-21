# Copyright 2026 The MathWorks, Inc.

"""Analysis tests for `simulink_build` and for `simulink_test`'s `deps` wiring.

ANALYSIS tests, not unit tests: unlike the `codegen_facts` / `deps` / `facts_gate` suites
next door, what is under test here is not a pure function but what two rule
implementations DECLARE — one output under one name, one action under one mnemonic, one
MATLAB statement, one depset in one order, one runfiles tree. `analysistest` reaches all
of that without running a single action, so these tests need no MATLAB, no license, no C
compiler and no Simulink Test, exactly like their neighbours. Nothing here executes; the
fixture models below are empty placeholder bytes and are never read.

**Why there is a stub toolchain in this package.** Both rules resolve
`//matlab:toolchain_type`, and this module deliberately registers no MATLAB toolchain —
a ruleset must not impose one on its consumers (see MODULE.bazel). So an unaided
`simulink_build` target in this package fails during analysis with `no matching
toolchains found for types //matlab:toolchain_type`, and the suite could not be written
at all. `stub_matlab` closes that gap: a real `matlab_toolchain` over the real launchers,
carrying a release string no installation has, injected for the target under test ONLY,
through each test rule's `config_settings` -> `//command_line_option:extra_toolchains`.
It is a lie about which MATLAB is installed, which is safe precisely because no action
runs. It is NOT registered in MODULE.bazel and it must not be: that would make every
consumer of this ruleset resolve a toolchain that cannot launch MATLAB.

The stub's `toolchain()` deliberately declares no `exec_compatible_with`, unlike the
generated ones in `@matlab_toolchains`, which are gated on a `matlab_version` constraint
their consumer's exec platform declares. This package has no such exec platform, so a
gated stub would resolve to nothing and the gap would still be open.

**Why every fixture carries `tags = ["manual"]`.** These are the first targets in the
ruleset that would run MATLAB, and a `simulink_build` target left in a wildcard would be
BUILT by `bazel build //...` — a licensed, compiler-dependent, minutes-long action — while
a `simulink_test` fixture would be RUN by `bazel test //...` against a `.mldatx` that is
three placeholder bytes. `manual` keeps both out of wildcard expansion; the analysis tests
that consume them are reached through the `test_suite` and stay in it.

**Why the fixture models are `genrule` outputs.** They only have to exist as Files with
the right extension for `allow_single_file` to accept them, and no rule here ever opens
one. A `genrule` is the shape that adds nothing to a `//...` analysis; skylib's
`write_file` also works but selects on
`@bazel_tools//src/conditions:host_windows_x64_constraint`, which is deprecated and prints
a warning on every analysis of this package.

**Where the assertions get their strings.** Two rules of thumb, both learned from the
values themselves:

  * A `File.path` (exec path) carries the output directory, and BOTH rules under test
    transition their own configuration — `pin_compilation_mode` on `simulink_build`, the
    `analysis_test_transition` on the `target_under_test` edge — so the path holds a
    configuration mnemonic like `x64_windows-fastbuild-ST-<hash>`. No expectation may spell
    one; every exec path compared below is read back off the provider or the action.
  * A `File.short_path` does not, which is why the `simulink_test` expectations can be
    reconstructed as literals. They have to be: the fixtures cannot also be an ordinary
    `attr.label_list` on the test rule, because such an edge is NOT covered by
    `config_settings` and the stub toolchain would be missing from it.

**Reaching the MATLAB statement portably.** The statement is `argv[1]` of the MATLAB action
on a POSIX exec platform, but on a native-Windows one `internal/action.bzl` puts it inside a
generated `.cmd` (PowerShell cannot be exec'd directly — error 193) and the action's `argv`
is just that wrapper. `simulink_test` has no MATLAB action at all: its statement is baked
into the wrapper script it emits. `_matlab_text` therefore flattens EVERY action of the
target — `FileWrite` contents plus every other action's `argv` — into one blob and the
assertions look for substrings in it. `cmd_escape` only doubles `%`, and no path or
statement here contains one, so the statement survives into the `.cmd` verbatim and one
expectation string serves both platforms.
"""

load("@bazel_skylib//lib:partial.bzl", "partial")
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("//matlab:toolchain.bzl", "matlab_toolchain")
load("//matlab/rules:simbuild.bzl", "SimulinkBuildInfo", "simulink_build")
load("//matlab/rules:test.bzl", "simulink_test")

# The stub, as a label string for `--extra_toolchains`. Through `Label()` rather than
# written out, because that option is parsed in the MAIN repository's context: the literal
# `//matlab/rules/tests:stub_matlab_toolchain` means this package only while THIS module is
# the main one, and resolves into the consumer's own repository otherwise. `Label()` here
# resolves against this file's repository and stringifies canonically, which is correct
# either way.
_STUB_TOOLCHAIN = str(Label("//matlab/rules/tests:stub_matlab_toolchain"))

# Injected for the target under test and its dependencies. Every test rule below shares
# this, so the stub cannot end up wired into some of them and not others.
_WITH_STUB_TOOLCHAIN = {
    "//command_line_option:extra_toolchains": [_STUB_TOOLCHAIN],
}

def _matlab_text(env):
    """Every MATLAB statement this target declares, flattened into one string.

    See "Reaching the MATLAB statement portably" above for why this cannot just read
    `argv[1]`. `Action.content` is only populated for the actions `ctx.actions.write`
    creates, which is what the `FileWrite` mnemonic selects; reading it off anything else
    yields None and would drop the real statement silently.
    """
    parts = []
    for action in analysistest.target_actions(env):
        if action.mnemonic == "FileWrite":
            parts.append(action.content)
        elif action.argv:
            parts.extend(action.argv)
    return "\n".join(parts)

def _actions_named(env, mnemonic):
    """This target's actions carrying `mnemonic`."""
    return [a for a in analysistest.target_actions(env) if a.mnemonic == mnemonic]

def _by_basename(files):
    """`{basename: File}` — so an expectation names a file instead of an index.

    Deliberately not used to assert ORDER anywhere; an order assertion that derived its
    own expectation from the order it is checking would pass unconditionally.
    """
    return {f.basename: f for f in files}

def _rlocation(ctx, short_path):
    """The runfiles-root-relative path `test.bzl`'s `_rlocation_path` renders.

    Mirrors that helper for a same-repository File: `<workspace name>/<short path>`.
    `ctx.workspace_name` names the MAIN repository whichever repository the target lives
    in, so the test rule's value and the rule-under-test's value agree even when this
    ruleset is consumed as a dependency.
    """
    return ctx.workspace_name + "/" + short_path

def _slxc_short_path(ctx, target_name, model_name):
    """Where a `simulink_build` fixture in THIS package puts its cache file.

    `<package>/<target>/<model>.slxc`, from `simbuild.bzl`'s
    `declare_file(name + "/" + <model>.slxc)`. Derived from `ctx.label.package` rather
    than written out, so moving this package does not silently turn the expectations into
    strings that match nothing.
    """
    return "%s/%s/%s.slxc" % (ctx.label.package, target_name, model_name)

def _runfile_basenames(env):
    """The basenames of everything in the target under test's default runfiles."""
    runfiles = analysistest.target_under_test(env)[DefaultInfo].default_runfiles
    return [f.basename for f in runfiles.files.to_list()]

# ---------------------------------------------------------------------------
# simulink_build
# ---------------------------------------------------------------------------

def _one_output_named_after_the_model(ctx):
    env = analysistest.begin(ctx)

    # Asserted through the ACTION rather than through DefaultInfo, because "declares one
    # output" is a claim about the MATLAB action: on a native-Windows exec platform the
    # rule also declares the `.cmd` that invokes the launcher, so the set of files this
    # target declares is two there and one everywhere else, while the action's output list
    # is one on both.
    actions = _actions_named(env, "MatlabSimBuild")
    asserts.equals(
        env,
        1,
        len(actions),
        "simulink_build runs MATLAB exactly once; the mnemonic is also what " +
        "`--strategy=` and `--modify_execution_info=` select, so it is part of the " +
        "rule's interface and cannot be renamed",
    )
    outputs = actions[0].outputs.to_list()
    asserts.equals(env, 1, len(outputs), "the action declares one output: the .slxc")

    info = analysistest.target_under_test(env)[SimulinkBuildInfo]
    asserts.equals(
        env,
        info.slxc,
        outputs[0],
        "SimulinkBuildInfo.slxc must be the file the action writes, not a second " +
        "declaration of the same path",
    )

    # THE BASENAME IS THE CONTRACT. Simulink looks a cache file up by MODEL name, so
    # `leaf_sim.slxc` — the obvious target-named choice — would never be consulted, and the
    # restore would silently fall back to building the simulation target.
    asserts.equals(
        env,
        "leaf.slxc",
        info.slxc.basename,
        "the cache file is named after the MODEL; Simulink does not consult a file " +
        "under any other name",
    )
    asserts.equals(env, "leaf.slx", info.model.basename)

    # And the directory is the TARGET's, which is what lets two simulink_build targets for
    # two models live in one package without declaring the same output path.
    asserts.true(
        env,
        info.slxc.dirname.endswith("/leaf_sim"),
        "the .slxc sits in a target-named directory, got %r" % info.slxc.dirname,
    )
    return analysistest.end(env)

one_output_named_after_the_model_test = analysistest.make(
    _one_output_named_after_the_model,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

def _statement_calls_the_simbuild_runner(ctx):
    env = analysistest.begin(ctx)
    info = analysistest.target_under_test(env)[SimulinkBuildInfo]
    text = _matlab_text(env)

    asserts.true(
        env,
        "simbuild(" in text,
        "the action must call the simbuild runner: %r" % text,
    )

    # The whole call, not just the name. Every argument is positional and the runner has no
    # defaults, so a reordering or a dropped slot is a MATLAB-side error in a licensed
    # action minutes later rather than anything Bazel reports. A leaf target with neither
    # `deps` nor `project` is the shape that pins the two empty tail arguments, which is
    # where an omission would otherwise hide.
    #
    # BOTH EXEC PATHS COME OFF THE PROVIDER, which is not a convenience: the target under
    # test is transitioned twice over, so the model file IT sees lives in a different
    # output directory from the one this test rule would see through an attribute of its
    # own, and an expectation built that way would compare two configurations' paths.
    asserts.true(
        env,
        "simbuild('%s', '%s', '', '')" % (info.model.path, info.slxc.path) in text,
        "expected simbuild(<model>, <out>, '', '') with the model and the declared " +
        "output by exec path, got: %r" % text,
    )

    # The runner is reached by `addpath` of its staging directory, not by name, so the
    # statement is only self-consistent if that directory is the one the runner .m is in.
    asserts.true(
        env,
        "addpath('%s')" % ctx.file._runner.dirname in text,
        "the statement must addpath the directory the runner is staged in: %r" % text,
    )
    return analysistest.end(env)

statement_calls_the_simbuild_runner_test = analysistest.make(
    _statement_calls_the_simbuild_runner,
    config_settings = _WITH_STUB_TOOLCHAIN,
    attrs = {
        # A source `.m`, so its exec path is the same in every configuration and this
        # attribute is safe where one naming a generated file would not be.
        "_runner": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:simbuild.m",
            doc = "The runner the rule under test defaults to, for the addpath " +
                  "expectation.",
        ),
    },
)

def _transitive_slxc_is_dependency_first(ctx):
    env = analysistest.begin(ctx)
    info = analysistest.target_under_test(env)[SimulinkBuildInfo]
    order = [f.basename for f in info.transitive_slxc.to_list()]

    # THIS ORDER IS LOAD-BEARING TWICE OVER. Everything staged lands in ONE cache folder
    # under one name per model, so the order decides which copy wins a collision; and it is
    # the order Simulink itself would have built the hierarchy in, bottom up. `postorder` is
    # what produces it, and a depset built `preorder` — or with the own file listed first —
    # would still hold all three files and pass any membership-only assertion.
    for basename in ["leaf.slxc", "mid.slxc", "top.slxc"]:
        asserts.true(
            env,
            basename in order,
            "%s is missing from the transitive closure: %r" % (basename, order),
        )
    asserts.true(
        env,
        order.index("leaf.slxc") < order.index("mid.slxc"),
        "a dependency's cache file must precede its dependent's: %r" % order,
    )
    asserts.true(
        env,
        order.index("mid.slxc") < order.index("top.slxc"),
        "the closure is dependency-first all the way up, not just one level: %r" % order,
    )

    # Inclusive of the target's own file, which is what lets a consumer stage this depset
    # and nothing else.
    asserts.equals(
        env,
        "top.slxc",
        order[-1],
        "the target's own cache file comes last: %r" % order,
    )

    # The statement's staged argument carries the same order.
    staged = _by_basename(info.transitive_slxc.to_list())
    text = _matlab_text(env)
    asserts.true(
        env,
        "'%s;%s'" % (staged["leaf.slxc"].path, staged["mid.slxc"].path) in text,
        "the staged argument is the dependency cache files, `;`-joined, " +
        "dependency-first: %r" % text,
    )

    # The whole call, which additionally pins what is NOT staged: this target's own
    # `.slxc`. A file under the model's own name in the cache folder would be restored AS
    # this build's answer, and the declared output would be a copy of a dependency's rather
    # than anything this action produced.
    asserts.true(
        env,
        "simbuild('%s', '%s', '%s;%s', '')" % (
            info.model.path,
            info.slxc.path,
            staged["leaf.slxc"].path,
            staged["mid.slxc"].path,
        ) in text,
        "the staged argument holds the two dependency cache files and nothing else — " +
        "in particular not this target's own: %r" % text,
    )
    return analysistest.end(env)

transitive_slxc_is_dependency_first_test = analysistest.make(
    _transitive_slxc_is_dependency_first,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

def _source_closure_reaches_the_bottom(ctx):
    env = analysistest.begin(ctx)
    info = analysistest.target_under_test(env)[SimulinkBuildInfo]
    names = [f.basename for f in info.source_closure.to_list()]

    # A cache file spares the BUILD of a referenced model's simulation target, not the
    # LOAD of the model: resolving a Model block still opens the referenced `.slx`, and
    # that model still reads its own data. So the closure has to carry both, from every
    # level — and a missing entry does not fail analysis, it fails inside MATLAB with a
    # model Simulink cannot find.
    for basename in [
        "top.slx",
        "mid.slx",
        "leaf.slx",
        "leaf_data.mat",
    ]:
        asserts.true(
            env,
            basename in names,
            "%s must be in the source closure: %r" % (basename, names),
        )
    return analysistest.end(env)

source_closure_reaches_the_bottom_test = analysistest.make(
    _source_closure_reaches_the_bottom,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

# ---------------------------------------------------------------------------
# simulink_test's deps
# ---------------------------------------------------------------------------

def _a_test_without_deps_is_unchanged(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)

    # THE REGRESSION GUARD FOR EVERY simulink_test THAT EXISTS. The statement is baked into
    # the wrapper at analysis time, so appending even an empty `, {}` rewrites the wrapper
    # of every target that does not use this feature, moves its action key, and discards
    # every cached green result. An absent third argument is exactly what
    # run_simulink_test.m defaults to `{}`, so nothing has to be emitted to say "none".
    asserts.true(
        env,
        "run_simulink_test('%s')" % _rlocation(ctx, ctx.file.test.short_path) in text,
        "a simulink_test with no `deps` and no `project` must call the runner with " +
        "the test file and NOTHING else: %r" % text,
    )
    asserts.true(
        env,
        ".slxc" not in text,
        "no cache file may be named in the wrapper of a target that has no `deps`: " +
        "%r" % text,
    )
    cached = [b for b in _runfile_basenames(env) if b.endswith(".slxc")]
    asserts.equals(
        env,
        [],
        cached,
        "and none may be staged either; a `simulink_build` reached some other way " +
        "would put its output in the runfiles tree without the statement mentioning it",
    )
    return analysistest.end(env)

a_test_without_deps_is_unchanged_test = analysistest.make(
    _a_test_without_deps_is_unchanged,
    config_settings = _WITH_STUB_TOOLCHAIN,
    attrs = {
        "test": attr.label(
            allow_single_file = True,
            mandatory = True,
            doc = "The same `.mldatx` the target under test runs, so the expectation " +
                  "can name its runfiles path.",
        ),
    },
)

def _a_test_with_deps_bakes_in_the_cell_array(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)

    # Runfiles-root-RELATIVE paths, reconstructed rather than read off the fixtures: see
    # the module docstring on why the fixtures cannot be an attribute of this test rule.
    # They are `short_path`-derived on the rule's side too, so unlike an exec path they
    # carry no output directory and can be written down.
    cells = "{'%s', '%s'}" % (
        _rlocation(ctx, _slxc_short_path(ctx, "leaf_sim", "leaf")),
        _rlocation(ctx, _slxc_short_path(ctx, "mid_sim", "mid")),
    )
    asserts.true(
        env,
        cells in text,
        "the cache files go in as a MATLAB cell array of runfiles-relative paths, " +
        "dependency-first — one `deps` entry, two files, because the closure is " +
        "transitive. Expected %s in: %r" % (cells, text),
    )

    # The whole call. `project` is unset on this fixture, and a positional argument cannot
    # be skipped, so the empty project slot has to be filled for the third one to land in
    # the third position — the failure otherwise is MATLAB reading a cell array as a
    # project path.
    asserts.true(
        env,
        "run_simulink_test('%s', '', %s)" % (
            _rlocation(ctx, ctx.file.test.short_path),
            cells,
        ) in text,
        "expected run_simulink_test(<test>, '', <cells>): %r" % text,
    )

    # Staged, not just named. The runner copies these files, so they have to be in the
    # runfiles tree — and so do the dependencies' models, because restoring a simulation
    # target does not spare the suite from loading the models it belongs to.
    staged = _runfile_basenames(env)
    for basename in [
        "leaf.slxc",
        "mid.slxc",
        "leaf.slx",
        "mid.slx",
        "leaf_data.mat",
    ]:
        asserts.true(
            env,
            basename in staged,
            "%s must be staged in the test's runfiles: %r" % (basename, staged),
        )
    return analysistest.end(env)

a_test_with_deps_bakes_in_the_cell_array_test = analysistest.make(
    _a_test_with_deps_bakes_in_the_cell_array,
    config_settings = _WITH_STUB_TOOLCHAIN,
    attrs = {
        "test": attr.label(
            allow_single_file = True,
            mandatory = True,
            doc = "The same `.mldatx` the target under test runs, so the expectation " +
                  "can name its runfiles path.",
        ),
    },
)

# ---------------------------------------------------------------------------
# A model file in another folder
# ---------------------------------------------------------------------------

def _a_dependency_elsewhere_adds_its_folder(ctx):
    env = analysistest.begin(ctx)
    info = analysistest.target_under_test(env)[SimulinkBuildInfo]
    text = _matlab_text(env)

    # Read off the provider, like every exec path here. Last, behind a filled setup slot.
    far = _by_basename(info.source_closure.to_list())["far.slx"]
    staged = _by_basename(info.transitive_slxc.to_list())["far.slxc"]
    expected = "simbuild('%s', '%s', '%s', '', '', '%s')" % (
        info.model.path,
        info.slxc.path,
        staged.path,
        far.dirname,
    )
    asserts.true(env, expected in text, "expected %s in: %r" % (expected, text))
    return analysistest.end(env)

a_dependency_elsewhere_adds_its_folder_test = analysistest.make(
    _a_dependency_elsewhere_adds_its_folder,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

def _a_test_reaching_a_model_elsewhere_adds_its_folder(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)
    cells = "{}"
    if ctx.attr.with_deps:
        cells = "{'%s'}" % _rlocation(ctx, _slxc_short_path(ctx, "far_sim", "far"))
    expected = "run_simulink_test('%s', '', %s, '', '%s')" % (
        _rlocation(ctx, ctx.file.test.short_path),
        cells,
        _rlocation(ctx, ctx.label.package + "/sub"),
    )
    asserts.true(env, expected in text, "expected %s in: %r" % (expected, text))
    return analysistest.end(env)

a_test_reaching_a_model_elsewhere_adds_its_folder_test = analysistest.make(
    _a_test_reaching_a_model_elsewhere_adds_its_folder,
    config_settings = _WITH_STUB_TOOLCHAIN,
    attrs = {
        "test": attr.label(
            allow_single_file = True,
            mandatory = True,
            doc = "The same `.mldatx` the target under test runs.",
        ),
        "with_deps": attr.bool(doc = "Whether the target reaches the model through `deps`."),
    },
)

def _a_project_adds_no_folder(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)

    # The project's path decides; the far model's folder must not be added above it.
    far = ctx.label.package + "/sub'"
    asserts.false(env, far in text, "expected no %s in: %r" % (far, text))
    return analysistest.end(env)

a_project_adds_no_folder_test = analysistest.make(
    _a_project_adds_no_folder,
    config_settings = _WITH_STUB_TOOLCHAIN,
)

def _a_toml_project_is_opened_from_its_file(ctx):
    env = analysistest.begin(ctx)
    text = _matlab_text(env)
    expected = "run_simulink_test('%s', '%s')" % (
        _rlocation(ctx, ctx.file.test.short_path),
        _rlocation(ctx, ctx.label.package + "/matlab.toml"),
    )
    asserts.true(env, expected in text, "expected %s in: %r" % (expected, text))
    return analysistest.end(env)

a_toml_project_is_opened_from_its_file_test = analysistest.make(
    _a_toml_project_is_opened_from_its_file,
    config_settings = _WITH_STUB_TOOLCHAIN,
    attrs = {
        "test": attr.label(
            allow_single_file = True,
            mandatory = True,
            doc = "The same `.mldatx` the target under test runs.",
        ),
    },
)

# ---------------------------------------------------------------------------
# Fixtures and the suite
# ---------------------------------------------------------------------------

def _fixtures():
    """The stub toolchain, the placeholder inputs, and the targets under test.

    Declared here rather than in the BUILD file so the suite stays one loaded symbol like
    its neighbours, and so the fixture graph and the expectations that describe it cannot
    drift apart across two files.

    A three-level model hierarchy — `leaf` referenced by `mid` referenced by `top` — is
    the smallest one in which a dependency-first order is distinguishable from any other,
    and in which a transitive closure is distinguishable from a direct one. Each model has
    a distinct name because `simulink_build` refuses a closure with two cache files under
    one name, that being exactly the collision the order settles.
    """
    matlab_toolchain(
        name = "stub_matlab",
        release = "R0000a",
        launcher_posix = "//matlab/private/launcher:matlab_launcher",
        launcher_windows = "//matlab/private/launcher:matlab_launcher_ps1",
        tags = ["manual"],
    )

    # No `exec_compatible_with`: see the module docstring. Not `manual`, because
    # `--extra_toolchains` names it directly and toolchain resolution is not a wildcard.
    native.toolchain(
        name = "stub_matlab_toolchain",
        toolchain = ":stub_matlab",
        toolchain_type = "//matlab:toolchain_type",
    )

    for out in ["leaf.slx", "mid.slx", "top.slx", "leaf_data.mat", "harness.mldatx", "near.slx", "sub/far.slx", "P.prj", "matlab.toml"]:
        native.genrule(
            name = out.replace(".", "_").replace("/", "_") + "_placeholder",
            outs = [out],
            # Never executed: `manual` keeps these out of every wildcard, and an analysis
            # test builds nothing. The content only has to be something both shells can
            # write, because the extension is the only thing any rule here looks at.
            cmd = "echo placeholder > $@",
            cmd_bat = "echo placeholder > $@",
            tags = ["manual"],
        )

    simulink_build(
        name = "leaf_sim",
        srcs = ["leaf_data.mat"],
        model = "leaf.slx",
        tags = ["manual"],
    )
    simulink_build(
        name = "mid_sim",
        model = "mid.slx",
        tags = ["manual"],
        deps = [":leaf_sim"],
    )
    simulink_build(
        name = "top_sim",
        model = "top.slx",
        tags = ["manual"],
        deps = [":mid_sim"],
    )

    # A model in another folder, reached through `deps` and through `data`.
    simulink_build(
        name = "far_sim",
        model = "sub/far.slx",
        tags = ["manual"],
    )
    simulink_build(
        name = "near_sim",
        model = "near.slx",
        tags = ["manual"],
        deps = [":far_sim"],
    )
    simulink_test(
        name = "suite_with_far_deps",
        tags = ["manual"],
        test = "harness.mldatx",
        deps = [":far_sim"],
    )
    simulink_test(
        name = "suite_with_far_data",
        data = ["sub/far.slx"],
        tags = ["manual"],
        test = "harness.mldatx",
    )

    # The same two, in a project.
    simulink_build(
        name = "near_sim_in_project",
        model = "near.slx",
        project = "P.prj",
        tags = ["manual"],
        deps = [":far_sim"],
    )
    simulink_test(
        name = "suite_with_far_data_in_project",
        data = ["sub/far.slx"],
        project = "P.prj",
        tags = ["manual"],
        test = "harness.mldatx",
    )
    simulink_test(
        name = "suite_in_toml_project",
        data = ["sub/far.slx"],
        project = "matlab.toml",
        tags = ["manual"],
        test = "harness.mldatx",
    )

    simulink_test(
        name = "suite_without_deps",
        tags = ["manual"],
        test = "harness.mldatx",
    )

    # ONE `deps` entry, TWO staged files: `mid_sim`'s closure carries `leaf_sim`'s cache
    # file as well as its own, so this fixture is also what shows the consumer staging a
    # model it never names.
    simulink_test(
        name = "suite_with_deps",
        tags = ["manual"],
        test = "harness.mldatx",
        deps = [":mid_sim"],
    )

def simbuild_test_suite(name):
    """Declares the fixtures, every test above, and the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    _fixtures()

    # `partial.make` because an analysis test cannot be instantiated bare: it needs the
    # target it examines. Otherwise the same `unittest.suite` the sibling suites use, so
    # the generated target names stay `<name>_test_<i>` throughout this package.
    unittest.suite(
        name,
        partial.make(
            one_output_named_after_the_model_test,
            target_under_test = ":leaf_sim",
        ),
        partial.make(
            statement_calls_the_simbuild_runner_test,
            target_under_test = ":leaf_sim",
        ),
        partial.make(
            transitive_slxc_is_dependency_first_test,
            target_under_test = ":top_sim",
        ),
        partial.make(
            source_closure_reaches_the_bottom_test,
            target_under_test = ":top_sim",
        ),
        partial.make(
            a_test_without_deps_is_unchanged_test,
            target_under_test = ":suite_without_deps",
            test = "harness.mldatx",
        ),
        partial.make(
            a_test_with_deps_bakes_in_the_cell_array_test,
            target_under_test = ":suite_with_deps",
            test = "harness.mldatx",
        ),
        partial.make(
            a_dependency_elsewhere_adds_its_folder_test,
            target_under_test = ":near_sim",
        ),
        partial.make(
            a_test_reaching_a_model_elsewhere_adds_its_folder_test,
            target_under_test = ":suite_with_far_deps",
            test = "harness.mldatx",
            with_deps = True,
        ),
        partial.make(
            a_test_reaching_a_model_elsewhere_adds_its_folder_test,
            target_under_test = ":suite_with_far_data",
            test = "harness.mldatx",
            with_deps = False,
        ),
        partial.make(a_project_adds_no_folder_test, target_under_test = ":near_sim_in_project"),
        partial.make(a_project_adds_no_folder_test, target_under_test = ":suite_with_far_data_in_project"),
        partial.make(a_project_adds_no_folder_test, target_under_test = ":suite_in_toml_project"),
        partial.make(
            a_toml_project_is_opened_from_its_file_test,
            target_under_test = ":suite_in_toml_project",
            test = "harness.mldatx",
        ),
    )
