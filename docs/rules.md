# Rules and providers

Load the public API from `@rules_matlab//matlab:defs.bzl`:

```starlark
load(
    "@rules_matlab//matlab:defs.bzl",
    "matlab_run",
    "matlab_build",
    "matlab_test",
    "simulink_codegen",
    "simulink_codegen_files",
    "matlab_deps",
    "simulink_build",
    "simulink_test",
    "simulink_modeladvisor_test",
)
```

`simulink_codegen_facts_update` is exported too, but `simulink_codegen` declares one for you
as `<name>.update_facts`. The same module exports the
[`codegen_*` helpers](#the-codegen_-facts-helpers).

Every rule that runs MATLAB&reg; uses the same hermetic launcher: an explicit minimal `PATH`,
per-action MATLAB preference/temp/log directories, no inherited host environment. All three
provisioning modes (container/RBE, local-docker, native host) work for every rule — see
[toolchains.md](toolchains.md).

`MLM_LICENSE_TOKEN` flows only through the environment, never a rule attribute — see
[credentials.md](credentials.md#what-ships-is-safe). `simulink_codegen`, `simulink_build` and
`matlab_build` run hermetic build actions and **do not read `--action_env`**.

| Rule | Bazel&trade; command | Needs MATLAB |
|---|---|---|
| `matlab_run` | `bazel run` | yes |
| `matlab_build` | `bazel build` | yes |
| `matlab_test`, `simulink_test`, `simulink_modeladvisor_test` | `bazel test` | yes |
| `simulink_codegen` | `bazel build` | yes |
| `simulink_build` | `bazel build` | yes |
| `matlab_deps` | `bazel run` | yes |
| `simulink_codegen_files` | `bazel build` | no |
| `simulink_codegen_facts_update` | `bazel run` | no |

## `matlab_run`

Runs a MATLAB statement from `bazel run`. Emits a wrapper script; MATLAB launches when
the target is invoked, not at build time.

```starlark
matlab_run(
    name = "hello",
    statement = "disp(version)",
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `statement` | string | MATLAB statement to run. Required. |

## `matlab_build`

Runs a MATLAB statement as a hermetic, cached `bazel build` action producing declared
outputs. Declare `outs` (explicit files) and/or `out_dir` (one tree artifact). At least
one is required.

```starlark
# Explicit output, referenced via $(location out.mat):
matlab_build(
    name = "save_mat",
    statement = "x = 42; save('$(location out.mat)', 'x')",
    outs = ["out.mat"],
)

# Tree artifact for a set of files not known ahead of time, via $(OUT_DIR):
matlab_build(
    name = "gen_many",
    out_dir = "generated",
    statement = "d = '$(OUT_DIR)'; for k = 1:3; save(fullfile(d, sprintf('f%d.mat', k)), 'k'); end",
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `statement` | string | MATLAB statement to run. Required. |
| `srcs` | label_list | Input files staged as action inputs; resolvable via `$(location <src>)`. |
| `outs` | output_list | Predeclared output files, each label-addressable and referenced via `$(location <out>)`. |
| `out_dir` | string | Name of one tree-artifact directory the action fills, referenced via the literal `$(OUT_DIR)`. |

**Placeholder expansion.** `$(location <label>)` / `$(execpath …)` expand to the execroot
path, `$(rootpath …)` to the runfiles-relative path, for both `srcs` and `outs`.
`$(OUT_DIR)` expands to the tree-artifact path. An unexpanded `$(` fails at analysis time.
The path is inserted exactly as it is on disk, without the shell quoting Bazel adds to a
path containing a space or a character such as `(` or `#`, so write the placeholder
inside MATLAB quotes: `'$(location out.mat)'`. The same applies to `$(location …)` in a
`setup` script.

**Keep the statement deterministic** — no wall-clock or hostname baked into outputs — so
cache hits stay correct.

**`-c` does not re-run the statement.** The rule pins its own compilation mode, so a
`-c opt` build is a cache hit. Under a non-default `-c` the outputs stay in the default
output directory and `bazel-bin/` does not reach them; see [Outputs](#outputs).

## `matlab_test`

Runs a MATLAB statement as a Bazel test with an **exit-code-only** verdict: `-batch`
exits nonzero on an uncaught error or failed `assert`. No JUnit output, no separate
runner `.m`.

```starlark
matlab_test(
    name = "unit_tests",
    statement = "results = runtests('mytests'); assertSuccess(results)",
    data = glob(["mytests/**"]),
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `statement` | string | MATLAB statement whose exit code is the verdict. Required. |
| `data` | label_list | Fixtures, `.m` helpers and data staged into the test's runfiles. |

On Linux&reg; and macOS&reg;, keep the BUILD file out of a folder whose path has a space; see
[Test targets in a folder whose path has a space](#test-targets-in-a-folder-whose-path-has-a-space).

## `simulink_codegen`

Runs code generation for **one** Simulink&reg; model as a hermetic, cached `bazel build`
action and captures the result exactly as Simulink produced it.

```starlark
simulink_codegen(
    name = "controller_code",
    model = "controller.slx",
    srcs = [],  # the model's own input set, hand-declared
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `model` | label | The model to generate from (`.slx` / `.mdl`). One label, not a list. Required. |
| `srcs` | label_list | What this model itself reads — `.sldd`, initialization/parameter `.m`, code generation templates, libraries, custom code. Nothing is inferred from the model. |
| `deps` | label_list | The `simulink_codegen` targets for the models this one **references**. See [Model references](#model-references). |
| `code_target` | string | Which `slbuild` target to build: `top_model` (default) or `model_reference`. |
| `project` | label | The MATLAB project the model belongs to — its `.prj` and `resources/` tree, or its `matlab.toml`. Opened before the model loads. See [MATLAB projects](#matlab-projects). |
| `setup` | string | MATLAB to run before the model loads, for state the model file cannot hold — typically a variant control. See [`setup`](#setup). |
| `facts` | struct | The `FACTS` struct from this target's committed `<name>_facts.bzl`. Optional; pass it and the extraction targets are declared for you, and the committed file is checked on every build. |
| `facts_name` | string | What to call the facts file instead of `<name>_facts.bzl`. Used for the generated file, the committed copy and the drift gate alike. A `.bzl` path relative to the `BUILD` file, such as `models/a/a_code_facts.bzl`; a folder in it must not have its own `BUILD` file. |
| `committed_facts` | label | The committed `<name>_facts.bzl` **file**, for the drift gate. The macro sets this when you pass `facts`, so you do not normally write it; unset means no gate. Compared against, never generated from — editing it re-runs the comparison, not MATLAB. |

There is no attribute for *what* to generate — that lives in the model's
[Configuration Parameters](#model-configuration).

**Under a sandbox an under-declared `srcs` fails the build**, naming what was missing.
Without a sandbox the omission is silent — check `srcs` against
[`inputs[]`](#inputs-what-the-build-read); see [Check your `srcs`](#check-your-srcs).

Provides `DefaultInfo` and [`SimulinkCodegenInfo`](#simulinkcodegeninfo).

**Targets it also declares.** `visibility`, if set, applies to all of them.

| Target | What it does | Condition |
|---|---|---|
| `<name>.update_facts` | Copies the generated file list into your source tree — [`simulink_codegen_facts_update`](#simulink_codegen_facts_update). | always |
| `<name>.srcs` | Every source in the captured tree **except** any defining `main()`. Custom code is not in the tree and is not returned. `paths = codegen_srcs(FACTS)`. | `facts` passed |
| `<name>.hdrs` | Every header in the captured tree that the generated code includes. `paths = codegen_hdrs(FACTS)`. | `facts` passed |
| `<name>.main_srcs` | The entry point. `paths = codegen_main_srcs(FACTS)`. | `facts` passed **and** the captured tree defines `main()` |

The last three are [`simulink_codegen_files`](#simulink_codegen_files) targets. A role with
nothing in it is **omitted, not declared empty** — referring to it is an error naming the
label. Writing them by hand is still supported. All declared targets depend on this one, so
MATLAB runs once for all of them.

Once you pass `facts`, building this target also **checks the committed copy** — see
[Keeping the committed list honest](#keeping-the-committed-list-honest).

### One model per target

`model` takes a single label, never a list. Two models is two targets:

```starlark
simulink_codegen(name = "controller_code", model = "controller.slx")
simulink_codegen(name = "observer_code", model = "observer.slx")
```

Referenced models are no exception — each gets its own target, wired with `deps`.

### Model references

One target per model, `deps` mirroring the model hierarchy:

```starlark
simulink_codegen(
    name = "shared_util_code",
    model = "shared_util.slx",
    srcs = ["shared_util_data.mat"],   # its model workspace data source
    code_target = "model_reference",
)

simulink_codegen(
    name = "model_a_code",
    model = "model_a.slx",
    srcs = [],                          # everything else arrives through deps
    code_target = "model_reference",
    deps = [":shared_util_code"],
)

simulink_codegen(
    name = "model_b_code",
    model = "model_b.slx",
    srcs = ["model_b_params.m", "model_b_extra.m"],
    code_target = "model_reference",
    deps = [":shared_util_code"],
)

simulink_codegen(
    name = "model_top_code",
    model = "model_top.slx",
    srcs = ["model_params.sldd", "mdlref_banner.cgt"],
    deps = [":model_a_code", ":model_b_code"],
)
```

`bazel build //pkg:model_top_code` runs four actions: `shared_util`, then `model_a` and
`model_b` in parallel, then `model_top`. **`shared_util` runs once**, even though two
models reference it.

| `code_target` | `slbuild` builds | Code lands in | Use for |
|---|---|---|---|
| `top_model` (default) | the model as a program or component | `<model>_<target>_rtw/` | the model at the top of the hierarchy |
| `model_reference` | the model as a referenced model | `slprj/<target>/<model>/` | every model something else depends on |

Naming a `top_model` target in `deps` is an analysis error. The same model may be a top
model in one target and a referenced model in another.

**Each target declares only its own inputs.** A `deps` edge carries the dependency's
`model` and `srcs` along with its generated code, so `model_top_code` above names neither
`model_a.slx` nor `shared_util.slx`.

**A dependency may sit in another package.** Simulink loads a referenced or protected model,
a library, a data dictionary or an S-function by name from the MATLAB path, and a callback
calls a script or loads a MAT-file the same way. So every rule that loads a model adds the
folder of each `.slx`, `.mdl`, `.slxp`, `.sldd`, `.m`, `.mlx`, `.p`, `.mat` and MEX file it
receives, from `srcs`, `data` or through `deps`. MATLAB refuses a namespace (`+name`), class
(`@name`) or `private` folder on the path, so for a file under such folders it adds the
folder above them: `tools` for `tools/+util/scale.m` and for `tools/@cls/cls.m`. The folder
of its own model or test file stays first. A target that names a
[`project`](#matlab-projects) gets nothing added, because the project's path decides where
names resolve, as it does in the desktop.
[`examples/codegen/cross_package`](../examples/codegen/cross_package/BUILD.bazel) spreads one
hierarchy over four packages, one of them holding only a data dictionary.

**Names must be unique across those packages.** The folders go to the top of the path in
sorted order, so a name that two of them hold, such as a `PreLoadFcn` script that two
packages each have, resolves to the first folder for every model the step loads, with no
warning, as it would on the desktop. Rename one of them, or use a project.

**Each target's outputs are only what it generated.** The four trees above are disjoint:

```
shared_util_code/   slprj/ert/shared_util/   slprj/ert/_sharedutils/
model_a_code/       slprj/ert/model_a/
model_b_code/       slprj/ert/model_b/
model_top_code/     model_top_ert_rtw/
```

**Within a `deps` chain, a file belongs to the first target that generates it** and
everything downstream inherits it. The [facts file](#the-build-facts) follows the same
partition: `model_a_code_facts.bzl` lists `model_a`'s files only, and its `includeDirs`
omits the shared directories, which reach the compile through the dependency's own
`cc_library`.

A build that changes a C or C++ source or header it inherited, other than in its banner
(the `/* ... */` comment the file starts with), fails and names the file, because its version
would be dropped. Simulink rewrites an inherited file when it finds the dependency out of
date, or when the model adds to a shared file:

- `slprj/<target>/_sharedutils/const_params.c` pools constant data, such as Lookup Table
  data, across models. A model with a constant the dependency's copy lacks rewrites it. Turn
  *Generate shared constants* (`GenerateSharedConstants`) off in that model, after setting
  *Shared code placement* (`UtilityFuncGeneration`) to `Shared location`. Its constants then
  stay in its own `<model>_data.c`, and the models below it keep pooling. `model_b` in
  [`examples/codegen/modelref`](../examples/codegen/modelref/BUILD.bazel) does this.
- The `HeaderFile` of an exported data type is regenerated by every model that uses the
  type, even when each model names its own header. Set the type's `DataScope` to `Imported`
  and provide the header in a `cc_library`.

**Between two targets with no `deps` path there is no first**, so each declares its own
copy of a shared file both generate, such as a utility function or `const_params.c`. Linked
into one binary, the copies are defined twice. A default `cc_library` is a static archive,
so the linker takes the first copy and skips the second while they are identical. It fails
with `multiple definition` (`LNK2005` on MSVC) when two `const_params.c` share some
constants but not all, and always when the libraries set `alwayslink = True`. Give models
that share generated code a `deps` edge. Where they can't have one, set
`GenerateSharedConstants` to `off` in them and leave `alwayslink` unset on their libraries.

`slprj/<target>/_sharedutils/` holds the code Simulink generates once and reuses
(`rtwtypes.h`, shared utility functions, `const_params.c`) plus `shared_file.dmr`. The
`.dmr` is never compiled and appears in no facts file. It is Simulink's record of those
utilities and is inherited like them, so every target above sees the version the first
target wrote, without what later builds added. That doesn't stop reuse: a model that calls a
utility generated by a model below it uses that file and writes no copy of its own.

Before it generates, each target copies the trees of its whole `deps` closure into its code
generation folder, so Simulink finds those models up to date. On Linux each tree is one
`cp --reflink=auto`, which clones instead of copying when Bazel's output base is on a file
system with copy-on-write clones, such as Btrfs or XFS.

[`examples/codegen/modelref`](../examples/codegen/modelref/BUILD.bazel) builds and links
the whole hierarchy.

### MATLAB projects

Name the project and the runner opens it before loading the model, so the by-name lookups a
project serves — a data dictionary in a `data/` subfolder, a block library under a shared
folder, a configuration set reached through a `Simulink.ConfigSetRef` — resolve as they do in
the desktop. Models stay where the project puts them; nothing is copied or flattened.

```starlark
filegroup(
    name = "project",
    srcs = [
        "MyProject.prj",
        "tools/prjCleanup.m",   # any startup or shutdown script the project runs
    ] + glob(["resources/**"]),
)

simulink_codegen(
    name = "controller_code",
    model = "02_Models/controller/specification/controller.slx",
    srcs = ["02_Models/controller/specification/data/DD_controller.sldd"],
    project = ":project",
)
```

`project` names the project **definition**: the `.prj` plus the `resources/` tree behind it,
which holds the folder list and the startup and shutdown scripts. Exactly one `.prj` is
required. Use the same label on every target in the project.

A project defined by a `matlab.toml` (R2026b and newer) needs that one file: `project =
"matlab.toml"`, or a `filegroup` that adds the scripts the project runs.

**Without `project` the build still succeeds**, against defaults, reporting warnings:

```
Warning: Model 'AHRS_Voter' unable to find data dictionary 'DD_AHRS_Voter.sldd'.
Warning: Unable to find configuration set 'csSingleInstance' for the active
         configuration reference 'Reference'
Warning: Unrecognized function or variable 'localDD_Actuator_Control'.
```

**`project` does not replace `srcs`.** The project says where MATLAB looks; `srcs` is what
exists in the sandbox. Each target still declares the files its own model reads, at their
real paths — see [Check your `srcs`](#check-your-srcs).

Declare every script the project runs, or MATLAB prints this as it exits, after the action
has already succeeded:

```
Problem encountered closing project
```

The project's own code generation and cache folder settings are overridden as it opens, so
output lands in the target's tree either way.

[`simulink_test`](#simulink_test) and
[`simulink_modeladvisor_test`](#simulink_modeladvisor_test) take the same attribute, with
`data` in place of `srcs`.

[`matlab_deps`](#matlab_deps) takes it too, and there it is **not optional**: a missing
project makes the emitted list shorter with nothing saying so. It also opens the project in
your working copy rather than in a sandbox, so check `git status` afterwards. The one case
needing no project is [`matlab_deps(test = ..., depth =
"static")`](#a-mldatx-yields-part-of-a-data), which only deserializes a file.

[`examples/codegen/ProcessAdvisor`](../examples/codegen/ProcessAdvisor/BUILD.bazel) builds
and links a five-model project.

### `setup`

MATLAB the target runs before it loads the model, for state the model file cannot hold —
typically the variant control a variant subsystem selects on.

```starlark
simulink_codegen(
    name = "model_a_code_highspeed",
    model = "model_a.slx",
    setup = "set_variants('model_a', 'highspeed', 400)",
    srcs = ["set_variants.m"],
)
```

It runs after `project` opens and before the model loads, in the base workspace.
Multiple statements and multiple lines are both fine.

- **Bind something Simulink reads** — `assignin('base', ...)` or a data dictionary
  assign. A bare assignment inside a function you call binds a name nothing reads, and
  the build then generates the default variant without failing. Have the function
  `error()` on anything it cannot do.
- **Declare what it reaches in `srcs`**, like any other file the build reads. A `.m`
  beside the model is already on the MATLAB path and can be called by name.
  `$(location ...)` resolves against `srcs` and is what a data file argument needs:
  `setup = "set_calibration('$(location :cal.mat)')"`.
- **It applies to this target's model only.** A referenced model is generated by its own
  target, under its own `setup`.
- **A variant is a target, not a configuration.** Two variants of one model are two
  targets with two committed facts files; do not `select()` this attribute.

Worked example: [`examples/codegen/variant/`](../examples/codegen/variant/BUILD.bazel).

**`matlab_deps` takes `setup` too**, with three differences. It is `model` only. It is
refused at `depth = "static"`, because static analysis reports the files behind every
variant and nothing a setup binds could change that list. And `$(location ...)` is not
expanded, since that rule declares no `srcs` — write paths as they appear in your source
tree. Without it a variant model cannot be analysed at the default depth at all: the
compile rung fails on the unbound control. The emitted list says in its title and its
caveat that a setup shaped it.

**[`simulink_test`](#simulink_test) and
[`simulink_modeladvisor_test`](#simulink_modeladvisor_test) take `setup` too**, with `data`
in place of `srcs`: declare what it reaches in `data`, and `$(location ...)` resolves
against `data`. It runs from the runfiles root, where those paths resolve, and must leave
Simulink's cache and code generation folders alone: the rule owns them, and a setup that
moves the cache folder fails the test by name.

- In `simulink_test` it is a default: a test case that overrides the same variable, or
  carries its own iteration or variant configuration, wins.
- In `simulink_modeladvisor_test` it decides which variant the checks see, and so which
  checks apply. A target with an [`observed`](#catching-a-check-that-stopped-running)
  report needs that report refreshed when its `setup` changes.

### Outputs

`bazel build //demo:controller_code` produces:

| Output | What it is |
|---|---|
| `<name>/` | A **tree artifact** that *is* the code generation folder. |
| `<name>_buildinfo.json` | The build described as data. |
| `<name>_facts.bzl` | The same data as loadable Starlark, for [committing](#generate-the-file-list-review-it-commit-it). |

```
bazel-bin/demo/controller_code/
  controller_ert_rtw/          # the model's own generated code
  slprj/                       # shared utilities
  _matlabroot/                 # runtime sources copied from your MATLAB install
bazel-bin/demo/controller_code_buildinfo.json
bazel-bin/demo/controller_code_facts.bzl
```

Nothing code generation writes is filtered, renamed or flattened.

A target with [`deps`](#model-references) holds only what *it* generated. A
`code_target = "model_reference"` target has no `<model>_<target>_rtw/` — its code is
under `slprj/`.

`_matlabroot/` holds the shared runtime sources (`rt_main.c`, `rt_logging.h`,
`ext_work.h`, …) from your MATLAB installation, copied in at their installation-relative
paths so nothing compiling the tree needs MATLAB. A model with no such dependencies gets no
`_matlabroot/`.

**These outputs do not move when you change `-c`.** The rule pins its compilation mode, so
`-c opt` is a cache hit. Under a non-default `-c` the outputs stay in the default output
directory and the `bazel-bin/` symlink does not reach them:

```bash
bazel build  //demo:controller_code -c opt
ls           bazel-bin/demo/controller_code_facts.bzl        # not there
bazel cquery //demo:controller_code --output=files -c opt    # prints where it is
```

`.update_facts` works in every mode — it resolves through runfiles. The `cc_*` targets that
compile the code honour `-c` normally; only the MATLAB action is pinned.

### The build facts

The tree holds the files; the facts say which are sources, which are headers, which must not
be compiled, the include precedence order, and the preprocessor defines. The same facts are
written twice, with identical field names and values:

| Output | Read it | |
|---|---|---|
| `<name>_buildinfo.json` | at execution time | an IDE, `clangd`, a report, a script |
| `<name>_facts.bzl` | at load time | a `BUILD` file — Starlark is the only thing Bazel can read that early |

[`facts_name`](#simulink_codegen) renames the second one. The same name is then used to
generate it, to copy it with `<name>.update_facts`, and to check it — so `load()` the name
you set, and give two targets in one package two different names.

| Field | Description |
|---|---|
| `schema` | Integer version of the document shape. Currently `5`. |
| `model` | The model that was generated. |
| `release` | MATLAB release that generated it, e.g. `R2026a`. |
| `defines[]` | Preprocessor defines in the order code generation supplied them: `key`, `value` (empty for a bare define), `flag` (ready-to-use `-DKEY=VALUE`). |
| `config{}` | `TGT_FCN_LIB`, `TARGET_LANG_EXT`, `CODE_INTERFACE_PACKAGING`, `GEN_SAMPLE_MAIN`, `MULTITASKING`, `MEM_ALLOC`, `MODELREFS`. |
| `modelRefs[]` | The model-reference / linkable graph: `name`, `path`, `anchor`, `linkOnly`, `precompiled`, `hasChildBuildInfo`. |
| `inputs[]` | Files the build **read** from your workspace — see [below](#inputs-what-the-build-read). |
| `outputs[]` | The complete dependency closure — every file the generated code needs. |
| `includeDirs[]` | The distinct directories holding those headers, in precedence order. |
| `entryPoints[]` | The `outputs[]` paths that define `main()`. Empty for a component rather than a program. |

Each `outputs[]` entry carries `role` (`source`, `include`, `other`, `syslib`) and `group` —
MATLAB's own label, passed through verbatim, which is how a consumer tells an AUTOSAR
`.arxml` deliverable (`role: other`, `group: ARXML`) from something to compile. `role` is
empty for a file no build info lists.
`entryPoints[]` is derived by reading each source, not by matching names; only a `source` is
ever listed.

**Every path is anchor-relative, never absolute**, with `/` separators on every platform.
The one exception is `anchor: "token"`: the path could not be resolved at all.

| `anchor` | Relative to | Appears for |
|---|---|---|
| `codegen` | The captured tree | Everything code generation wrote, and the runtime sources copied beside it |
| `workspace` | The workspace root | Every `inputs[]` entry, and custom code registered with the model |
| `token` | Nothing — unresolved | Only a `modelRefs[]` library from outside this build, recorded as MATLAB stored it and so possibly machine-specific |

`category` is separate from `anchor`: the anchor says where a file is **found**, the category
where it **came from**. A copied runtime source is `anchor: "codegen"` with
`category: "matlabroot"`.

A `modelRefs[]` `path` is a **directory**, and it is the one that can point outside the
target's own tree — a referenced model's library is generated by the `deps` target owning
that model. It is spelled the way that target spells the same directory in its own
`includeDirs`, and the entry's `name` says which dependency to look in. The exception is
`rtwshared`, the shared utilities in `slprj/<target>/_sharedutils`: it names no model, and
any target in the chain can add files to that directory.

**Sorting.** `inputs[]` is sorted by path, and so are the `Automatic` headers in `outputs[]`:
MATLAB lists those by absolute path, which depends on where it is installed. The rest of
`outputs[]`, `includeDirs[]` and `defines[]` are **not** sorted: their order is include
precedence and which duplicate define wins.

```json
{
  "schema": 5,
  "model": "counter",
  "release": "R2026a",
  "defines": [
    { "key": "MODEL", "value": "counter", "flag": "-DMODEL=counter" },
    { "key": "HAVESTDIO", "value": "", "flag": "-DHAVESTDIO" }
  ],
  "inputs": [],
  "outputs": [
    { "path": "counter_ert_rtw/counter.c", "anchor": "codegen",
      "category": "generated", "role": "source", "group": "BuildDir" },
    { "path": "_matlabroot/rtw/c/src/common/rt_main.c", "anchor": "codegen",
      "category": "matlabroot", "role": "source", "group": "Legacy" },
    { "path": "_matlabroot/rtw/c/src/rt_logging.h", "anchor": "codegen",
      "category": "matlabroot", "role": "include", "group": "Automatic" }
  ],
  "includeDirs": [
    { "path": "counter_ert_rtw", "anchor": "codegen", "category": "generated" },
    { "path": "_matlabroot/rtw/c/src", "anchor": "codegen", "category": "matlabroot" }
  ],
  "entryPoints": [
    "_matlabroot/rtw/c/src/common/rt_main.c"
  ]
}
```

#### `inputs[]`: what the build read

One entry per file the model read from your workspace, sorted by path.

```json
"inputs": [
  { "path": "codegen/modelref/mdlref_banner.cgt",   "anchor": "workspace", "origin": "CGTChecksums" },
  { "path": "codegen/modelref/model_b_extra.m",     "anchor": "workspace", "origin": "inmem" },
  { "path": "codegen/modelref/model_params.sldd",   "anchor": "workspace", "origin": "fileDependencyAnalysis" },
  { "path": "codegen/modelref/shared_util_data.mat","anchor": "workspace", "origin": "modelWorkspaceDepChecksums" }
]
```

| Field | Value |
|---|---|
| `path` | Workspace-relative, `/` separators on every platform. Reads directly as a label: `codegen/modelref/model_a.slx` is `//codegen/modelref:model_a.slx`. |
| `anchor` | Always `workspace` for an input. |
| `origin` | Which mechanism found the file. Informational: a consumer that wants the file list ignores it. |

Not listed: the model under build (it is `model`, not `srcs`) and anything from the MATLAB
installation (`release` identifies that). A model with no external inputs reports
`"inputs": []`.

**It reports what the build read, not what this target declares.** Files reaching the action
through `deps` appear here too, so compare `inputs[]` against `srcs` **plus what `deps`
brings in**. The same file in two targets' `inputs[]` is expected; duplicating it in two
`srcs` is not.

##### `origin`: how the file was found

Two mechanisms fill `inputs[]` and their results are merged — a file both find is listed
once, with the more specific origin.

| `origin` | Found by |
|---|---|
| `fileDependencyAnalysis` | Analysing the model before generating: referenced models, libraries, data dictionaries, callbacks that can be read without running them. |
| `CGTChecksums`, `modelWorkspaceDepChecksums`, and other `*Checksums` names | The same analysis, reported through the specific dependency table code generation recorded the file in. The name is MATLAB's, passed through. |
| `inmem` | Observing which files MATLAB had loaded while the model built. This catches a script a callback reaches by a name it computes. |

**`origin` is an open set.** These are the names this ruleset writes; a file list you produce
yourself carries whatever name identifies where you got it. Nothing in the rules matches on
the value.

**`inputs[]` is a floor, not a ceiling.** It sees code, not data. A `.mat` or `.csv` opened
under a name built at run time, and any file a MEX function opens itself, are read by the
build and absent from this list:

```matlab
% In a model callback. The .m file is caught; the .mat file it loads is not.
load(sprintf('%s_cal.mat', bdroot));
```

The proof of a complete declaration is a sandboxed build that passes — see
[Check your `srcs`](#check-your-srcs).

##### Check your `srcs`

```starlark
load("@rules_matlab//matlab:defs.bzl", "model_inputs")
load(":model_top_code_facts.bzl", "FACTS")

# Every path here has to be reachable — from srcs, or from a dep that declares it.
print(model_inputs(FACTS))
```

Then build with sandboxing on:

```bash
bazel build --spawn_strategy=sandboxed //codegen/modelref:model_top_code
```

Without a sandbox a missing `srcs` entry builds fine until the file changes and nothing
rebuilds.

##### Supplying the list from your own workflow

`inputs[]` is a report; your **`srcs`** is the declaration, and nothing requires it to come
from `inputs[]`. Put a list from your own analysis script, lifecycle-management query or
hand-kept manifest in a `.bzl` and load it:

```starlark
# model_top_deps.bzl — generated by your workflow, or written by hand.
MODEL_TOP_DEPS = [
    "model_params.sldd",
    "cal/model_top_cal.mat",
]
```

```starlark
load(":model_top_deps.bzl", "MODEL_TOP_DEPS")

simulink_codegen(
    name = "model_top_code",
    model = "model_top.slx",
    srcs = MODEL_TOP_DEPS,
    deps = [":model_a_code", ":model_b_code"],
)
```

Keep it separate from `<name>_facts.bzl`, which the build regenerates and
[checks](#keeping-the-committed-list-honest) — an entry you add there by hand is reported as
drift and overwritten.

### Model configuration

What gets generated is set in the model's *Configuration Parameters*, versioned with the
model. `simulink_codegen` exposes no attribute that duplicates a model setting and never
writes back to the model.

**Required: *Generate code only*.** Leave it off and the build fails with a message
naming the setting.

```matlab
set_param('controller', 'GenCodeOnly', 'on');
save_system('controller');
```

| Setting | Recommended | Notes |
|---|---|---|
| *Generate code only* (`GenCodeOnly`) | `on` | **Required.** Stops before `make`. |
| *Create code generation report* (`GenerateReport`) | `off` | The report embeds generation timestamps. Turn it on when you want the report as a deliverable. |
| *Generate an example main program* (`GenerateSampleERTMain`) | off unless wanted | The generated `main()` collides with a hand-written one. |
| *Package code and artifacts* (`PackageGeneratedCodeAndArtifacts`) | `off` | The closure is already in the facts. |
| Code generation folder / Simulink cache folder | don't set | Simulink *preferences*, not model settings; the action sets both, and sets them again after the model loads, overriding a load callback that changes them. Your local configuration does not reach the action. |
| File banner template (`ERTHdrFileBannerTemplate` / `ERTSrcFileBannerTemplate`) | optional | The shipped template stamps every generated file with the date and the model version. See below. |
| *Data type replacement* (`DataTypeReplacement`) | optional | `CDataTypesFixedWidth` uses the C99 types instead of the `rtwtypes.h` typedefs. See below. |

#### Optional: a file banner a save does not change

The Embedded Coder&reg; default, `ert_code_template.cgt`, puts two tokens in every generated
file's banner that move without the logic moving:

| Token | Changes whenever |
|---|---|
| `%<SourceGeneratedOn>` | code generation runs, so two runs of an unchanged model produce different bytes. |
| `%<ModelVersion>` | the model is **saved after any edit** — a moved block, an annotation, a resized subsystem. |

A shared-utility model's `%<ModelVersion>` reaches
`slprj/ert/_sharedutils/rtwtypes.h`, which every generated file includes, so saving that one
model changes the bytes of every source in the hierarchy. With [C99 fixed-width
types](#optional-c99-fixed-width-types) the version reaches the model's own headers instead,
which the models above it include, with the same effect.

Point the model at a copy with both tokens removed and the generated `.c` and `.h` are
byte-identical across a save or a regeneration, so the C compiles behind them stay cache
hits. One exception is `slprj/<target>/_sharedutils/const_params.c`, written when a model
reference build has constant data such as a lookup table's: Simulink writes its banner
itself, with the model version and the run time, so no template reaches it and its compile
re-runs. The model's revision is recorded by the `.slx` in version control.

```matlab
cs = getActiveConfigSet('controller');
set_param(cs, 'ERTHdrFileBannerTemplate', 'my_banner.cgt');
set_param(cs, 'ERTSrcFileBannerTemplate', 'my_banner.cgt');
save_system('controller');
```

Then declare the `.cgt` in `srcs`, like any other file the model reads. Edit it and code
generation re-runs.

`<name>_facts.bzl` records no timestamp or version either way, so this choice does not affect
the [drift check](#keeping-the-committed-list-honest). It does not make the captured
*directory* stable — see [Compiling the generated code](#compiling-the-generated-code).

#### Optional: C99 fixed-width types

By default, generated code takes its types from `rtwtypes.h`, which in a model reference
hierarchy is a shared utility in `slprj/ert/_sharedutils/`. With Embedded Coder, setting
*Data type replacement* (`DataTypeReplacement`) to `CDataTypesFixedWidth` makes the generated
code include `<stdint.h>` and `<stdbool.h>` instead:

```matlab
set_param('controller', 'DataTypeReplacement', 'CDataTypesFixedWidth');
save_system('controller');
```

Set it on every model in a hierarchy: models that share `_sharedutils/` must agree on it, or
code generation fails. No generated file includes `rtwtypes.h`. It is still written when the
build uses static sources from the MATLAB installation (`rt_main.c` when no example main is
generated, `rt_logging.c`) or *Coder typedefs compatibility* is on, and is absent otherwise.
With *Support: complex numbers* (`SupportComplex`, on by default), code generation also
writes `complex_types.h`, even when no model uses complex data, and the generated headers
include it. Each target in a `deps` chain rewrites that header under its own model name;
only the banner differs, and the build accepts that.
[`examples/codegen/autosar`](../examples/codegen/autosar/BUILD.bazel) and
[`examples/codegen/ProcessAdvisor`](../examples/codegen/ProcessAdvisor/BUILD.bazel) set
`DataTypeReplacement` to `CDataTypesFixedWidth` and turn *Support: complex numbers* off.
[`examples/codegen/modelref`](../examples/codegen/modelref/BUILD.bazel) sets
`CDataTypesFixedWidth` and keeps complex numbers on, so its `deps` chain rewrites
`complex_types.h`. The other examples keep both defaults.

### Compiling the generated code

`simulink_codegen` generates and captures. It produces no object files, no library, no
executable and no [`CcInfo`](https://bazel.build/rules/lib/providers/CcInfo). Compiling is a
separate step using ordinary `cc_*` rules over
[`simulink_codegen_files`](#simulink_codegen_files) targets. A `simulink_codegen` target and
the target compiling its output can resolve different execution platforms.

**Compile the recorded file list, not the directory.** Two reasons:

1. Some of the tree must not be compiled (sources of a precompiled `slprj/` library, AUTOSAR
   stub code, an `ert_main.c` you replace) and some is a deliverable (`.arxml`, `.a2l`, an
   HTML report). The defines and the include *precedence order* exist nowhere in the tree.
2. The folder never caches: code generation writes `.mat` headers, `.dmr` records and
   `tmwinternal/` files carrying timestamps and fresh UUIDs, none of it suppressible from
   the model configuration. A target taking the whole directory re-runs every time.

#### Generate the file list, review it, commit it

Starlark has no `read_file`, so the file list must be **committed** to be readable while
Bazel loads a `BUILD` file. `simulink_codegen` produces `<name>_facts.bzl` and declares the
target that copies it in.

- **Refresh** — occasional, needs MATLAB: run `.update_facts`, review the diff, commit.
  It builds the codegen target for you, and a refresh with an unchanged model is a cache
  hit.
- **Build** — every time, needs no MATLAB and no license: compile the committed list.

```console
$ bazel run //demo:controller_code.update_facts --run_validations=false
simulink_codegen_facts_update: wrote demo/controller_code_facts.bzl
$ git diff demo/controller_code_facts.bzl
```

It is a `bazel run` target because a build action may not write to your source tree.
`--run_validations=false` is part of the command, before any `--`: the
[check on the committed file](#keeping-the-committed-list-honest) runs for everything
depending on the codegen target, including this one.

The generated file is a transliteration of the JSON — same fields, same values, same order —
carrying no timestamps and nothing machine-specific:

```starlark
"""Build facts for controller. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //demo:controller_code.update_facts --run_validations=false
...
"""

FACTS = struct(
    schema = 5,
    model = "controller",
    release = "R2026a",
    defines = [
        {"key": "MODEL", "value": "controller", "flag": "-DMODEL=controller"},
        ...
    ],
    inputs = [],
    outputs = [
        {
            "path": "controller_ert_rtw/controller.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        ...
    ],
    includeDirs = [...],
    entryPoints = ["_matlabroot/rtw/c/src/common/rt_main.c"],
)
```

#### Consuming it

Load it and hand the struct back to the target that produced it:

```starlark
# BUILD.bazel - hand-written, yours.
load(
    "@rules_matlab//matlab:defs.bzl",
    "codegen_defines",
    "codegen_includes",
    "simulink_codegen",
)
load(":controller_code_facts.bzl", "FACTS")

simulink_codegen(
    name = "controller_code",
    model = "controller.slx",
    facts = FACTS,
)

cc_library(
    name = "controller",
    srcs = [":controller_code.srcs"],
    hdrs = [":controller_code.hdrs"],
    copts = ["-Wall", "-Werror"],   # yours, untouched by regeneration
    defines = codegen_defines(FACTS),
    includes = codegen_includes(FACTS, codegen = "controller_code"),
    deps = [":board_support"],      # yours, likewise
)
```

`facts` is optional: on a first run the file does not exist yet. Omit it and you get the
codegen target plus `.update_facts`, and no check on the file.

`codegen_includes(FACTS, codegen = "controller_code")` derives the output-tree prefix from
the codegen target's name. The explicit form `prefix = "controller_code.hdrs/"` is also
accepted; the two are mutually exclusive.

No file list appears in the `BUILD` file, so `controller_code_facts.bzl` is the only file in
the diff when the model changes.

The declared targets are ordinary labels: put your own sources in the same lists, and write
further `simulink_codegen_files` targets by hand for anything no helper projects — a subset
of the closure, an `.arxml`, a generated makefile.
[`examples/codegen/modelref/BUILD.bazel`](../examples/codegen/modelref/BUILD.bazel) does
both; [`examples/demo/BUILD.bazel`](../examples/demo/BUILD.bazel) keeps the fully written-out
form.

**The facts do not supply platform link libraries.** An External-mode model links the host's
sockets library (`ws2_32.lib` on Windows&reg;, nothing on Linux). That is a property of the
machine you link on, so it is a hand-written `linkopts = select({...})`, as are your `copts`,
warning levels and sanitizers.

#### The example `main()`

A `main()` cannot go into a `cc_library` something else links, so `codegen_srcs` leaves it
out and `codegen_main_srcs` returns it separately:

```starlark
cc_binary(
    name = "controller_demo",
    srcs = [":controller_code.main_srcs"],
    deps = [":controller"],
)
```

Which file this is depends on the model — `rt_main.c` from the installation, or
`ert_main.c` from the build directory. Your `BUILD` file does not need to know.

To use your own entry point instead, put it in `srcs` and the generated library in `deps`:

```starlark
cc_binary(
    name = "controller_app",
    srcs = ["controller_main.c"],   # yours, in your package
    deps = [":controller"],
)
```

When nothing in the closure defines `main()`, `codegen_main_srcs` returns `[]` and
`<name>.main_srcs` is not declared.

#### Keeping the committed list honest

**Every build checks it.** Once you pass `facts`, the codegen target compares the committed
file against what code generation just reported and fails the build when the two differ:

```
ERROR: .../demo/BUILD.bazel:12:15: MatlabFactsGate demo/controller_code_facts.bzl failed
simulink_codegen: demo/controller_code_facts.bzl is out of date.

Code generation now reports different build facts than the committed file
records, so this build is compiling from a stale file list. Refresh it,
review the diff, and commit it:

    bazel run //demo:controller_code.update_facts --run_validations=false
...
```

The check also runs for every target depending on the codegen target, so a stale list stops
the `cc_library` compiling from it — and stops `.update_facts` too, which is why the refresh
command carries `--run_validations=false`. That flag turns the check off for one command and
changes nothing else. It is a Bazel option, so it goes before any `--`: what follows `--`
goes to `.update_facts`, which takes no arguments and stops with that reminder.

The check follows `facts`, not the file: a list you load but do not pass as `facts` is not
checked. To check a file you do not pass, set `committed_facts`.

It costs no MATLAB run of its own: it reads the file the codegen action already produced, and
editing the committed copy re-runs only the comparison. Line endings are normalized, so a
`core.autocrlf = true` checkout does not fail it.

Then reconcile `srcs` with the refreshed [`inputs[]`](#inputs-what-the-build-read).

The check is on the **file list**, not on generated bytes, which carry timestamps and UUIDs
that vary run to run.

`bazel run //demo:controller_code.update_facts --run_validations=false && git diff
--exit-code demo/controller_code_facts.bzl` is the equivalent git-based gate, at the cost of
a job that writes to its own checkout.

#### Calling it from a symbolic macro

A [symbolic macro](https://bazel.build/extending/macros) can call `simulink_codegen`. Two
Bazel rules shape the call:

- **A struct cannot be a macro attribute.** Pass `json.encode(FACTS)` as a string, and
  rebuild the struct inside the macro.
- **A symbolic macro cannot name a source file it was not given.** Export the committed
  facts files from the `BUILD` file, or pass the file in as `committed_facts`.

```starlark
# component.bzl
load("@rules_cc//cc:defs.bzl", "cc_library")
load("@rules_matlab//matlab:defs.bzl", "codegen_defines", "codegen_includes", "simulink_codegen")

def _component_impl(name, visibility, model, facts_json):
    facts = struct(**json.decode(facts_json)) if facts_json else None
    simulink_codegen(name = name, model = model, facts = facts, visibility = visibility)
    if facts:
        cc_library(
            name = name + "_lib",
            srcs = [":" + name + ".srcs"],
            hdrs = [":" + name + ".hdrs"],
            defines = codegen_defines(facts),
            includes = codegen_includes(facts, codegen = name),
            visibility = visibility,
        )

component = macro(
    implementation = _component_impl,
    attrs = {
        "model": attr.label(mandatory = True, configurable = False),
        "facts_json": attr.string(configurable = False),
    },
)
```

```starlark
# BUILD.bazel
load(":component.bzl", "component")
load(":controller_code_facts.bzl", "FACTS")

exports_files(glob(["**/*_facts.bzl"], allow_empty = True))

component(
    name = "controller_code",
    model = "controller.slx",
    facts_json = json.encode(FACTS),
)
```

On a first run, leave out the `load` and `facts_json`. A symbolic macro must name every
target after `name`, which `controller_code.srcs` and `controller_code_lib` both are.

## `simulink_codegen_files`

Copies named files out of a `simulink_codegen` tree so ordinary rules — `cc_library`,
`cc_binary`, `filegroup` — can take them as inputs. Runs no MATLAB; needs no license or
toolchain.

The captured folder is a **tree artifact**: its contents do not exist until the action
executes, while `cc_library(srcs = …)` needs files at analysis time, so a `glob()` over the
tree matches nothing and no label points inside it. The committed path list carries the
filenames across that boundary; this rule turns them back into files.

**You normally do not write it** — pass `facts` to `simulink_codegen`. Write one by hand for a
list no helper projects:

```starlark
load("@rules_matlab//matlab:defs.bzl", "simulink_codegen_files")

simulink_codegen_files(
    name = "counter_code_descriptor",
    codegen = ":counter_code",
    paths = ["counter_ert_rtw/codedescriptor.dmr"],
)
```

| Attribute | Meaning |
|---|---|
| `codegen` | The `simulink_codegen` target whose captured tree the files come from. |
| `paths` | Files to copy out, relative to the root of that tree with `/` separators — the `codegen` anchor form. Normally a [`codegen_*` helper](#the-codegen_-facts-helpers) over a committed `FACTS`; a hand-written list works but goes stale silently. |

**Outputs land under `<name>/`,** at their tree-relative paths:

```
bazel-bin/codegen/counter/counter_code.srcs/counter_ert_rtw/counter.c
bazel-bin/codegen/counter/counter_code.hdrs/counter_ert_rtw/counter.h
bazel-bin/codegen/counter/counter_code.hdrs/_matlabroot/rtw/c/src/rt_logging.h
```

That per-target prefix keeps two extractions of the same model apart, and is why a
`cc_library`'s `includes` carries it. Extracting the same path twice within one package is a
duplicate-output error.

Use one target per role — `cc_library` separates `srcs` from `hdrs` and this rule does not.

**Caching.** When the `simulink_codegen` action is a cache hit the tree comes back
bit-identical and extraction hits too. Extraction re-runs when code generation re-runs, but
with [a banner a save does not change](#optional-a-file-banner-a-save-does-not-change) the
extracted files are byte-stable across those re-runs, `const_params.c` aside, so the
compiles behind them still hit.

Paths are validated at analysis time — absolute paths, `..` segments, duplicates and
characters that would be interpreted are errors naming the offending entry. A well-formed
path absent from the tree fails when the action runs.

## `simulink_codegen_facts_update`

Copies a `simulink_codegen` target's generated `<name>_facts.bzl` into your source tree.
Runs no MATLAB; needs no license or toolchain.

**You normally do not write it** — `simulink_codegen` declares `<name>.update_facts`:

```console
$ bazel run //demo:controller_code.update_facts --run_validations=false
simulink_codegen_facts_update: wrote demo/controller_code_facts.bzl
```

The flag is needed once the `BUILD` file passes the committed file as `facts`, because the
[build-time check](#keeping-the-committed-list-honest) on it runs for this target too. The
target takes no arguments, and rejects anything after `--`: a Bazel option there would be
silently ignored.

Instantiate it yourself only to change where the file lands:

```starlark
load("@rules_matlab//matlab:defs.bzl", "simulink_codegen_facts_update")

simulink_codegen_facts_update(
    name = "refresh_controller_facts",
    codegen = "//demo:controller_code",
    out = "generated/controller_facts.bzl",
)
```

| Attribute | Meaning |
|---|---|
| `codegen` | The `simulink_codegen` target whose `<name>_facts.bzl` is copied. |
| `out` | Destination, relative to **this** target's package. Defaults to `<codegen name>_facts.bzl`. Must end in `.bzl`. |

Running the binary outside `bazel run` fails with a message saying so.

## `matlab_deps`

Reads a model, a Simulink Test&trade; file or a Model Advisor run and writes what it depends on as a
loadable `.bzl`. **Optional**: nothing in `simulink_codegen`, `simulink_test` or
`simulink_modeladvisor_test` needs it, and no build depends on it. It starts a licensed
MATLAB when you run it, so it is absent from the
[launch
query](when-matlab-runs.md#only-a-change-that-reaches-a-matlab-target-can-launch-matlab) and
`--run_env` is the flag that reaches it.

**The mode is the activity, not the file type**, chosen by which subject attribute you set:

| Mode | Attribute | Feeds | What it reports |
|---|---|---|---|
| model | `model = "x.slx"` | [`simulink_codegen`](#simulink_codegen)'s `srcs` | What the model reads |
| test | `test = "x.mldatx"` | [`simulink_test`](#simulink_test)'s `data` | What the cases read |
| advisor | `advisor = "x.slx"` | [`simulink_modeladvisor_test`](#simulink_modeladvisor_test)'s `data` | What the enabled checks read |

The same `.slx` reads one set of files when you generate code from it and another when you run
Model Advisor over it, so `model` and `advisor` are different modes over the same file.

[`depth`](#depth) is the second dial: how hard the mode tries. Each mode has its own ladder.

For a **model**, use it when [`inputs[]`](#inputs-what-the-build-read) cannot help yet:
`inputs[]` needs a successful build, and a *sandboxed* build needs `srcs` first.

```starlark
load("@rules_matlab//matlab:defs.bzl", "matlab_deps")

matlab_deps(
    name = "model_b_deps",
    model = "model_b.slx",
)
```

```console
$ bazel run //codegen/modelref:model_b_deps
matlab_deps: wrote codegen/modelref/model_b_deps.bzl with 5 dependencies
```

```starlark
"""Dependencies of model_b at depth "compile". GENERATED FILE - review, then commit.
...
"""

MODEL_B_DEPS = [
    "//codegen/modelref:mdlref_banner.cgt",
    "//codegen/modelref:model_b_extra.m",
    "//codegen/modelref:model_b_params.m",
    "//codegen/modelref:shared_util.slx",
    "//codegen/modelref:shared_util_data.mat",
]
```

The emitted header names the depth reached, what that rung does and does not see, and the
list that corrects it.

| Attribute | Meaning |
|---|---|
| `model` | The model to analyse for what it reads. Read from your source tree at run time, not from the build's inputs. Exactly one of `model`, `test` or `advisor`. |
| `test` | The `.mldatx` to read, for a [`simulink_test`](#simulink_test)'s `data` — see [below](#a-mldatx-yields-part-of-a-data). |
| `advisor` | The model to run Model Advisor over, for a [`simulink_modeladvisor_test`](#simulink_modeladvisor_test)'s `data` — see [below](#a-model-advisor-run-yields-what-the-checks-read). |
| `depth` | How far up [the mode's ladder](#depth) to go. Defaults to `compile` for `model`, `run` for `test` and `advisor`. |
| `config` | A Model Advisor configuration file — the one the Configuration Editor writes — naming the checks to run. `advisor` only; mutually exclusive with `check_ids`. |
| `check_ids` | Check IDs to run, named explicitly. `advisor` only; mutually exclusive with `config`. With neither, every check the install offers runs. |
| `out` | Destination, relative to this target's package. Defaults to `<name>.bzl`. Must end in `.bzl`. |
| `symbol` | Name of the list the file assigns. Defaults to the target name upper-cased, so `model_b_deps` gives `MODEL_B_DEPS`. |
| `project` | The [MATLAB project](#matlab-projects) the subject belongs to, opened before anything runs. Required for a model in a project, and for a `test` at any depth that runs its cases. |
| `setup` | MATLAB to run before the model is read — typically a variant control. `model` only, and not at `depth = "static"`. See [`setup`](#setup). |
| `code_target` | Which `slbuild` the `codegen` rung runs: `top_model` (default) or `model_reference`, as on [`simulink_codegen`](#simulink_codegen). Set it to match the target the list feeds. `model` at `depth = "codegen"` only. |

**Review the list; do not load it blindly.** It reports what the *model* depends on, not what
one target must declare. Above, `shared_util.slx` and `shared_util_data.mat` belong to the
target that generates `shared_util` and arrive through `deps`; naming them in this target's
`srcs` too would give one file two producers. That is why
[`model_b_code`](../examples/codegen/modelref/BUILD.bazel) spells its `srcs` out instead of
loading this list.

`model_b_extra.m` is in the list only because the default depth ran something — the model
reaches it through a `run()` whose filename a callback builds. The same target at
`depth = "static"` emits the other four and says in its header that it executed nothing.

Run this to get started, build, then reconcile `srcs` against
[`inputs[]`](#inputs-what-the-build-read). A run reports what *this* configuration reached;
another active variant or parameter set can read a file that is not here.

**A model spread over packages needs a `project` or a `setup`.** `matlab_deps` declares no
`srcs` or `deps`, so unlike the build rules it adds no other package's folder to the path.
A referenced model, a library or a data dictionary in another package is then not found:
the `compile` rung fails on it, and the `static` rung leaves it out of the list without
saying so. Give the target the [`project`](#matlab-projects) the model belongs to, or a
`setup` that adds the folders, relative to the model's own. A `setup` is refused at
`depth = "static"`, so there only a project helps.

```starlark
matlab_deps(
    name = "cross_top_deps",
    model = "cross_top.slx",
    setup = "addpath('child', 'lib', 'data')",
)
```

**A model in a [MATLAB project](#matlab-projects) needs `project`.** A project is what makes
a name like `DD_AHRS_Voter.sldd` resolve to a file two folders away:

```starlark
matlab_deps(
    name = "AHRS_Voter_deps",
    model = "02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
    project = ":padvProject",
)
```

Leave it off and the run still succeeds, but the emitted list is **short rather than wrong** —
it loses everything reached by name from elsewhere in the project: the data dictionary, the
shared bus and configuration dictionaries, the requirement files. Nothing in the output marks
it as incomplete.

The project's own definition is left out of the emitted list: the `.prj` and its `resources/`
tree, or the `matlab.toml`, describe the project, they are not dependencies of the model.

Running this **opens the project in your working copy**, unlike the three build rules, which
open it in a sandbox. That runs the project's startup scripts, and a project opened in a
writable tree can update its own generated files — read `git status` afterwards, not just the
emitted `.bzl`.

### A `.mldatx` yields part of a `data`

Set `test` instead of `model` and the Test Manager reads the file, reporting the external
data its cases point at. At `depth = "static"` that read is all that happens:

```starlark
matlab_deps(
    name = "OuterLoop_Control_test_deps",
    depth = "static",
    test = "02_Models/OuterLoop_Control/test_cases/OuterLoop_Control_REQ_Based_Test.mldatx",
)
```

```console
$ bazel run //codegen/ProcessAdvisor:OuterLoop_Control_test_deps
matlab_deps: added by convention, not reported by the API (the requirement links beside the test file): .../OuterLoop_Control_REQ_Based_Test.slmx
matlab_deps: wrote codegen/ProcessAdvisor/OuterLoop_Control_test_deps.bzl with 7 dependencies
matlab_deps: 5 reference(s) recorded as NAMES rather than paths. They cannot become labels, so they are NOT in the emitted list and still belong in `data`:
matlab_deps:   harness          OuterLoop_Control_Harness_HLR_6
matlab_deps:   harness          OuterLoop_Control_Harness_HLR_7
matlab_deps:   harness          OuterLoop_Control_Harness_HLR_8
matlab_deps:   model            OuterLoop_Control
matlab_deps:   requirement set  HighLevelReqs.slreqx
```

A `.mldatx` records its case data as *paths* — inputs, baselines, parameter sets — and its
model, its harnesses and its requirement sets as *names*. A path can become a label; a name
cannot. So the emitted list is a **fragment** of `data`, and the names are printed for you to
declare by hand.

One entry is added by convention rather than by the API: the `.slmx` requirement links beside
the test file, which no accessor reports. It is named on stdout when it is added.

**At `static`, no `project` is needed** — loading a test file is deserialization, so this rung
is usable before anything is declared. A licensed Simulink Test is the one requirement.

Expect one warning while it runs, and ignore it:

```console
[Warning: Unable to locate Requirement Set HighLevelReqs.slreqx (referrer
OuterLoop_Control_REQ_Based_Test.mldatx).]
```

The link file itself is in the list and the set it points at is one of the names printed for
you to declare, so the warning does **not** mean the list came out short. Naming a `project`
silences it and changes nothing else.

**`depth = "run"` turns those names into paths, and it is the default.** The cases execute and
a lookup afterwards reports the file each name resolved to:

```console
$ bazel run //codegen/ProcessAdvisor:AHRS_Voter_test_deps
matlab_deps: ran the cases: 3 passed, 0 failed, 0 incomplete. A failing case still opened its files, so this is information and not the verdict.
matlab_deps: added by convention, not reported by the API (the requirement links beside the test file): .../AHRS_Voter_REQ_Based_Test.slmx
matlab_deps: wrote codegen/ProcessAdvisor/AHRS_Voter_test_deps.bzl with 6 dependencies
matlab_deps: 5 reference(s) the test file records as NAMES rather than paths. The run resolved these, so each is in the emitted list by path unless it has no file of its own - a harness inside its model has none:
matlab_deps:   harness          AHRS_Voter_Harness_HLR_11
matlab_deps:   harness          AHRS_Voter_Harness_HLR_12
matlab_deps:   harness          AHRS_Voter_Harness_HLR_13
matlab_deps:   model            AHRS_Voter
matlab_deps:   requirement set  HighLevelReqs.slreqx
```

The names block is printed at both rungs with its verdict reversed: at `run` the references
are in the list rather than owed to it. A harness stored *inside* its model resolves to
nothing, correctly — it has no file of its own to declare.

**It is a fragment even at `run`**: it lacks the model's own closure — the dictionary, the
harness index, the requirement-link file, the bus and configuration dictionaries. **Point a
second target at the model for the other half** and union the two lists.

**Nothing checks this list later.** For a model, the first build's `inputs[]` corrects an
under-declared `srcs`; for an advisor run,
[`observed`](#catching-a-check-that-stopped-running) does. No test rule writes either, so an
under-declared `data` surfaces only as a case that cannot find its spreadsheet.

### A Model Advisor run yields what the checks read

Set `advisor` and the rule runs Model Advisor over the model, reporting the files the run
opened:

```starlark
matlab_deps(
    name = "AHRS_Voter_advisor_deps",
    advisor = "02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
    config = "tools/sampleChecks.json",
    project = ":padvProject",
)
```

```console
$ bazel run //codegen/ProcessAdvisor:AHRS_Voter_advisor_deps
matlab_deps: ran the checks in sampleChecks.json on AHRS_Voter. A violation is still a file that was read, so the verdict is not what this list depends on.
matlab_deps: wrote codegen/ProcessAdvisor/AHRS_Voter_advisor_deps.bzl with 2 dependencies
```

**Which files a run reads is decided by which checks are enabled**, not by the model, which is
why `config` and `check_ids` are attributes of this mode. Point this target at the same
selection as the [`simulink_modeladvisor_test`](#simulink_modeladvisor_test) it is feeding, or
the `data` comes out short with nothing about it looking short. The emitted header records the
selection.

**This mode has no static rung.** `sl_customization.m` and a custom check's callback are not
reachable *from* the model, so a static closure would omit precisely the files this mode
exists to find. `depth = "static"` on an `advisor` target fails with that explanation.

**A short list is the honest answer on a project of built-in checks.** Built-in check
callbacks live under `matlabroot`, where nothing has a Bazel label.

**The verdict is not the point.** A check that reports a violation has still opened every file
it needed; only a run that could not execute at all is an error.

**Keep it honest afterwards** by giving the `simulink_modeladvisor_test` an
[`observed`](#catching-a-check-that-stopped-running) report.

### What it will not record

It runs `bazel run`, not a build action: the files it looks for are the ones nobody has
declared, so a sandboxed action would find nothing. Invoked outside `bazel run` it fails with
a message saying so.

Two things it declines to record, because neither has a label: a file outside the workspace,
and a file inside it but in no Bazel package. Both are named on stdout, as are two deliberate
skips — a build artifact the analysis reports, such as the `.slxc` cache beside a model, and
the project's own `resources/` tree. MATLAB's own installation is the one skip that stays
quiet.

### `depth`

**`depth` says how hard the mode tries.** One word per collector — `static` means nothing
was executed; the rest are named for the activity that ran:

| Mode | Ladder | Default |
|---|---|---|
| `model` | `static` -> `compile` -> `codegen` | `compile` |
| `test` | `static` -> `run` | `run` |
| `advisor` | `run` | `run` |

- **`static`** — `dependencies.fileDependencyAnalysis` on a model, or deserializing the
  `.mldatx`. Nothing runs. A superset across variants and configurations — which is why
  `matlab_deps` refuses a `setup` at this depth.
- **`compile`** — `model([],[],[],'compile')`. Adds referenced-model interfaces, mask
  initialization output, variables resolved out of a data dictionary or the base workspace,
  and the model callbacks that fire. It compiles for simulation, not for code generation:
  `'compileForCodegen'` first builds the code generation target of every referenced model,
  which made it 13 to 20 times slower on the example hierarchies, and it read no file the
  simulation compile missed. What a build reads beyond that is the next rung's.
- **`codegen`** — `slbuild`, or the referenced-model build with `code_target =
  "model_reference"`. Adds the code generation side's own MATLAB code — an
  S-function's `rtwmakecfg.m`, a target's `*_make_rtw_hook.m`, whatever a
  `PostCodeGenCommand` runs — none of which any analysis of the model would name.
- **`run`** — executes the activity: the test cases, or the enabled checks. For a `test` this
  is what makes the model, its harnesses and its requirement sets arrive as paths.

**Observed means *loaded*, not read.** Every rung past `static` collects the same way: the
FUNCTION files MATLAB has loaded, plus the loaded block diagrams and open data dictionaries.
So a file the code generator only reads is not observed at any depth: a `.tlc` is interpreted
by TLC and never loaded by MATLAB. `static` still reports a `.tlc` or `.cgt` the configuration
names, and a `.tlc` that a named `.tlc` `%include`s. [`inputs[]`](#inputs-what-the-build-read)
remains the authority on what code generation read.

**Depth names a ceiling: every rung up to it runs and is unioned in**, so a deeper depth can
only add files. Static analysis reports the files behind *every* variant of a variant
subsystem; an active run reports only the variant that was active.

**A missing license fails the target; it does not quietly shorten the list.** Each rung checks
its license before doing any work:

| Rung | Product | `license` feature |
|---|---|---|
| every rung on a `model` | Simulink | `Simulink` |
| `codegen` | Simulink Coder&trade; | `Real-Time_Workshop` |
| `codegen`, only when `SystemTargetFile` is `ert.tlc` | Embedded Coder | `RTW_Embedded_Coder` |
| every rung on a `test` | Simulink Test | `Simulink_Test` |
| `run` on a `test` | Simulink | `Simulink` |
| `run` on an `advisor` | Simulink | `Simulink` |

`static` on a `model` is the cheaper rung, not the unlicensed one — the static analysis reads
the model, so it needs Simulink. A `test` is the other way round: its static rung deserializes
a file and needs nothing but Simulink Test.

`codegen` also requires the model be configured to **generate code only**: a build runs `make`,
which needs a C toolchain no depth of this rule assumes.

**The table stops at Simulink for an `advisor`**, because which products a run needs is decided
by which checks are enabled — Simulink Check&trade; for the MAAB/JMAAB checks, Simulink Requirements
for the requirements ones. With Simulink Check absent the `mathworks.jmaab.*` IDs do not exist
and the run fails with *"The following Check IDs are invalid"*, naming the checks. Installed
but unlicensed, the IDs resolve and the run fails mid-way with MATLAB's own license error.

The check is `license('test', F)`, so it does not consume a seat. The same preflight confirms
the entry point exists — `load_system`, `slbuild`, `sltestmgr`, `Simulink.ModelAdvisor` — so a
license file listing a feature whose product was never installed gets a named error rather
than `Undefined function 'slbuild'`.

The failure names the target, the rung, the product, and the way down:

```
//codegen/modelref:model_top_codegen_deps: depth = "codegen" needs Simulink Coder
(Real-Time_Workshop), which this MATLAB is not licensed for. Set depth = "compile"
instead - the list will be shorter, and its header will say so.
```

A model that has never built may also not compile, which under the `compile` default is a red
target; `depth = "static"` is the named way down and the failure says so.

**The achieved depth goes in the emitted file's header**, so a list produced at `static` is
visibly a weaker list rather than a silently shorter one.

## The `codegen_*` facts helpers

Load-time functions, not rules. Each takes the `FACTS` struct from a committed
`<name>_facts.bzl` and returns a plain list.

```starlark
load(
    "@rules_matlab//matlab:defs.bzl",
    "codegen_defines",
    "codegen_hdrs",
    "codegen_includes",
    "codegen_main_srcs",
    "codegen_srcs",
    "model_inputs",
)
load(":controller_code_facts.bzl", "FACTS")
```

| Function | Returns | For |
|---|---|---|
| `codegen_srcs(FACTS)` | Tree-relative paths of every source in the captured tree, **excluding** any defining `main()`. | `simulink_codegen_files(paths = …)` |
| `codegen_main_srcs(FACTS)` | Tree-relative paths of the sources in the captured tree defining `main()`; empty if none does. | a separate `simulink_codegen_files` feeding a `cc_binary` |
| `codegen_hdrs(FACTS)` | Tree-relative paths of every header in the captured tree that the generated code includes. | `simulink_codegen_files(paths = …)` |
| `codegen_includes(FACTS, prefix = "", codegen = None)` | Include directories in the captured tree, in code generation's precedence order. `codegen = "<name>"` derives the output-tree prefix; `prefix` is the explicit form (the `simulink_codegen_files` target name plus `/`). Mutually exclusive. | `cc_library(includes = …)` |
| `codegen_defines(FACTS)` | Defines as `KEY=value`, or bare `KEY`, without the `-D`. | `cc_library(defines = …)` |
| `model_inputs(FACTS)` | Workspace-relative paths of the files the build read. A [lower bound](#inputs-what-the-build-read). | checking `simulink_codegen(srcs = …)` |

`codegen_includes` and `codegen_defines` do **not** sort — include order is search precedence.

**What no helper returns**, in two kinds:

- **Recorded, but not projected** — an `outputs` entry whose `role` is neither `source` nor
  `include`, such as an `.arxml` (`role: "other"`) or the `buildInfo.mat` of a referenced
  model or shared-utility library this target generated (`role: ""`). Filter it out of
  `FACTS.outputs` yourself.
- **Not recorded at all** — files the captured tree holds that `outputs` never lists because
  nothing compiles them: `codedescriptor.dmr`, the model's own `buildInfo.mat`, the
  `tmwinternal/` set.

Either kind is reachable by naming its tree-relative path in a
[`simulink_codegen_files`](#simulink_codegen_files) of your own, or by taking the tree artifact
directly. A hand-written `paths` is not covered by the drift check, so it goes stale silently.

**Custom code** that the model's configuration brings in (`CustomSource`, `CustomInclude`, and
the headers that `CustomHeaderCode` includes) is recorded with `anchor: "workspace"`, at its
path in your source tree. `codegen_srcs`,
`codegen_main_srcs`, `codegen_hdrs` and `codegen_includes` skip it. Declare those files in the
`simulink_codegen` target's `srcs` and compile them in your own `cc_library`, with their
directory in its `includes`.

A `FACTS` from an incompatible schema fails during **analysis**, so the `.update_facts`
target that fixes it still loads and runs:

```
ERROR: //codegen/counter:counter_code.srcs: this facts file is schema 4 but
rules_matlab reads schema 5; regenerate it by running the simulink_codegen target's
`.update_facts` target with --run_validations=false.
```

## `simulink_build`

Builds **one** Simulink model's *model-reference simulation target* as a hermetic, cached
`bazel build` action and captures it as that model's `.slxc` Simulink cache file. Feeds
[`simulink_test`](#simulink_test)'s [`deps`](#referenced-models-in-accelerator-mode).

```starlark
simulink_build(
    name = "actuator_control_simtarget",
    model = "Actuator_Control.slx",
    srcs = [],  # the model's own input set, hand-declared
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `model` | label | The model to build (`.slx` / `.mdl`). One label, not a list. Required. |
| `srcs` | label_list | What this model itself reads — `.sldd`, initialization/parameter `.m`, libraries, custom code — and nothing a dependency already covers. Nothing is inferred from the model. |
| `deps` | label_list | The `simulink_build` targets for the models this one **references**. Their cache files are staged for this build, dependency-first, and travel on to whatever depends on this target, as do each dependency's `model` and `srcs`. |
| `project` | label | The MATLAB project the model belongs to — its `.prj` and `resources/` tree, or its `matlab.toml`. Opened before the model loads. See [MATLAB projects](#matlab-projects). |

**Output:** `<name>/<model>.slxc`, holding the model's model-reference simulation target. The
basename is the name Simulink looks up; the target-named directory keeps two targets in one
package apart.

```
bazel-bin/demo/actuator_control_simtarget/Actuator_Control.slxc
```

Provides `DefaultInfo` and [`SimulinkBuildInfo`](#simulinkbuildinfo).

**Requirements.**

- A **C compiler** on the machine or image that runs the action — the one `mex -setup` finds,
  not Bazel's C++ toolchain. The action compiles and links a MEX file, and fails without one.
- The artifact is specific to the **MATLAB release, the platform and the C compiler** that
  produced it, so it does not serve a different operating system or a different compiler.
  Build it where it is consumed; a consumer that does not match it ignores it and builds the
  simulation target itself.
- A model that **builds no simulation target** fails the action. Not every model produces one,
  and the referencing mode does not decide it: the runner asserts the simulation-target payload
  is present, names every payload the cache file does hold, and tells you to remove the target.

**One model per target**, as with [`simulink_codegen`](#one-model-per-target): `model` takes a
single label, never a list, and a hierarchy is one target per model with `deps` mirroring the
references. Two targets for the same model in one dependency closure is an analysis error
naming both.

**`-c` does not re-run the build.** The rule pins its compilation mode, so a `-c opt` build is
a cache hit; under a non-default `-c` the output stays in the default output directory and
`bazel-bin/` does not reach it — see [Outputs](#outputs).

**It generates no code.** A `simulink_build` target is not a `simulink_codegen` dependency and
a `simulink_codegen` target is not a `simulink_build` dependency; the two rules' outputs are
unrelated. [`simulink_modeladvisor_test`](#simulink_modeladvisor_test) takes no `deps`.

[`examples/codegen/modelref`](../examples/codegen/modelref/BUILD.bazel) declares one target per
model of a hierarchy, wired with `deps`.

## `simulink_test`

Runs a Test-Manager `.mldatx` under `bazel test`. JUnit is written to Bazel's
`XML_OUTPUT_FILE`.

```starlark
simulink_test(
    name = "controller_behavior_test",
    test = "controller_tests.mldatx",
    data = ["controller.slx"],  # model + supporting files the .mldatx references
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `test` | label | The Simulink Test file (`.mldatx`). Required. |
| `data` | label_list | Models and supporting files the test references (staged as runfiles). A model in another folder has that folder added to the MATLAB path; see [Model references](#model-references). [`matlab_deps(test = ...)`](#a-mldatx-yields-part-of-a-data) derives a first version of this list: the case data from the `.mldatx` itself, and — at its default `depth = "run"` — the model and harnesses the cases resolve by name. |
| `deps` | label_list | [`simulink_build`](#simulink_build) targets, one per model a case references in **Accelerator** mode. Their cache files — and those of everything their own `deps` reached — are copied into the cache folder the suite uses before it runs. Each dependency's `model` and `srcs` come along. See [Referenced models in Accelerator mode](#referenced-models-in-accelerator-mode). |
| `project` | label | The MATLAB project the model belongs to — its `.prj` and `resources/` tree, or its `matlab.toml`. Opened before the test file loads. See [MATLAB projects](#matlab-projects). |
| `setup` | string | MATLAB to run after `project` opens and before the suite loads, for state the model file cannot hold. A default: a test case that overrides the same variable wins. See [`setup`](#setup). |

**A `.mldatx` in a project needs `project`.** It names its model and its harnesses by **name**,
not by path. With the project open those names resolve; without it the suite loads and every
case errors. `data` still stages every file the cases read.

Its case data is the exception: input, baseline and parameter-set files are recorded as
**paths**, resolved from the test file's own folder, so they come back with no project open at
all — which is what [`matlab_deps(test = ...)`](#a-mldatx-yields-part-of-a-data) exploits.

```starlark
simulink_test(
    name = "controller_test",
    test = "02_Models/controller/test_cases/controller_test.mldatx",
    data = [
        "02_Models/controller/specification/controller.slx",
        "02_Models/controller/specification/data/DD_controller.sldd",
    ] + glob(["02_Models/controller/test_cases/*.xlsx"]),
    project = ":project",
)
```

Simulink's cache and code generation folders are redirected into the action's temporary
directory, so a case that has to build first — a harness containing Stateflow&reg;, a referenced
model — writes nothing into the staged tree. A model or test callback that changes them during
the run is not undone; if the change is still in effect when the run ends, the test prints a
warning naming the new folder. The suite runs from a copy of the `.mldatx` and the files beside
it, so the project named by `project` is the only one opened. Keep a test case's input and
baseline files in the test file's own folder, where Simulink Test looks for them.

**Requires Simulink Test in the MATLAB that runs the action.** The rule probes for it before
loading the suite and fails naming the product; `RULES_MATLAB_SKIP_PRODUCT_PREFLIGHT` set to
any value skips the probe. Without the probe the framework reports the file instead, because
the component that recognizes `.mldatx` is the thing that is absent:

```
Error using matlab.unittest.internal.services.fileextension.FileExtensionService/fulfill
"...\controller_tests.mldatx" is not a supported file.
```

On host execution the install is yours to provision — see [Products on a native Windows
host](toolchains.md#products-on-a-native-windows-host).

### Referenced models in Accelerator mode

A case that references a model in Accelerator mode needs that model's simulation target. Name
a [`simulink_build`](#simulink_build) for the referenced model in `deps` and its `.slxc` is
copied into the cache folder the suite uses, so the target is restored rather than built while
the test runs:

```starlark
simulink_build(
    name = "actuator_control_simtarget",
    model = "02_Models/Actuator_Control/specification/Actuator_Control.slx",
    srcs = ["02_Models/Actuator_Control/specification/data/DD_Actuator_Control.sldd"],
    project = ":project",
)

simulink_test(
    name = "supervisor_test",
    test = "02_Models/Supervisor/test_cases/Supervisor_test.mldatx",
    data = [
        "02_Models/Supervisor/specification/Supervisor.slx",
        "02_Models/Supervisor/specification/data/DD_Supervisor.sldd",
    ] + glob(["02_Models/Supervisor/test_cases/*.xlsx"]),
    deps = [":actuator_control_simtarget"],
    project = ":project",
)
```

**`deps` does not replace `data`.** The suite opens the models, so every file the cases read is
staged in its own right. A `deps` edge carries each dependency's `model` and `srcs`, so a
referenced model's `.slx` and data files are declared once — by the `simulink_build` target
that builds them — and `data` declares the rest.

`deps` is transitive: naming one target stages its `.slxc` and that of every target it depends
on. A model referenced in Normal mode needs no entry. Without an entry the suite still runs,
building the simulation target itself, which needs a C compiler wherever the test runs.

### Test targets in a folder whose path has a space

On Linux and macOS, Bazel's own test runner cannot start a test whose BUILD file sits in a
folder with a space in its path ([bazelbuild/bazel#32105](https://github.com/bazelbuild/bazel/issues/32105)):
the test fails with `: command not found` before MATLAB starts. This applies to every test
rule, including `simulink_test`, `simulink_modeladvisor_test` and `matlab_test`. Build and run
rules work in such a folder, files with spaces in their paths are fine, and Windows is not
affected.

Declare the test in a BUILD file whose folder has no space, and reach the files by relative
path:

```starlark
# models/BUILD.bazel
simulink_test(
    name = "controller_test",
    test = "My Tests/controller_test.mldatx",
    data = ["My Tests/controller.slx"],
)
```

or by label, which keeps the spaced folder's own BUILD file for its build rules:

```starlark
# models/My Tests/BUILD.bazel
exports_files(["controller_test.mldatx", "controller.slx"])

# tests/BUILD.bazel
simulink_test(
    name = "controller_test",
    test = "//models/My Tests:controller_test.mldatx",
    data = ["//models/My Tests:controller.slx"],
)
```

## `simulink_modeladvisor_test`

Runs Model Advisor checks under `bazel test`. Select what runs three ways: an explicit
`check_ids` list; an empty `check_ids` (and no `config`) to run every check available for
the model, enumerated at runtime; or a `config` file. `check_ids` and `config` are
mutually exclusive.

**Verdict:** red **only on a hard check failure** (status *Failed*). Warnings are reported
but do not fail. Checks that do not apply (*Not Run* / *Incomplete*) count as skipped.
Every run prints `N passed, N warning(s), N skipped, N error(s)` and writes the error
count as JUnit `failures`. To make a warning blocking, promote it to an error in the
check's configuration. `observed` adds a second way to go red — a difference against a
committed record of what the run saw; see
[Catching a check that stopped running](#catching-a-check-that-stopped-running).

```starlark
# Explicit checks.
simulink_modeladvisor_test(
    name = "controller_standards_test",
    test = "controller.slx",
    check_ids = [
        "mathworks.jmaab.jc_0011",
        "mathworks.jmaab.na_0002",
    ],
)

# Run every available check.
simulink_modeladvisor_test(
    name = "controller_advisor_all",
    test = "controller.slx",
    check_ids = [],
)

# Run the checks named in a Model Advisor configuration file.
simulink_modeladvisor_test(
    name = "controller_config_gate",
    test = "controller.slx",
    config = "standards.json",
)

# Check one variant: bind its control before the model loads.
simulink_modeladvisor_test(
    name = "controller_highspeed_gate",
    test = "controller.slx",
    config = "standards.json",
    setup = "set_variants('controller', 'highspeed', 400)",
    data = ["set_variants.m"],
)
```

| Attribute | Type | Description |
|---|---|---|
| `name` | string | Target name. |
| `test` | label | The model (`.slx` / `.mdl`) to check. Required. |
| `check_ids` | string_list | Check IDs to run. Empty runs **every** available check. Mutually exclusive with `config`. |
| `config` | label | A Model Advisor configuration file whose checks to run. Mutually exclusive with a non-empty `check_ids`. |
| `data` | label_list | Supporting files the model references (staged as runfiles). A library or referenced model in another folder has that folder added to the MATLAB path; see [Model references](#model-references). |
| `project` | label | The MATLAB project the model belongs to — its `.prj` and `resources/` tree, or its `matlab.toml`. Opened before the model loads. See [MATLAB projects](#matlab-projects). |
| `observed` | label | A committed `.json` report of what a known-good run saw. Compared in-run; a difference is a red test. The only thing here that catches a `data` list that has gone incomplete. See [Catching a check that stopped running](#catching-a-check-that-stopped-running). |
| `setup` | string | MATLAB to run after `project` opens and before the model loads, for state the model file cannot hold — typically the variant control the checks should see. `$(location ...)` resolves against `data`. See [`setup`](#setup). |

> **Check IDs must exist in the resolved MATLAB.** The available set varies between
> installs and toolbox configurations (the JMAAB checks especially); naming a check the
> resolved MATLAB does not have errors with *"The following Check IDs are invalid"*. Prefer
> the core `mathworks.design.*` checks for portability, or an empty `check_ids`. The report
> and any Simulink working files go to a temporary directory, and Simulink's folders are
> pointed there again after the model loads. A callback that moves them while the checks
> run, and leaves them moved, is reported as a warning.

On Linux and macOS, keep the BUILD file out of a folder whose path has a space; see
[Test targets in a folder whose path has a space](#test-targets-in-a-folder-whose-path-has-a-space).

### Catching a check that stopped running

A check whose input was never staged does not **fail** — it does not **run**, and a check that
did not run counts as skipped. So a `data` list that has gone incomplete leaves the gate green
while it checks less than it claims to, and the tally line cannot distinguish *"this check does
not apply to your model"* from *"this check never got the file it needed"*.

The file list is not derivable by reading the model: `sl_customization.m`, a custom check's
callback and the referenced model a compile-based check needs are not reachable from the
`.slx`. [`matlab_deps(advisor = ...)`](#a-model-advisor-run-yields-what-the-checks-read)
produces a starting point; `observed` keeps it honest afterwards by comparing what a run
**saw** against a committed record of it:

```starlark
simulink_modeladvisor_test(
    name = "counter_advisor_warns",
    test = "counter_fail.slx",
    check_ids = ["mathworks.design.OptimizationSettings"],
    observed = "counter_advisor_warns_observed.json",
)
```

Every run writes its own report to the target's undeclared outputs, so creating the committed
copy and refreshing a stale one are the same command:

```bash
bazel run //test:counter_advisor_warns
cp bazel-testlogs/test/counter_advisor_warns/test.outputs/modeladvisor_observed.json \
   test/counter_advisor_warns_observed.json
```

Then add the attribute and commit the file. It is the target's own output, never a hand
edit:

```json
{
  "schema": 1,
  "model": "counter_fail",
  "release": "R2026a",
  "selection": "check_ids",
  "check_ids": [
    "mathworks.design.OptimizationSettings"
  ],
  "tally": { "passed": 0, "warning": 1, "skipped": 0, "error": 0, "total": 1 },
  "checks": [
    {
      "system": "counter_fail",
      "id": "mathworks.design.OptimizationSettings",
      "status": "warning"
    }
  ],
  "observed_inputs": [
    "test/counter_fail.slx"
  ]
}
```

**Generate unsandboxed, verify sandboxed.** `bazel run` is never sandboxed, so its report
records what the checks do when nothing is withheld; a sandboxed `bazel test` reaches only
`data`, so a check that lost its input shows up as a status that moved to `skipped`. Pair the
generator with either sandboxed Linux lane, [`linux_host_sandbox` or
`linux_docker_sandbox`](toolchains.md#what-each-config-gives-you).

On Windows there is no sandbox at all, so both lanes see the same files and the gate degrades
to change detection: it still catches a deleted `data` entry or a toolbox upgrade that stopped
running a check, but it cannot find a hole that is already there.

**What is compared:** each check's status, the check selection (`check_ids` or the config
file's basename), and the MATLAB release. Statuses are compared as the four buckets the verdict
itself uses — `passed`, `warning`, `failed`, `skipped` — so a release that respells *"Not Run"*
is not a difference while a check that stopped running is.

**A `config` target has the stronger case for it.** With `check_ids` a reviewer sees the check
set change in the BUILD file. With `config` it is one `"enable"` flag per check inside a file
the Model Advisor Configuration Editor owns, so disabling a check there leaves every target
using that config passing. The report names the checks that ran, so the same edit is a red
test:

```starlark
simulink_modeladvisor_test(
    name = "AHRS_Voter_advisor",
    test = "02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
    config = "tools/sampleChecks.json",
    data = AHRS_FILES + SHARED_DATA,
    project = ":padvProject",
    observed = "AHRS_Voter_advisor_observed.json",
)
```

For a config target the report records `"selection": "config"` and the file's basename
rather than a `check_ids` list — the path would be a sandbox path, different on every run.

**What is recorded but not compared:** `observed_inputs`, the files MATLAB was seen to
load — the model, every library and referenced model the load pulled in, every open data
dictionary, and every `.m`/MEX outside `matlabroot`, as package-relative paths. This is
where the `data`-writing information is:

```json
  "observed_inputs": [
    "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
    "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/data/DD_AHRS_Voter.sldd",
    "codegen/ProcessAdvisor/02_Models/common/specification/data/csSingleInstance.sldd"
  ]
```

Anything a target declares and this list omits is over-declaration — harmless, and now visible.

It is **not** compared: the list legitimately differs between platforms and releases, so
comparing it would fail a committed file over a change of host.

It is also a floor, not a ceiling, like [`inputs[]`](#inputs-what-the-build-read): a file
opened under a name computed at run time is seen, but a file a MEX opens for itself is not. The
proof of a complete `data` is a sandboxed run that passes.

**A difference is a red test** that names what changed and how to refresh:

```
Model Advisor on counter_fail: the observation report differs from the committed
copy (.../counter_advisor_warns_observed.json):
  counter_fail::mathworks.design.OptimizationSettings: warning -> absent (the check
  did not run at all)
1 check(s) stopped producing a finding. That is what an under-declared `data` looks
like from here: the file a check needed was never staged, Model Advisor could not
run it, and the verdict counts it as skipped, which is why it takes this report
rather than the exit code to notice.
If the change is expected, copy the report this run just wrote over the
committed one:
    bazel-testlogs/<package>/<target>/test.outputs/modeladvisor_observed.json
```

The closing paragraph appears only when a check went to `skipped` or vanished. An ordinary
status change prints its line and nothing else:

```
  counter_fail::mathworks.design.OptimizationSettings: passed -> warning
```

A hard check failure and a difference are reported together in one message rather than
one at a time.

## `matlab_toolchain`

Registers a MATLAB installation as a Bazel toolchain. Configure it through the
[`matlab` module extension](toolchains.md) rather than instantiating the rule; the
extension exposes `release`, `build_id` and `local_docker_image`, wires both launchers automatically,
and keeps `launch_cmd`'s default.

| Attribute | Type | Description |
|---|---|---|
| `release` | string | MATLAB release, e.g. `R2026a`. Required. |
| `launcher_windows` | label | Launcher wrapper invoking the launch command on a native Windows exec platform. Set this, `launcher_posix`, or both. |
| `launcher_posix` | label | Launcher wrapper invoking the launch command on any other exec platform. Set this, `launcher_windows`, or both. |
| `launch_cmd` | string | `matlab-batch` or the `matlab` executable — bare name or full path. Empty (the default) leaves it to the launcher, which runs `matlab-batch` from its `PATH`. Flows into the launcher's `MATLAB_LAUNCH_CMD`. |
| `tools` | label list | Extra files MATLAB needs at run time, such as runtime libraries. Built for the exec platform, staged for every launch, and listed to the launcher in `MATLAB_TOOLS`. See [Toolchain `tools`](#toolchain-tools). |
| `build_id` | string | Optional label for the installation, such as `R2026a_u2`. Nothing reads it; it is added to the environment of every MATLAB build action (`MATLAB_BUILD_ID`) and baked into each test wrapper, so changing it re-runs them. Empty (the default) adds nothing, and existing action keys do not move. Set from `matlab.toolchain(build_id = …)`, or `--repo_env=MATLAB_BUILD_ID`, which wins. |
| `local_docker_image` | string | Digest-pinned **local-docker dev** image for the launcher's `docker run`. Set by the extension in local-docker mode only, from `--repo_env=MATLAB_LOCAL_DOCKER_IMAGE` or `matlab.toolchain(local_docker_image = …)` (the env var wins); empty on the container path, where the container image lives on the exec platform. A floating tag is rejected. |
| `local_docker_env_file` | string | Host path to a Docker&reg; `--env-file`. Set from `--repo_env=MATLAB_LOCAL_DOCKER_ENV_FILE`. |
| `local_docker_license_file` | string | License source surfaced to the container as `MLM_LICENSE_FILE` — a `port@host` network license manager (passed as-is) or a host path to a license file (bind-mounted read-only under `/opt/matlab/licenses`). Set from `--repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE`. A batch token wins when both are set. |
| `local_docker_dynamic_user` | string | `"1"` => in local-docker dev mode the launcher synthesizes a temp passwd/group for the runtime uid/gid and bind-mounts it over `/var/lib/extrausers` (dynamicUser image only). Set from `--repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER`. Empty => off. |

### Single-platform toolchains

A toolchain with only one launcher should constrain its `toolchain()` to that OS, so Bazel
skips it on any other exec platform:

```starlark
toolchain(
    name = "matlab_linux",
    exec_compatible_with = ["@platforms//os:linux"],
    toolchain = ":matlab_linux_impl",  # a matlab_toolchain with launcher_posix only
    toolchain_type = "@rules_matlab//matlab:toolchain_type",
)
```

Without that constraint, a target whose exec platform has no launcher fails analysis.

### Toolchain `tools`

`tools` are staged as inputs of every MATLAB build action and into the runfiles of every
`bazel run`/`bazel test` wrapper, and the launcher receives their paths in `MATLAB_TOOLS`:

- One entry per file, in `tools` order, separated by `:` (`;` on a Windows exec platform).
- In a build action each entry is an exec path, relative to the launcher's working
  directory (the execroot). In a `bazel run`/`bazel test` wrapper each entry is absolute.
- Unset when `tools` is empty.

The stock launchers do not read `MATLAB_TOOLS`; it is for a custom launcher.

To vary `tools` by OS, put the `select()` inside a target you list, such as a `filegroup`.
A `select()` written on the `tools` attribute itself resolves against the target platform,
not the exec platform that runs MATLAB.

## `MatlabToolchainInfo`

Describes a resolved MATLAB installation and how to launch it. Each rule picks the launcher
its own **exec** platform can run, so a Windows host generating code for a non-Windows
target still runs the Windows launcher.

```starlark
ctx.toolchains["@rules_matlab//matlab:toolchain_type"].matlabinfo
```

| Field | Description |
|---|---|
| `release` | MATLAB release string. |
| `launcher_windows` | The launcher for a native Windows exec platform, or `None`: a struct with `file` (the launcher `File`), `files_to_run` and `default_runfiles`. |
| `launcher_posix` | The launcher for any other exec platform, or `None`. Same fields as `launcher_windows`. |
| `tools` | The toolchain's `tools`: a struct with `files` (in order, as `MATLAB_TOOLS` lists them), `files_to_run` (a list, for an action's `tools`) and `runfiles` (for a `bazel run`/`test` wrapper). |
| `launch_cmd` | The launch command, or empty for the launcher's default. |
| `local_docker_image` | Digest-pinned local-docker dev image, or empty. |
| `local_docker_env_file` | Host path to a Docker `--env-file`, or empty. |
| `local_docker_license_file` | Local-docker license source, or empty. |
| `local_docker_dynamic_user` | `"1"` when the launcher must synthesize a user for the runtime uid/gid, or empty. |

## `SimulinkCodegenInfo`

Emitted by [`simulink_codegen`](#simulink_codegen).

| Field | Description |
|---|---|
| `gen_dir` | The tree artifact holding the code generation folder. What [`simulink_codegen_files`](#simulink_codegen_files) copies out of. |
| `facts` | The [build facts](#the-build-facts) JSON `File`. |
| `facts_bzl` | The same facts as a loadable Starlark module, `FACTS = struct(...)`. |
| `code_target` | `"top_model"` or `"model_reference"`. A dependent checks this. |
| `transitive_gen_dirs` | `depset` of this target's `deps` trees, transitively, dependency-first. A dependent stages these plus `gen_dir`. |
| `source_closure` | `depset` of this target's `model` and `srcs` plus the same from every target it depends on. |

## `SimulinkBuildInfo`

Emitted by [`simulink_build`](#simulink_build).

| Field | Description |
|---|---|
| `slxc` | The `.slxc` `File`, holding this model's model-reference simulation target. |
| `model` | The model `File` this target built. |
| `transitive_slxc` | `depset` of this target's `.slxc` plus every dependency's, dependency-first. A dependent stages all of them. |
| `source_closure` | `depset` of this target's `model` and `srcs` plus the same from every target it depends on. |

<!-- Copyright 2026 The MathWorks, Inc. -->
