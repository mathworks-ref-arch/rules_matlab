# rules_matlab examples

A standalone Bazel&trade; module that consumes `rules_matlab` via a `local_path_override`, so it
mirrors what a real consumer writes.

## Setup

1. **Point the build at a digest-pinned MATLAB&reg; image** (`…@sha256:…`) with `matlab-batch`
   on `PATH`. A floating tag is rejected. The image in `platforms.bzl` is a placeholder:
   either edit that `image` value, or set
   `common --repo_env=MATLAB_CONTAINER_IMAGE=…@sha256:…` in your `user.bazelrc`, which
   substitutes it without touching a tracked file. For local-docker dev the image comes
   from `matlab.toolchain(local_docker_image = …)` or `MATLAB_LOCAL_DOCKER_IMAGE` instead;
   setting a local-docker image and `MATLAB_CONTAINER_IMAGE` together is an error. To build
   an image, see [Building a known-good MATLAB
   image](../docs/toolchains.md#building-a-known-good-matlab-image).

2. **Copy `user.example.bazelrc` to `user.bazelrc`.** It defines one named config per host
   + mode, each inert until selected. Fill in the fields for the config you will use (image
   digest, license-token path):

   ```bash
   bazel run  //:hello --config=linux_docker_sandbox
   bazel test //...    --config=win_host
   ```

   | Config | MATLAB runs | Sandboxed | Disk cache | Remote cache |
   |---|---|---|---|---|
   | `linux_host_sandbox` | Host | ✅ | ✅ | ✅ |
   | `win_host` | Host | ❌ Unavailable on Windows&reg; | ✅ | ✅ |
   | `linux_docker_sandbox` | Sibling container | ✅ Opt-in | ✅ | ✅ |
   | `win_docker` | Sibling container | ❌ Unavailable on Windows | ✅ | ✅ |

   Sandboxing makes an under-declared input fail loudly instead of being silently found on
   the host, so run a suspected build bug under a Linux&reg; lane. Windows registers no sandbox
   strategy at all. Local-docker is sandboxable wherever the Docker&reg; daemon shares Bazel's
   kernel — a local `dockerd` on Linux or in WSL — which
   `--repo_env=MATLAB_LOCAL_DOCKER_SANDBOX=1` opts into. See [What each config gives
   you](../docs/toolchains.md#what-each-config-gives-you) and [Local-docker and
   sandboxing](../docs/toolchains.md#local-docker-and-sandboxing).

   The committed facts files are portable across configs.

   To skip typing `--config`, add `common --config=<name>` at the end of your
   `user.bazelrc`. Two more configs cover remote execution, and they are
   alternatives to each other:

   | Config | Executor | Defined in |
   |---|---|---|
   | `remote` | A shared Buildbarn cluster; two exec platforms, one per image | `.bazelrc` (platforms) + your `user.bazelrc` (endpoint, image digests) |
   | `remote_minikube` | The local Minikube deployment in [`tools/minikube-buildbarn/`](../tools/minikube-buildbarn/); one exec platform, whose image is a local image ID | `user.example.bazelrc` |

   Both need a **Linux/WSL client**: no C++ toolchain is registered here, so the one
   auto-detected on the client is used, and a Windows client detects a Windows
   toolchain that no Linux exec platform can satisfy.

   Comment out any `common --config=<local config>` line before selecting either —
   `--extra_execution_platforms` accumulates, so a local platform joins the list ahead of the
   container one and wins for every action.

3. **Turn on a cache** (optional; the first build is slow). The directory is created for
   you:

   ```bash
   bazel build //... --disk_cache=<abs-path>/bzlcache
   ```

   A second build serves every MATLAB action, extraction and C++ compile from cache. Add
   `build --disk_cache=<abs-path>/bzlcache` to `user.bazelrc` to make it permanent. On Windows
   use a native path (`d:/...`), not a Git&trade; Bash one (`/d/...`).

   Switching optimization level costs no MATLAB run — the MATLAB actions pin their compilation
   mode, so only the C++ actions and the extractions feeding them re-run:

   ```bash
   bazel build //...
   bazel build //... -c opt
   ```

   Add `--execution_log_json_file=<abs-path>/exec.json` to see which actions ran. See
   [Outputs](../docs/rules.md#outputs) for where the generated code lives under a
   non-default `-c` — it is not under `bazel-bin/`.

   Every config can also use a remote cache; see [Cache
   commands](../docs/toolchains.md#cache-commands). On a lane that does not enforce declared
   inputs, read it without publishing to it — [Sharing a cache from a lane that does not
   enforce](../docs/toolchains.md#sharing-a-cache-from-a-lane-that-does-not-enforce).

### Using a different release

The examples declare R2026a and their models are saved in R2023b, so use R2023b or newer:
an older release cannot load them (`Simulink:Commands:LoadingNewerModel`). The MATLAB your
lane launches must be the release declared. Toolchain resolution does not check that (see
"Global: what MATLAB toolchain resolution requires" in `user.example.bazelrc`); the
committed facts files and Model Advisor reports record the release, so a mismatch shows up
there. To use another release, change `release` in `MODULE.bazel`'s
`matlab.toolchain(...)` and `RELEASE` in `platforms.bzl`. Then refresh every facts file,
because each one records the release and the build fails until it matches:

```bash
for t in $(bazel query 'kind("simulink_codegen_facts_update rule", //...)'); do
  bazel run "$t" --run_validations=false
done
```

Under Git Bash, run `export MSYS_NO_PATHCONV=1` first, or the `//` labels in that loop are
rewritten (see "GIT BASH USERS" in `user.example.bazelrc`).

The two Model Advisor reports, `test/counter_advisor_warns_observed.json` and
`codegen/ProcessAdvisor/AHRS_Voter_advisor_observed.json`, record the release too, and their
tests fail until each is refreshed. See [Catching a check that stopped
running](../docs/rules.md#catching-a-check-that-stopped-running).

## End-to-end demo

`demo/` runs one Simulink&reg; model (`controller.slx`) through the whole rule set —
`simulink_codegen` for the code, `simulink_test` and `simulink_modeladvisor_test` quality
gates, and ordinary `cc_*` rules to compile the result.

```bash
bazel build //demo:controller_code   # generated code + build facts
bazel test  //demo/...               # both quality gates
bazel build //demo:controller_app    # model in, executable out
```

That last step names no MATLAB rule and needs no license — the committed
`controller_code_facts.bzl` is the only thing that crosses.

`codegen/` runs the same chain over more models, one subfolder per example:

| Package | What it is |
|---|---|
| `codegen/counter/` | The baseline, and the tutorial — every step explained in order. |
| `codegen/counter_with_main/` | The same rule over a model that generates its own `main()`. |
| `codegen/counter_extmode/` | The same rule with *External mode* on, where `defines` is load-bearing. |
| `codegen/autosar/` | A component rather than a program: ARXML out, no entry point, no `cc_library`. |
| `codegen/variant/` | One model with a Simulink variant, one target per variant value, each selecting its own with `setup`. |
| `codegen/modelref/` | A four-model reference hierarchy with `deps`, plus hand-written sources alongside generated ones, and `simulink_build` simulation targets for the three referenced models. |
| `codegen/cross_package/` | A model, the model it references, the library that one links to and the top model's data dictionary, each in its own package. Each target names what it needs from another package by label; none adds a path. |
| `codegen/ProcessAdvisor/` | The largest one: a real five-model MATLAB project, so every target carries `project`. Both test rules, and both `matlab_deps` subjects. Written up step by step in its own [`BAZEL.md`](codegen/ProcessAdvisor/BAZEL.md). |

```bash
bazel build //codegen/counter:counter_app
```

## Required toolboxes

Each example needs the MATLAB products its workflow uses; a missing one fails the action with
MATLAB's own message naming the toolbox. The project's Docker images ship all of these. On host
execution the install is yours to provision — see [Products on a native Windows
host](../docs/toolchains.md#products-on-a-native-windows-host) for the `mpm` command and the
one failure that names a file rather than a product. To check an install, run `bazel run
//:MATLAB_version`.

| Example area | Required products |
|---|---|
| `//:hello`, `//:MATLAB_version`, `//:MATLAB_version_txt`, `//:userid`, `//:MATLAB_license`, `//:save_mat`, `//:gen_many`, `//:t_pass`, `//:concurrent_*` | **MATLAB** only |
| every `codegen/` package except `autosar/`, and `//demo:controller_code` | **MATLAB**, **Simulink**, **MATLAB Coder&trade;**, **Simulink Coder&trade;**, **Embedded Coder&reg;** |
| `//codegen/autosar:autosar_counter_code` | the codegen set **plus AUTOSAR Blockset** |
| `simulink_test` targets | the codegen set **plus Simulink Test&trade;** |
| `simulink_modeladvisor_test` targets | **Simulink** **plus Simulink Check&trade;** |
| `simulink_build` targets | **Simulink** **plus a C compiler** where the action runs — not a MATLAB product, and not one the project's images ship |

The `simulink_build` targets need a C compiler wherever their action runs — the one `mex -setup`
finds, not Bazel's C++ toolchain. No other MATLAB target here needs one. The `cc_*` targets in
`codegen/` and `demo/` need a compiler and no MATLAB. No C++ toolchain is registered here —
`rules_cc` auto-detects the host's (MSVC on Windows, `gcc`/`clang` elsewhere), so install one
and there is nothing to configure. To see which one was picked:

```bash
bazel build --nobuild //codegen/counter:counter --toolchain_resolution_debug=cpp
```

## Targets

### `BUILD.bazel` — `matlab_run` / `matlab_build` / `matlab_test`

| Target | Rule | Description |
|---|---|---|
| `//:hello` | `matlab_run` | Runs a one-line statement — the smallest check that the toolchain launches MATLAB. |
| `//:MATLAB_version` | `matlab_run` | Runs `ver`; prints the release and every installed toolbox. |
| `//:userid` | `matlab_run` | Runs `!id`; prints the uid/gid MATLAB runs as inside the container. |
| `//:MATLAB_license` | `matlab_run` | Prints a redacted `MLM_LICENSE_TOKEN` / `MLM_LICENSE_FILE` as MATLAB sees them. |
| `//:concurrent_1` … `//:concurrent_4` | `matlab_run` | Four independent targets printing pid + version; run in parallel to show each gets its own temp/container. |
| `//:save_mat` | `matlab_build` | Writes a declared output (`out.mat`), referenced via `$(location out.mat)`. |
| `//:MATLAB_version_txt` | `matlab_build` | The `ver` output captured into a declared file, so `bazel build` alone exercises a remote executor. |
| `//:gen_many` | `matlab_build` (`out_dir`) | Fills a tree-artifact directory, referenced via `$(OUT_DIR)`. |
| `//:t_pass` | `matlab_test` | `assert(1 == 1)` as a Bazel test; the exit code is the verdict. |

### `codegen/`

One subfolder per example. The `counter`-family and `autosar` targets are the **same rule
with no distinguishing attributes** — they differ only in which model they name, because the
model's Configuration Parameters decide what is generated. Each produces a tree artifact
holding the code generation folder in its natural layout, plus `<name>_buildinfo.json` and a
loadable `<name>_facts.bzl` (see [rules.md](../docs/rules.md#the-build-facts)).

Each also declares `<name>.update_facts`:

```bash
bazel run  //codegen/counter:counter_code.update_facts --run_validations=false
git diff codegen/counter/counter_code_facts.bzl
```

The committed facts file is checked on every build, including for `.update_facts` — hence the
flag.

Loading the committed file and handing the struct back —

```starlark
load(":counter_code_facts.bzl", "FACTS")

simulink_codegen(name = "counter_code", model = "counter.slx", facts = FACTS)
```

— is what makes `//codegen/counter:counter_code.srcs`, `.hdrs` and `.main_srcs` exist. A role
the closure has nothing for is **omitted rather than declared empty**: `codegen/autosar/` has
no `.main_srcs`.

Writing `simulink_codegen_files` by hand covers a list no helper projects — a subset of the
closure, an `.arxml`, a generated makefile. `codegen/modelref/` does both, and its
`:model_top_code_descriptor` is the hand-written form.

#### `codegen/counter/` — the baseline

| Target | Rule | Description |
|---|---|---|
| `:counter_code` | `simulink_codegen` | Code generation from `counter.slx`. `counter_code_buildinfo.json` shows the runtime sources copied in under `_matlabroot/`, so the capture is self-contained. |
| `:counter_code.update_facts` | `simulink_codegen_facts_update` | Copies the generated facts `.bzl` over the committed copy. Runs no MATLAB. |
| `:counter_code.srcs` | `simulink_codegen_files` | The sources named in the facts file, as labels a `cc_library` can take. `paths = codegen_srcs(FACTS)`, which drops `rt_main.c`. |
| `:counter_code.hdrs` | `simulink_codegen_files` | The headers. Separate because `cc_library` separates `srcs` from `hdrs`. |
| `:counter_code.main_srcs` | `simulink_codegen_files` | Just the example `main()` — `_matlabroot/rtw/c/src/common/rt_main.c` for this model. |
| `:counter` | `cc_library` | Compiles the generated code, with `defines` and `includes` projected from `FACTS`. Delete either and the build fails; the `BUILD.bazel` comment names the error. |
| `:counter_app` | `cc_binary` | Links that library with the example `main()`. Built rather than run: with MAT-file logging off, `rt_main.c` steps forever. |

#### `codegen/counter_with_main/` — the model generates its own entry point

| Target | Rule | Description |
|---|---|---|
| `:counter_code_with_main` | `simulink_codegen` | Same rule; `ert_main.c` appears because the model turns *Generate an example main program* on. There is no rule attribute for it. |
| `:counter_code_with_main.srcs`, `.hdrs`, `.main_srcs` | `simulink_codegen_files` | `.main_srcs` holds `counter_with_main_ert_rtw/ert_main.c`, where `counter`'s holds `rt_main.c` from the installation. Same `codegen_main_srcs(FACTS)` projection; neither `BUILD.bazel` names a file. |
| `:counter_with_main` | `cc_library` | The same shape over a closure with **no `_matlabroot/` files** — a model generating its own `main()` stops needing the installation's runtime harness. |
| `:counter_with_main_app` | `cc_binary` | Links against the generated `ert_main.c`. |

#### `codegen/counter_extmode/` — External mode, and the `defines` it needs

| Target | Rule | Description |
|---|---|---|
| `:counter_extmode_code` | `simulink_codegen` | `counter.slx` with *External mode* on. One checkbox grows the `_matlabroot/` closure and the defines, with nothing added to `BUILD.bazel`. |
| `:counter_extmode_code.srcs`, `.hdrs`, `.main_srcs` | `simulink_codegen_files` | The same three targets from the same one `facts` attribute. |
| `:counter_extmode` | `cc_library` | Delete `defines` and `ext_work.c` fails to compile: its body is behind `#ifdef EXT_MODE`. The `BUILD.bazel` comment has the diagnostics. |
| `:counter_extmode_app` | `cc_binary` | Its `linkopts` names the platform's sockets library (`ws2_32.lib` on Windows) in a hand-written `select()` — a property of the host, not of the model. |

#### `codegen/autosar/` — a component, not a program

| Target | Rule | Description |
|---|---|---|
| `:autosar_counter_code` | `simulink_codegen` | A model mapped to an AUTOSAR software component (**AUTOSAR Blockset**). The `.arxml` files land where code generation put them, tagged `role: other`, `group: ARXML`. No helper returns them; take them from the tree or name them in your own `simulink_codegen_files`. |
| `:autosar_counter_code.srcs`, `.hdrs` | `simulink_codegen_files` | Extraction only — no `cc_library`, no `cc_binary`, and no `.main_srcs`. Compiling the component needs the RTE headers your AUTOSAR authoring tool supplies; the `BUILD.bazel` comment has the exact `C1083`. |

#### `codegen/variant/` — one model, one target per variant value

| Target | Rule | Description |
|---|---|---|
| `:variant_mode1_code` | `simulink_codegen` | `variant_ctrl.slx` with `ctrlMode = 1`, bound by `setup` before the model loads. Emits a gain of 2. |
| `:variant_mode2_code` | `simulink_codegen` | The same model with `ctrlMode = 2`. Emits a gain of 10, so the two captured trees really differ. |
| `:variant_fn_code` | `simulink_codegen` | The mode 2 selection written as a call into `set_variants.m`, declared in `srcs`. Byte-identical output to `:variant_mode2_code` apart from the generation timestamp. |
| `:variant_slow_code` | `simulink_codegen` | The other `set_variants.m` profile, and the one target carrying `facts_name` — its facts are committed as `variant_slow.bzl` rather than `variant_slow_code_facts.bzl`. |
| `:variant_mode2_deps` | `matlab_deps` | The same control bound for dependency analysis. Without `setup` its default `compile` depth fails on the unbound control. |
| `:variant_sim_slow`, `:variant_sim_fast` | `simulink_build` | One simulation target per variant value, over `variant_sim.slx` — a second model because a simulation target is a MEX, so this one needs `GenCodeOnly` off. |

The variant's `VariantActivationTime` is `update diagram`, so only the active choice
reaches the generated code. A missing `setup` is an error, not a default:
`Simulink:VariantCompile:SemanticErrorInConditionExpression`.

#### `codegen/modelref/` — a model reference hierarchy

| Target | Rule | Description |
|---|---|---|
| `:shared_util_code` | `simulink_codegen` | The bottom of the diamond, and the first `code_target = "model_reference"` target — it builds into `slprj/ert/shared_util/`, not `shared_util_ert_rtw/`. It also owns the shared utilities in `slprj/ert/_sharedutils/`: `look1_binlxpw.c`, `look1_binlxpw.h` and `const_params.c`, from its Lookup Table. |
| `:model_a_code`, `:model_b_code` | `simulink_codegen` | The two middle nodes, each with `deps = [":shared_util_code"]`. Apart from the shared banner template, `model_a_code`'s `srcs` is empty — everything else arrives through the `deps` edge, declared once by the target that owns it. `model_b` has a Lookup Table of its own with *Generate shared constants* off, so its table data stays in `model_b_data.c`. With it on, Simulink adds the data to `shared_util`'s `_sharedutils/const_params.c`, and the build fails with `stagedSourceChanged`. See [Model references](../docs/rules.md#model-references). |
| `:model_top_code` | `simulink_codegen` | The top: two `deps`, two `srcs`, for a four-model hierarchy. Four actions run and `shared_util` **once** — the log says `1 of 4 models built (3 models already up to date)`. Its entry point is the generated `ert_main.c`, so nothing in the hierarchy comes from the MATLAB installation. |
| `:*.srcs` / `.hdrs` for all four | `simulink_codegen_files` | Eight extraction targets from four `facts` attributes. Only `model_top_code` gets a `.main_srcs`; a referenced model has no entry point. |
| `:shared_util`, `:model_a`, `:model_b`, `:model_top` | `cc_library` | One per model, `deps` mirroring the codegen graph and the `#include` graph. Delete `model_a`'s `deps` line and it stops at `Cannot open include file: 'shared_util.h'`. All four use `local_defines` rather than `defines`, because each model's facts carry their own `-DMODEL=<name>` and `defines` propagate. |
| `:model_top_app` | `cc_binary` | Four models linked from one `deps` line, with the generated `ert_main.c` as `main()`. |
| `:model_top_custom_app` | `cc_binary` | **A hand-written source beside the generated ones**: `srcs = ["model_top_main.c"]`, calling `model_top_initialize` / `_step` / `_terminate` and reading the data dictionary's `TopGain` through the generated header. The declared targets are ordinary labels, so `[":model_top_code.srcs", "my_file.c"]` is just as valid. |
| `:model_b_deps` | `matlab_deps` | `bazel run` it to print a starting-point `srcs` list read out of `model_b.slx`. Review the output. At the default `compile` depth it finds `model_b_extra.m`, which `model_b_params.m` reaches through a computed filename; `:model_b_static_deps` (`depth = "static"`) does not. |
| `:model_top_code_descriptor` | `simulink_codegen_files` | **Written by hand**, for `model_top_ert_rtw/codedescriptor.dmr`, which no helper returns. Two caveats in the `BUILD.bazel` comment: a hand-written `paths` is not covered by the drift check, and it names a directory that changes if the model is renamed. |
| `:shared_util_simtarget` | `simulink_build` | The bottom of the diamond again, and a different artifact from the same model: the model-reference simulation target a parent needs before it can simulate a Model block that references `shared_util`, captured as `shared_util.slxc`. Same `srcs` as `:shared_util_code` — the same model reads the same files. |
| `:model_a_simtarget`, `:model_b_simtarget` | `simulink_build` | The two middle nodes, each with `deps = [":shared_util_simtarget"]`, so `shared_util`'s simulation target is built **once** and this build restores it rather than rebuilding it. There is deliberately no `model_top_simtarget`: the top of the diamond is the model that simulates, and it is referenced by nothing. |
| `:packngo_parity_test` | `matlab_test` | Generates `model_top`'s hierarchy in a temporary folder and compares the file list the rules use with what packNGo packs for the same build, path by path. |

All four models point at `mdlref_banner.cgt`, a file banner template with the date and
model-version tokens removed, so a save that does not change the logic produces byte-identical
`.c` and `.h` and the downstream compiles stay cache hits, except `shared_util`'s
`_sharedutils/const_params.c`, whose banner no template controls. It is **optional**. See
[Optional: a file banner a save does not change](../docs/rules.md#optional-a-file-banner-a-save-does-not-change).

The three `simulink_build` targets are tagged `manual` and must be built explicitly, by label:
they need a C compiler where the action runs, which the project's pinned Linux image does not
have. Nothing here consumes them — this example ships no `.mldatx`. See
[`simulink_build`](../docs/rules.md#simulink_build).

#### `codegen/cross_package/` — one hierarchy, four packages

`cross_top` references `cross_child` in `child/`, which links to the `Scale` block in
`lib/cross_lib.slx`; `cross_top` reads its input from `data/cross_data.sldd`. No
`BUILD.bazel` adds a path: each rule puts the folders of the files it receives that are
found by name on the MATLAB path. See
[Model references](../docs/rules.md#model-references).

| Target | Rule | Description |
|---|---|---|
| `child:cross_child_code` | `simulink_codegen` | `code_target = "model_reference"`, with the library in `srcs` by label. |
| `child:cross_child_simtarget` | `simulink_build` | The child's simulation target, from the same labels. `manual`, as in `modelref/`. |
| `:cross_top_code` | `simulink_codegen` | The dictionary in `srcs`; the `deps` edge carries the child's model and the library with its code. |
| `:cross_top_test` | `simulink_test` | Simulates `cross_top`, with the other two model files and the dictionary in `data`, and checks that the library's gain applies (`y = 2`). |
| `:cross_top_advisor` | `simulink_modeladvisor_test` | The same `data`, and a check that fails if any of the three files is not found. |

`cross_child_simtarget` is `manual`, so `bazel test //codegen/cross_package/...` skips it and
leaves `simulink_build`'s path handling unexercised; build it by label to cover that rule too.

#### `codegen/ProcessAdvisor/` — a real MATLAB project, five models

A shipping MATLAB project rather than a model in a folder, so every target carries the same
`project` label and the models find their dictionaries and requirement sets by name off the
project's path. Its `BUILD.bazel` is built up step by step in
[`BAZEL.md`](codegen/ProcessAdvisor/BAZEL.md).

| Target | Rule | Description |
|---|---|---|
| `:AHRS_Voter_code` and four more | `simulink_codegen` | One per model. The four leaves are `code_target = "model_reference"`; `Flight_Control_code` is the top and takes all four as `deps`. Every one names `project = ":padvProject"`. |
| `:Flight_Control_app` | `cc_binary` | Five models linked from one `deps` line, over the `cc_library` per model. |
| `:AHRS_Voter_test`, `:OuterLoop_Control_test` | `simulink_test` | The project's own Test-Manager files, run in place. `project` is what makes the model and harness **names** in a `.mldatx` resolve. |
| `:AHRS_Voter_advisor` and four more | `simulink_modeladvisor_test` | `config = "tools/sampleChecks.json"` — the project's own Model Advisor configuration, rather than `check_ids` in the `BUILD.bazel`. |
| `:AHRS_Voter_deps` | `matlab_deps` | The `model` subject **with** `project`. Leave the attribute off and the same run writes a short list, with nothing in the output saying so. |
| `:OuterLoop_Control_test_deps` | `matlab_deps` | The `test` subject: reads a `.mldatx` for the case data its cases point at by path, which is the half of a `simulink_test`'s `data` you would otherwise `glob()`. Needs no `project`. |

### `demo/` — one model, whole rule set, ending in an executable

| Target | Rule | Description |
|---|---|---|
| `//demo:controller_code` | `simulink_codegen` | Code generation from `controller.slx` — the captured folder plus the build facts. |
| `//demo:controller_behavior_test` | `simulink_test` | Runs the Test-Manager `.mldatx`; a failing case turns it red. |
| `//demo:controller_standards_test` | `simulink_modeladvisor_test` | Runs JMAAB Model Advisor checks; red only on a hard failure. |
| `//demo:controller_code.srcs`, `.hdrs`, `.main_srcs` | `simulink_codegen_files` | Declared by `simulink_codegen` from its `facts` attribute; no target in `BUILD.bazel` names a generated file. |
| `//demo:controller` | `cc_library` | The generated code compiled by Bazel's C++ rules, with defines and include order from `FACTS`. |
| `//demo:controller_app` | `cc_binary` | `controller.slx` → generated C → linked binary, in one `bazel build`. |

### `test/` — `simulink_test` / `simulink_modeladvisor_test`, including negative paths

| Target | Rule | Description |
|---|---|---|
| `//test:counter_test` | `simulink_test` | The passing path. |
| `//test:counter_fail_test` | `simulink_test` | A failing Test-Manager case → red test. `manual`; invoke explicitly. |
| `//test:counter_advisor` | `simulink_modeladvisor_test` | An explicit list of checks — the passing path. |
| `//test:counter_advisor_all` | `simulink_modeladvisor_test` | Every available check (empty `check_ids`). Hundreds of checks, so `manual`. |
| `//test:counter_advisor_warns` | `simulink_modeladvisor_test` | `counter_fail.slx` trips the core `mathworks.design.OptimizationSettings` check (Warning). A warning is reported but not red, so this stays green. |
| `//test:matlab_deps_selftest` | `matlab_test` | Runs all three `matlab_deps` runner files' own self-checks, locating them in the runfiles rather than by a hardcoded path. |

## Layout

| File | Purpose |
|---|---|
| `MODULE.bazel` | Depends on `rules_matlab`, configures + registers the MATLAB toolchain. |
| `platforms.bzl` | Declares the exec platforms (container + local-docker). |
| `BUILD.bazel` | `matlab_run` / `matlab_build` / `matlab_test` targets. |
| `demo/` | End-to-end: one model through codegen + both test rules + `cc_*`. |
| `codegen/` | `simulink_codegen` (plus `simulink_build` in `modelref/` and `cross_package/`), one subfolder per example: `counter/`, `counter_with_main/`, `counter_extmode/`, `autosar/`, `variant/`, `modelref/`, `cross_package/`, `ProcessAdvisor/`. |
| `test/` | `simulink_test` / `simulink_modeladvisor_test`, including negative-path targets. |
| `user.example.bazelrc` | Machine-local, secret-referencing config to copy. |

<!-- Copyright 2026 The MathWorks, Inc. -->
