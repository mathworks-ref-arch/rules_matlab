# Copyright 2026 The MathWorks, Inc.

"""simulink_codegen — generate code from a Simulink model into a tree artifact.

Runs code generation for a single model in a hermetic action and captures the result
exactly as Simulink produced it. See `docs/rules.md` for the user-facing reference.

What the target produces:

  * `<name>/` — a **tree artifact** that IS the code generation folder, in its
    natural layout: `<model>_<target>_rtw/`, `slprj/` for referenced models and
    shared utilities, the generated makefile, the build metadata, and the HTML
    report if the model asks for one. Nothing is filtered, renamed or flattened.

    Plus one reserved subdirectory, `_matlabroot/`, holding the installation sources
    code generation referenced in place (`rt_nonfinite.c`, `rt_main.c`, `ext_work.h`
    and friends) at their matlabroot-relative paths, reported against the `codegen`
    anchor with `category: "matlabroot"`. No MATLAB installation is needed to compile
    the output; custom code the model registers stays in your source tree.

  * `<name>_buildinfo.json` — the build described as data: the preprocessor defines,
    the configuration tokens, the model-reference graph, the dependency closure, and
    the include directories. Every path is relative to a named anchor (`codegen`,
    `workspace`) and never absolute.

  * `<name>_facts.bzl` — the same facts as a loadable Starlark module,
    `FACTS = struct(...)`, to be **copied into your source tree and committed**, since
    `cc_library` needs `File` objects at analysis time. Read it through the helpers in
    `codegen_facts.bzl` rather than by indexing fields, and see
    `simulink_codegen_facts_update` for the copy step.

**The committed facts file is gated, not trusted.** Once `committed_facts` names it — the
macro sets that when you pass `facts` — a validation action fails the build when it no
longer matches what this build wrote, naming the refresh command and
`--run_validations=false` — which that command needs, because the gate runs for everything
depending on this target, its own remedy included.

**The compilation mode is not in the action key**; the rule pins `-c` for its own
configuration. Under a non-default `-c` the outputs stay in the default output directory,
where `bazel-bin/` does not reach them; `docs/rules.md` gives the `cquery` that finds
them.

**The model's Configuration Parameters are the control surface** for what gets generated
— an example `main()`, an HTML report, the target language, ARXML or A2L. No attribute
here duplicates a model setting and the rule never writes back to the model. The one
setting it depends on is "Generate code only" (`GenCodeOnly`), which must be on; the
runner fails with a message naming it. See `docs/rules.md` for the recommended
configuration.

**Model references: `deps`.** A referenced model gets its own target with
`code_target = "model_reference"`, and the model that references it names that target
in `deps`:

    simulink_codegen(name = "shared_util_code", model = "shared_util.slx",
                   srcs = ["shared_util_data.mat"],
                   code_target = "model_reference")
    simulink_codegen(name = "model_a_code", model = "model_a.slx",
                   code_target = "model_reference", deps = [":shared_util_code"])
    simulink_codegen(name = "model_top_code", model = "model_top.slx",
                   srcs = ["model_params.sldd"],
                   deps = [":model_a_code", ":model_b_code"])

`srcs` then holds only what the model itself reaches: a `deps` edge carries the
dependency's `model` and its `srcs` as well as its generated code, so `model_top_code`
names neither `model_a.slx` nor — two levels down — `shared_util.slx` or the MAT-file
behind its model workspace.

Each action stages every transitive dependency's captured tree into its own code
generation folder before running `slbuild`, so Simulink's up-to-date check skips those
models — `Model reference code generation target for shared_util is up to date`. Staged
files are removed again before the tree is captured, so each target's outputs hold only
what it generated itself.

**`code_target` picks which target `slbuild` builds.** A top model lands in
`<model>_<target>_rtw/`, a referenced model in `slprj/<target>/<model>/`, and the first
does not satisfy a dependency on the second. The same model can be a top model in one
target and a referenced model in another.

**`project` opens a MATLAB project first**, so a model that relies on the project's path
folders for a data dictionary, a block library or a `Simulink.ConfigSetRef` resolves them
as it does in the desktop. Without it those lookups fail as WARNINGS and code generation
proceeds against defaults.
"""

load("//matlab/rules/internal:action.bzl", "run_matlab_action")
load("//matlab/rules/internal:cfg.bzl", "pin_compilation_mode")
load("//matlab/rules/internal:facts_gate.bzl", "declare_facts_drift_gate")
load(
    "//matlab/rules/internal:facts_name.bzl",
    "FACTS_NAME_ATTR",
    _facts_file_name = "facts_file_name",
    _facts_name_problem = "facts_name_problem",
)
load("//matlab/rules/internal:launcher.bzl", "EXEC_OS_ATTR", "exec_is_windows")
load("//matlab/rules/internal:model_path.bzl", "model_folders")
load("//matlab/rules/internal:project.bzl", "PROJECT_HELPER_ATTR", "project_definition")
load("//matlab/rules/internal:setup.bzl", "setup_attr", "setup_script")
load("//matlab/rules/internal:suffixes.bzl", "UPDATE_FACTS_SUFFIX")

# Carries the target's outputs so tooling, tests and code-generating scripts find them
# without re-deriving output paths.
SimulinkCodegenInfo = provider(
    doc = "Generated code and build facts from a simulink_codegen target.",
    fields = {
        "gen_dir": "File: the tree artifact holding the code generation folder, " +
                   "in its natural layout.",
        "facts": "File: the JSON document describing the build — defines, " +
                 "configuration tokens, model references, dependency closure and " +
                 "include directories, with every path anchor-relative.",
        "facts_bzl": "File: the same facts as a loadable Starlark module " +
                     "(`FACTS = struct(...)`), for committing to the source tree so " +
                     "the file list is available at analysis time.",
        "code_target": "string: which target code generation built — `top_model` " +
                       "or `model_reference`. A dependent target checks this.",
        "transitive_gen_dirs": "depset[File]: the captured trees of this target's " +
                               "own dependencies, transitively, in dependency-first " +
                               "order. A dependent stages these plus `gen_dir`.",
        "source_closure": "depset[File]: this target's model and `srcs`, plus the " +
                          "same from every target it depends on. A dependent adds " +
                          "these to its action inputs.",
    },
)

# Re-exported so `matlab/defs.bzl` — which is outside //matlab/rules and must not load
# from internal/ — can name and screen the facts file the same way this rule does.
facts_file_name = _facts_file_name
facts_name_problem = _facts_name_problem

# Which `slbuild` target to build. These are the rule's own names for a position in the
# build graph, not MATLAB's; the runner translates.
_TOP_MODEL = "top_model"
_MODEL_REFERENCE = "model_reference"

def _codegen_statement(ctx, gen_dir, facts, facts_bzl, staged_dirs, project_file, setup_file, model_dirs):
    """Build the single MATLAB statement the launcher runs (argv[1]).

    Same contract as matlab_run. Points at run_simulink_codegen.m and passes the model, the
    declared output directory and both facts files by execroot-relative path, plus the
    label, which the generated Starlark names in its header.

    `staged_dirs` are the dependency trees to copy in before generating, joined with `;`
    (a semicolon cannot appear in a Bazel exec path, so no escaping is needed).
    `project_file` is the `.prj` or `matlab.toml` when the model belongs to a MATLAB
    project, else the
    empty string.

    `setup_file` is appended only when the target has one — hence the unclosed
    parenthesis below — so the statement, and the action key, stay as they are for a
    target that does not use it. `model_dirs`, the folders of files found by name outside
    the model's own, likewise, behind a filled setup slot.
    """
    runner = ctx.file._runner
    statement = ("addpath('{runner_dir}'); " +
                 "run_simulink_codegen('{model}', '{out}', '{facts}', '{facts_bzl}', '{label}', " +
                 "'{code_target}', '{staged}', '{project}'").format(
        runner_dir = runner.dirname,
        model = ctx.file.model.path,
        out = gen_dir.path,
        facts = facts.path,
        facts_bzl = facts_bzl.path,
        # Not str(ctx.label), which under Bzlmod renders the main repo as "@@//pkg:name".
        # The header is a command to type, so it needs the plain "//pkg:name" form.
        label = "//{}:{}".format(ctx.label.package, ctx.label.name),
        code_target = ctx.attr.code_target,
        staged = ";".join([d.path for d in staged_dirs]),
        project = project_file.path if project_file else "",
    )
    if setup_file or model_dirs:
        statement += ", '{}'".format(setup_file.path if setup_file else "")
    if model_dirs:
        statement += ", '{}'".format(";".join(model_dirs))
    return statement + ")"

def _staged_dependency_trees(ctx):
    """The captured trees of every transitive `deps` entry, dependency-first.

    `postorder` puts a dependency ahead of the target that depends on it, so the runner
    stages `shared_util` before `model_a` — the order Simulink itself writes them in, and
    the one that decides a path two dependencies both produce
    (`slprj/<target>/_sharedutils/`).
    """
    for dep in ctx.attr.deps:
        info = dep[SimulinkCodegenInfo]
        if info.code_target != _MODEL_REFERENCE:
            fail(("%s: dependency %s was generated as a %r, which cannot satisfy a " +
                  "model-reference dependency — a top model's code lands in " +
                  "`<model>_<target>_rtw/` and a referenced model's in " +
                  "`slprj/<target>/<model>/`, so the files this build looks for are " +
                  "not there. Set `code_target = \"%s\"` on %s.") %
                 (str(ctx.label), str(dep.label), info.code_target, _MODEL_REFERENCE, str(dep.label)))

    return depset(
        direct = [dep[SimulinkCodegenInfo].gen_dir for dep in ctx.attr.deps],
        transitive = [dep[SimulinkCodegenInfo].transitive_gen_dirs for dep in ctx.attr.deps],
        order = "postorder",
    )

def _simulink_codegen_impl(ctx):
    toolchain = ctx.toolchains["//matlab:toolchain_type"].matlabinfo

    # Named after the target, so the output path reads as the code generation folder it
    # is: bazel-bin/<pkg>/<name>/<model>_ert_rtw/...
    gen_dir = ctx.actions.declare_directory(ctx.label.name)
    facts = ctx.actions.declare_file(ctx.label.name + "_buildinfo.json")

    # `facts_name` renames the loadable rendering only. The JSON stays named after the
    # target, since nothing loads it and nothing compares it.
    if ctx.attr.facts_name:
        problem = _facts_name_problem(ctx.attr.facts_name, ctx.label.name)
        if problem:
            fail("%s: facts_name = %r %s." % (str(ctx.label), ctx.attr.facts_name, problem))
    facts_bzl = ctx.actions.declare_file(
        _facts_file_name(ctx.attr.facts_name, ctx.label.name),
    )

    staged = _staged_dependency_trees(ctx)
    staged_dirs = staged.to_list()

    project_file, project_files = project_definition(ctx)
    setup_file = setup_script(ctx, "srcs")
    setup_files = [setup_file] if setup_file else []

    # A dependency's MODEL FILE travels with its generated code: staging the code makes
    # `slbuild` skip regenerating a referenced model, but loading the parent still resolves
    # the Model block, so the referenced `.slx` — and whatever IT reads — has to be in the
    # sandbox too.
    own_sources = [ctx.file.model] + ctx.files.srcs
    source_closure = depset(
        direct = own_sources,
        transitive = [dep[SimulinkCodegenInfo].source_closure for dep in ctx.attr.deps],
    )

    run_matlab_action(
        ctx,
        toolchain = toolchain,
        statement = _codegen_statement(
            ctx,
            gen_dir,
            facts,
            facts_bzl,
            staged_dirs,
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
            ctx.file._packngo_helper,
            ctx.file._facts_helper,
            ctx.file._project_helper,
        ] + source_closure.to_list() + staged_dirs + project_files + setup_files,
        outputs = [gen_dir, facts, facts_bzl],
        # The mnemonic stays in the `Matlab*` family even though the rule is
        # `simulink_codegen`: it is what `--strategy=` and `--modify_execution_info=`
        # select, so renaming it would silently break an existing flag.
        mnemonic = "MatlabCodegen",
        progress_message = "Generating code from %s" % ctx.file.model.short_path,
    )

    providers = [
        DefaultInfo(files = depset([gen_dir, facts, facts_bzl])),
        SimulinkCodegenInfo(
            gen_dir = gen_dir,
            facts = facts,
            facts_bzl = facts_bzl,
            code_target = ctx.attr.code_target,
            transitive_gen_dirs = staged,
            source_closure = source_closure,
        ),
    ]

    # The drift gate, when there is a committed copy to compare against. On a first run
    # there is none and the build must go through, which is how the file gets created.
    if ctx.file.committed_facts:
        marker = declare_facts_drift_gate(
            ctx,
            generated = facts_bzl,
            committed = ctx.file.committed_facts,
            dest = ctx.file.committed_facts.short_path,
            update_label = "//{}:{}{}".format(
                ctx.label.package,
                ctx.label.name,
                UPDATE_FACTS_SUFFIX,
            ),
            is_windows = exec_is_windows(ctx),
        )
        providers.append(OutputGroupInfo(_validation = depset([marker])))
    return providers

simulink_codegen = rule(
    implementation = _simulink_codegen_impl,
    # EXEC_OS_ATTR twice over: it picks the launcher this rule's MATLAB action runs, and
    # whether the drift gate's comparison script is a `.cmd` or a `.sh`.
    attrs = dict(EXEC_OS_ATTR, **dict(PROJECT_HELPER_ATTR, **dict(setup_attr("srcs"), **dict(FACTS_NAME_ATTR, **{
        "model": attr.label(
            allow_single_file = [".slx", ".mdl"],
            mandatory = True,
            doc = "The Simulink model to generate code from (.slx / .mdl). Its " +
                  "Configuration Parameters decide what is generated. One model " +
                  "per target — there is no list form.",
        ),
        "srcs": attr.label_list(
            allow_files = True,
            doc = "What THIS model itself reaches, and nothing a dependency " +
                  "already covers: .sldd, initialization/parameter .m, code " +
                  "generation templates, libraries, and any custom code the model " +
                  "registers. A referenced model goes in `deps` as a target " +
                  "instead, which brings its `.slx` and its own `srcs` along. " +
                  "Only declared files reach the action.",
        ),
        "deps": attr.label_list(
            providers = [SimulinkCodegenInfo],
            doc = "The `simulink_codegen` targets for the models THIS model " +
                  "references directly, each with `code_target = " +
                  "\"model_reference\"`. Their generated code — and everything " +
                  "their own `deps` reached — is staged into this action's code " +
                  "generation folder, so `slbuild` generates only this model and " +
                  "this target's outputs hold only what it generated itself.\n\n" +
                  "Each dependency's `model` and `srcs` come along too, so a " +
                  "referenced model's `.slx` and data files are declared once, by the " +
                  "target that generates them.",
        ),
        "code_target": attr.string(
            default = _TOP_MODEL,
            values = [_TOP_MODEL, _MODEL_REFERENCE],
            doc = "Which `slbuild` target to build. `top_model` (the default) " +
                  "builds the model as a standalone program or component, into " +
                  "`<model>_<target>_rtw/`. `model_reference` builds it as a " +
                  "referenced model, into `slprj/<target>/<model>/`, which is the " +
                  "only form another model's build can consume — so every target " +
                  "named in some other target's `deps` needs it. The same model may " +
                  "be a top model in one target and a referenced model in another.",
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
                  "folders are on the MATLAB path and its startup code has run: a model " +
                  "whose data dictionary lives in a `data/` subfolder, or whose active " +
                  "configuration is a `Simulink.ConfigSetRef` into a shared dictionary, " +
                  "resolves them as it does in the desktop. Without it those lookups " +
                  "fail as WARNINGS and code generation carries on against defaults:" +
                  "\n\n" +
                  "    Warning: Model 'MyModel' unable to find data dictionary " +
                  "'DD_MyModel.sldd'.\n" +
                  "    Warning: Unable to find configuration set 'csSingleInstance' " +
                  "for the active configuration reference 'Reference'\n\n" +
                  "THIS DOES NOT REPLACE `srcs` — the action reads only what Bazel " +
                  "puts in the sandbox. The project decides where MATLAB LOOKS. " +
                  "Undeclared project files are simply absent, which the project " +
                  "tolerates.\n\n" +
                  "Give every target in one project the same label. The project's own " +
                  "code generation and cache folder settings are overridden after it " +
                  "opens, so generated code still lands in this target's output.",
        ),
        "committed_facts": attr.label(
            allow_single_file = [".bzl"],
            doc = "The committed `<name>_facts.bzl`, for the drift gate: a " +
                  "validation action fails the build when what code generation " +
                  "reports no longer matches this file, naming " +
                  "`<name>.update_facts` and `--run_validations=false` as the " +
                  "remedy.\n\nThe `simulink_codegen` macro sets this for you when you " +
                  "pass `facts`; unset means no gate. It is an input to the " +
                  "comparison only, so editing it re-runs the comparison and not " +
                  "MATLAB.",
        ),
        "_runner": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:run_simulink_codegen.m",
            doc = "The MATLAB entry point invoked in the action.",
        ),
        "_packngo_helper": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:packngo_file_list.m",
            doc = "Helper that computes the dependency closure (no zip), staged " +
                  "next to the runner so the runner's addpath reaches it.",
        ),
        "_facts_helper": attr.label(
            allow_single_file = True,
            default = "//matlab/private/matlab_runner:build_facts.m",
            doc = "Helper that renders the build facts as JSON, staged next to " +
                  "the runner so the runner's addpath reaches it.",
        ),
    })))),
    # Code generation does not depend on `-c`, so its action key must not either, or
    # flipping `-c opt` re-runs a licensed multi-minute action for the same answer. The
    # `cc_*` targets that compile the captured code keep honouring `-c`.
    cfg = pin_compilation_mode,
    toolchains = ["//matlab:toolchain_type"],
    provides = [SimulinkCodegenInfo],
    doc = "Generate code from a Simulink model, captured in its natural layout " +
          "with a JSON description of the build alongside it.",
)
