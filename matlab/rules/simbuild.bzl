# Copyright 2026 The MathWorks, Inc.

"""simulink_build — build a model's model-reference simulation target, captured as its `.slxc`.

Runs `slbuild(model, 'ModelReferenceSimTarget')` for one model in a hermetic action and
declares the Simulink cache file it leaves behind as the target's single output. See
`docs/rules.md` for the user-facing reference.

What the target produces:

  * `<name>/<model>.slxc` — ONE file, this model's Simulink cache file, holding the
    **model-reference simulation target**: the compiled `<model>_msf` MEX that a parent
    model must have in place before it can simulate a Model block that references this
    model in **Accelerator** mode. Building that MEX is the expensive part of such a
    simulation's first run.

**What consumes it: `simulink_test`'s `deps`.** The test stages every `.slxc` it is given
into the cache folder the suite runs against, and Simulink restores the compiled
simulation target out of it instead of building it. A `.slxc` only ever substitutes for a
build artifact that is MISSING — it is not part of Simulink's rebuild checksums, which
travel in the build folder — so staging one can save the build and cannot change what the
test observes. An entry Simulink declines to restore from costs the saving, nothing else.

**The artifact is release, platform AND compiler specific.** `slxcinfo` shows the key
Simulink matches on: `Model | Release | Platform | Target | Compiler` — e.g.
`Platform = "win64"`, `Compiler = "Microsoft Visual C++ 2022 (C) v17.0"`. A file built on
Windows will not serve a Linux run, and one built against a different C compiler will not
serve this one. Bazel's action key carries the MATLAB release and the exec platform but
NOT the compiler's identity, so on a shared cache spanning machines that disagree about
their compiler a hit can hand over a file the consumer cannot use. That degrades to
"Simulink builds it anyway"; it does not produce a wrong result.

**The action needs a C compiler on the machine — or in the image — that runs it.**
`ModelReferenceSimTarget` needs no Coder license, but it does compile and link a MEX. The
images `tools/docker/` builds include gcc/g++. On native Windows the action's hermetic env
hides an installed MSVC from `mex`, so a `simulink_build` target fails there; run these
where `mex -setup` finds a supported compiler inside the action. Without
one MATLAB's own diagnostic is `<model>_msf.mexw64 did not exist.  Failed to build.`,
which reads like a missing output rather than a missing toolchain, so the runner replaces
it with a message naming the compiler.

**Only a model that builds a simulation target is worth a target.** Not every model does,
and the mode a parent references it in does not decide it — a model referenced in Normal
mode still builds one. When a model builds none, its `.slxc` holds only
`Target = "Variable usage information"`, `Platform = "all"` — nothing a simulation can be
spared by, and consulting it is not free. The runner therefore ASSERTS the
simulation-target payload is present and fails loudly rather than shipping a file worth
nothing, so declaring a useless target is a build error and not a silent slowdown.

**Model references: `deps`.** A referenced model that itself references models gets its
own `simulink_build` target, and the model above it names that target in `deps`:

    simulink_build(name = "inner_sim", model = "inner.slx",
                   srcs = ["inner_data.mat"])
    simulink_build(name = "outer_sim", model = "outer.slx",
                   deps = [":inner_sim"])

Every transitive dependency's `.slxc` is staged into this action's cache folder before
`slbuild` runs, so this build restores those models' simulation targets instead of
rebuilding them. `srcs` then holds only what the model itself reaches: a `deps` edge
carries the dependency's `model` and its `srcs` along, so `outer_sim` names neither
`inner.slx` nor the MAT-file behind its model workspace.

**This rule does not generate code and is not a step towards `simulink_codegen`.** The two
build different artifacts for different consumers: this one a simulation target for a
simulation, `simulink_codegen` a coder target whose output is C. A `.slxc` buys code
generation nothing, because that build's rebuild checksums live inside the captured output
tree it already carries, so there is never a missing artifact for a cache file to stand in
for.

**The compilation mode is not in the action key**; the rule pins `-c` for its own
configuration. Under a non-default `-c` the output stays in the default output directory,
where `bazel-bin/` does not reach it.

**`project` opens a MATLAB project first**, so a model that relies on the project's path
folders for a data dictionary, a block library or a `Simulink.ConfigSetRef` resolves them
as it does in the desktop. Without it those lookups fail as WARNINGS and the simulation
target is built from a model loaded against defaults.
"""

load("//matlab/rules/internal:action.bzl", "run_matlab_action")
load("//matlab/rules/internal:cfg.bzl", "pin_compilation_mode")
load("//matlab/rules/internal:launcher.bzl", "EXEC_OS_ATTR")
load("//matlab/rules/internal:model_path.bzl", "model_folders")
load("//matlab/rules/internal:project.bzl", "PROJECT_HELPER_ATTR", "project_definition")
load("//matlab/rules/internal:setup.bzl", "setup_attr", "setup_script")

# Carries the target's output so a consumer — `simulink_test`, or another
# `simulink_build` above this one — finds it without re-deriving output paths.
SimulinkBuildInfo = provider(
    doc = "The model-reference simulation target built by a simulink_build target, " +
          "transported as the model's Simulink cache file.",
    fields = {
        "slxc": "File: this model's .slxc, holding its model-reference simulation target.",
        "model": "File: the model this target built.",
        "transitive_slxc": "depset[File]: this target's .slxc plus every dependency's, " +
                           "postorder. INCLUSIVE of this target's own, so a consumer " +
                           "stages exactly this depset and nothing else.",
        "source_closure": "depset[File]: this target's model and srcs, plus the same " +
                          "from every dependency. A consumer adds these to its action " +
                          "inputs.",
    },
)

def _slxc_basename(model):
    """`<model>.slxc` for a model File — the name Simulink looks the cache file up by.

    Derived from the model's own basename rather than from the target name, because the
    lookup is by MODEL name: a file called anything else is not consulted, whatever
    directory it sits in.
    """
    return model.basename[:-(len(model.extension) + 1)] + ".slxc"

def _simbuild_statement(ctx, slxc, staged_slxc, project_file, setup_file, model_dirs):
    """Build the single MATLAB statement the launcher runs (argv[1]).

    Same contract as matlab_run. Points at the simbuild runner and passes the model and
    the declared output file by execroot-relative path.

    `staged_slxc` are the dependency cache files to copy into the action's cache folder
    before building, joined with `;` (a semicolon cannot appear in a Bazel exec path, so
    no escaping is needed). `project_file` is the `.prj` when the model belongs to a
    MATLAB project, else the empty string.

    `setup_file` is appended only when the target has one, so the statement, and the
    action key, stay as they are for a target that does not use it. `model_dirs`, the
    folders of files found by name outside the model's own, likewise, behind a filled
    setup slot.
    """
    runner = ctx.file._runner
    statement = ("addpath('{runner_dir}'); " +
                 "simbuild('{model}', '{out}', '{staged}', '{project}'").format(
        runner_dir = runner.dirname,
        model = ctx.file.model.path,
        out = slxc.path,
        staged = ";".join([f.path for f in staged_slxc]),
        project = project_file.path if project_file else "",
    )
    if setup_file or model_dirs:
        statement += ", '{}'".format(setup_file.path if setup_file else "")
    if model_dirs:
        statement += ", '{}'".format(";".join(model_dirs))
    return statement + ")"

def _staged_dependency_slxc(ctx):
    """Every transitive `deps` entry's cache file, dependency-first.

    `postorder` puts a dependency ahead of the target that depends on it, so a model two
    levels down is restored before the model that references it — the order Simulink would
    build them in, and the order that decides the winner when two staged files land on one
    path in the cache folder.

    `transitive_slxc` already includes each dependency's OWN `.slxc`, so this is the
    transitive union and nothing is added directly.
    """
    return depset(
        transitive = [dep[SimulinkBuildInfo].transitive_slxc for dep in ctx.attr.deps],
        order = "postorder",
    )

def _check_one_slxc_per_model(ctx, staged_slxc, slxc):
    """Fail when two cache files in this closure are for the same model.

    Everything staged goes into ONE cache folder, and Simulink finds a cache file by model
    name, so two files both named `<model>.slxc` mean one silently overwrites the other and
    `postorder` alone decides which. The model this target is building has the same
    problem: a staged file under its own name would be restored as this build's answer,
    and the declared output would be a copy of a dependency's rather than something this
    action produced.
    """
    seen = {slxc.basename: slxc.path}
    for f in staged_slxc:
        if f.basename in seen:
            fail(("%s: two Simulink cache files in this dependency closure are both " +
                  "named %s, so staging both into one cache folder lets one silently " +
                  "overwrite the other:\n  %s\n  %s\nKeep one `simulink_build` target " +
                  "per model in a closure, and do not name a target that builds this " +
                  "same model in `deps`.") %
                 (str(ctx.label), f.basename, seen[f.basename], f.path))
        seen[f.basename] = f.path

def _simulink_build_impl(ctx):
    toolchain = ctx.toolchains["//matlab:toolchain_type"].matlabinfo

    # The BASENAME is fixed at `<model>.slxc` — Simulink looks the file up by model name,
    # so renaming it to the target would make it invisible to the restore. The
    # target-named SUBDIRECTORY is what keeps two targets in one package from declaring
    # the same output path: bazel-bin/<pkg>/<name>/<model>.slxc.
    slxc = ctx.actions.declare_file(
        ctx.label.name + "/" + _slxc_basename(ctx.file.model),
    )

    staged = _staged_dependency_slxc(ctx)
    staged_slxc = staged.to_list()
    _check_one_slxc_per_model(ctx, staged_slxc, slxc)

    project_file, project_files = project_definition(ctx)
    setup_file = setup_script(ctx, "srcs")
    setup_files = [setup_file] if setup_file else []

    # A dependency's MODEL FILE travels with its cache file: restoring the referenced
    # model's simulation target spares the BUILD, but loading the parent still resolves
    # the Model block, so the referenced `.slx` — and whatever IT reads — has to be in
    # the sandbox too.
    own_sources = [ctx.file.model] + ctx.files.srcs
    source_closure = depset(
        direct = own_sources,
        transitive = [dep[SimulinkBuildInfo].source_closure for dep in ctx.attr.deps],
    )

    run_matlab_action(
        ctx,
        toolchain = toolchain,
        statement = _simbuild_statement(
            ctx,
            slxc,
            staged_slxc,
            project_file,
            setup_file,
            model_folders(
                ctx.file.model.path,
                [f.path for f in source_closure.to_list()],
                project_file,
            ),
        ),
        direct_inputs = [
            ctx.file._runner,
            ctx.file._project_helper,
        ] + source_closure.to_list() + staged_slxc + project_files + setup_files,
        outputs = [slxc],
        # The mnemonic stays in the `Matlab*` family even though the rule is
        # `simulink_build`: it is what `--strategy=` and `--modify_execution_info=`
        # select, so renaming it would silently break an existing flag.
        mnemonic = "MatlabSimBuild",
        progress_message = "Building simulation target for %s" % ctx.file.model.short_path,
    )

    return [
        DefaultInfo(files = depset([slxc])),
        SimulinkBuildInfo(
            slxc = slxc,
            model = ctx.file.model,
            # Own file LAST under `postorder`, which is what makes this depset directly
            # stageable by a consumer: dependencies first, then the model above them.
            transitive_slxc = depset(
                direct = [slxc],
                transitive = [staged],
                order = "postorder",
            ),
            source_closure = source_closure,
        ),
    ]

simulink_build = rule(
    implementation = _simulink_build_impl,
    attrs = dict(EXEC_OS_ATTR, **dict(PROJECT_HELPER_ATTR, **dict(setup_attr("srcs"), **{
        "model": attr.label(
            allow_single_file = [".slx", ".mdl"],
            mandatory = True,
            doc = "The Simulink model whose model-reference simulation target to " +
                  "build (.slx / .mdl). One model per target — there is no list " +
                  "form.\n\n" +
                  "NOTHING ABOUT HOW THE MODEL IS REFERENCED IS INFERRED. This rule " +
                  "never opens the parent model, so declaring a target is the " +
                  "statement that some consumer wants this model's simulation " +
                  "target. A model with no simulation target to capture fails the " +
                  "action rather than producing a cache file that would save a " +
                  "consumer nothing.",
        ),
        "srcs": attr.label_list(
            allow_files = True,
            doc = "What THIS model itself reaches, and nothing a dependency already " +
                  "covers: .sldd, initialization/parameter .m, block libraries, and " +
                  "any custom code the model registers. A referenced model goes in " +
                  "`deps` as a target instead, which brings its `.slx` and its own " +
                  "`srcs` along. Only declared files reach the action.",
        ),
        "deps": attr.label_list(
            providers = [SimulinkBuildInfo],
            doc = "The `simulink_build` targets for the models THIS model " +
                  "references directly. Their cache files — and those of everything " +
                  "their own `deps` reached — are staged into this action's cache " +
                  "folder in dependency-first order, so this build restores those " +
                  "models' simulation targets instead of rebuilding them.\n\n" +
                  "Each dependency's `model` and `srcs` come along too, so a " +
                  "referenced model's `.slx` and data files are declared once, by the " +
                  "target that builds them.\n\n" +
                  "A model referenced in Normal mode needs no target here: it has no " +
                  "simulation target, and a target for it would fail.",
        ),
        "project": attr.label(
            allow_files = True,
            doc = "The MATLAB project this model belongs to: its `.prj` file and the " +
                  "`resources/` tree that defines it, as one `filegroup` over both.\n\n" +
                  "    filegroup(\n" +
                  "        name = \"project\",\n" +
                  "        srcs = [\"MyProject.prj\", \"tools/prjCleanup.m\"] + " +
                  "glob([\"resources/**\"]),\n" +
                  "    )\n\n" +
                  "A project defined by a `matlab.toml` (R2026b and newer) names " +
                  "that file in place of the `.prj` and `resources/`.\n\n" +
                  "Declare the startup and shutdown scripts the project runs, as " +
                  "above; an undeclared shutdown script makes MATLAB print " +
                  "`Problem encountered closing project` as it exits, after the " +
                  "action has already succeeded.\n\n" +
                  "The runner opens the project before it loads the model, so its " +
                  "folders are on the MATLAB path and its startup code has run: a " +
                  "model whose data dictionary lives in a `data/` subfolder, or whose " +
                  "active configuration is a `Simulink.ConfigSetRef` into a shared " +
                  "dictionary, resolves them as it does in the desktop. Without it " +
                  "those lookups fail as WARNINGS and the simulation target is built " +
                  "from a model loaded against defaults.\n\n" +
                  "THIS DOES NOT REPLACE `srcs` — the action reads only what Bazel " +
                  "puts in the sandbox. The project decides where MATLAB LOOKS. " +
                  "Undeclared project files are simply absent, which the project " +
                  "tolerates.\n\n" +
                  "Give every target in one project the same label. The project's own " +
                  "cache folder setting is overridden after it opens, so the cache " +
                  "file still lands in this target's output.",
        ),
        "_runner": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:simbuild.m",
            doc = "The MATLAB simulation-target entry point invoked in the action.",
        ),
    }))),
    # As in simulink_codegen: what this action produces is decided by the model and the
    # MATLAB release, never by Bazel's `-c`, so the compilation mode must not sit in the
    # action key — flipping `-c opt` would otherwise re-run a licensed, minutes-long
    # compile for a byte-identical answer.
    cfg = pin_compilation_mode,
    toolchains = ["//matlab:toolchain_type"],
    provides = [SimulinkBuildInfo],
    doc = "Build a Simulink model's model-reference simulation target, captured as " +
          "the model's `.slxc`, for `simulink_test` to stage so the suite restores " +
          "the compiled target instead of building it. Release, platform and " +
          "compiler specific, and it needs a C compiler where the action runs.",
)
