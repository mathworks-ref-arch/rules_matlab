# MATLAB and Simulink Rules for Bazel

`rules_matlab` makes **MATLAB&reg;** and **Simulink&reg;** native in Bazel&trade;. A Simulink model builds,
tests, and generates code with the same `bazel build` and `bazel test` commands as the rest of
your repository, next to your C++ and Python&reg; code.

You supply your own licensed MATLAB. This module ships only the Bazel integration.

![BUILD.bazel targets go through Bazel and rules_matlab. On a cache miss MATLAB runs on a
remote executor, in a local container, or on a host install; generated code and test
results are cached and shared.](docs/images/overview.svg)

## Features

Without a shared integration, each team wraps MATLAB in its own scripts, and Bazel can
neither cache those steps nor tell when generated code is out of date. `rules_matlab` makes
each step a Bazel target, built on Bazel's own conventions:

- **Code generation and tests as targets.** `simulink_codegen` output feeds `cc_library` and
  `cc_binary` directly. Simulink Test&trade; runs and Model Advisor checks are `bazel test`
  targets, and Simulink Test results come out as JUnit XML.
- **MATLAB as a toolchain.** MATLAB is a Bazel
  [toolchain](https://bazel.build/extending/toolchains), resolved the same way Bazel finds a
  C++ or Python compiler. Targets never name a MATLAB, so changing the release or moving from
  a laptop to remote execution leaves every target unchanged.
- **One interface, three ways to provide MATLAB.** A container image pinned by digest for
  remote execution and CI, the same image run on your own machine, or MATLAB installed on the
  host. The rules behave the same with each.
- **Only what changed re-runs.** Each model in a model-reference hierarchy is its own target.
  A MATLAB action re-runs only when one of its inputs changes, such as the model, a file you
  declared, or a model it references. Everything else comes from the cache, with no MATLAB
  launch and no license used. See [When MATLAB runs](docs/when-matlab-runs.md).
- **Shared results.** With a remote cache, a result built once serves every developer and CI
  job. A build served from the cache, generated code included, needs no MATLAB on the
  developer's machine.
- **Stale file lists fail the build.** The list of generated files is committed and
  re-checked on every build.

<p align="center">
  <img src="docs/images/model-reference-rebuild.svg" width="440"
       alt="A top model references two sub-models that share utilities. One sub-model is edited:
            it and the top model re-run, and the other sub-model and the shared utilities are
            reused from cache.">
</p>

## Getting started

1. Check the [requirements](#requirements), then add the module as shown in
   [Installation](#installation).
2. Run the consumer module in [`examples/`](examples/). Its [setup](examples/README.md#setup)
   points it at your MATLAB and gets `bazel test //...` running.
3. Look up rule attributes and providers in [`docs/rules.md`](docs/rules.md).

## Rules

| Rule | Command | What it does |
|---|---|---|
| `matlab_run` | `bazel run` | Runs a MATLAB statement. |
| `matlab_build` | `bazel build` | Runs a MATLAB statement as a cached action with declared outputs. |
| `matlab_test` | `bazel test` | Runs a MATLAB statement; exit code is the verdict. |
| `simulink_codegen` | `bazel build` | Generates code from one Simulink model and captures the result. Fails the build if the committed file list is stale. |
| `simulink_codegen_files` | `bazel build` | Copies named files out of a captured tree for `cc_*` rules. |
| `simulink_codegen_facts_update` | `bazel run` | Writes the generated file list into your source tree. |
| `simulink_build` | `bazel build` | Builds one Simulink model's model-reference simulation target and captures it as the model's `.slxc`, for `simulink_test` to stage. Needs a C compiler where the action runs. |
| `simulink_test` | `bazel test` | Runs a Simulink Test `.mldatx`, with JUnit output. |
| `simulink_modeladvisor_test` | `bazel test` | Runs Model Advisor checks. |
| `matlab_deps` | `bazel run` | Optional bootstrap: writes what a model, a Simulink Test run or a Model Advisor run depends on to a `.bzl`, for a first `srcs` or `data`. |

Also public: the `codegen_*` facts helpers and the `matlab` module extension. See
[`docs/rules.md`](docs/rules.md).

## Requirements

### MathWorks Products (https://www.mathworks.com)

R2026a is the primary release. The examples also passed on R2023b through R2026b on the Linux
Docker sandbox lane. A rule needs only the products it invokes:

- [MATLAB](https://www.mathworks.com/products/matlab.html) — every rule.
- [Simulink](https://www.mathworks.com/products/simulink.html) — the `simulink_*` rules.
- [Simulink Coder&trade;](https://www.mathworks.com/products/simulink-coder.html) and
  [MATLAB Coder&trade;](https://www.mathworks.com/products/matlab-coder.html) — `simulink_codegen`.
- [Embedded Coder&reg;](https://www.mathworks.com/products/embedded-coder.html) —
  `simulink_codegen` with an ERT-based system target file.
- [Simulink Test](https://www.mathworks.com/products/simulink-test.html) — `simulink_test`.
- [Simulink Check&trade;](https://www.mathworks.com/products/simulink-check.html) —
  `simulink_modeladvisor_test` with the MAB and JMAAB checks.

The products each example needs: [examples → Required
toolboxes](examples/README.md#required-toolboxes).

You supply a licensed MATLAB one of three ways: **(a)** a container image with MATLAB
installed at a fixed path and `matlab-batch` on `PATH`, for remote execution; **(b)** that
same image run via `docker run` on a dev/CI machine (local-docker mode); or **(c)** MATLAB
installed natively on the host, no Docker&reg;. See
[docs/toolchains.md](docs/toolchains.md#providing-matlab).

### 3rd Party Products

- [Bazel](https://bazel.build) 8.x with Bzlmod (see `.bazelversion`).
- [Docker](https://www.docker.com) — for local-docker mode and for building a MATLAB image.
- A **C compiler** wherever a `simulink_build` action runs. See
  [`simulink_build`](docs/rules.md#simulink_build).

## Installation

Add the dependency to your `MODULE.bazel` (use the latest released version):

```starlark
bazel_dep(name = "rules_matlab", version = "0.1.0")
```

Configure and register a toolchain through the module extension. A toolchain names the
release only; where MATLAB runs is set by the exec platform below:

```starlark
matlab = use_extension("@rules_matlab//matlab:extensions.bzl", "matlab")
matlab.toolchain(
    release = "R2026a",
)
use_repo(matlab, "matlab_toolchains")

register_toolchains("@matlab_toolchains//:all")
```

Toolchains are version-gated: one resolves only against an exec platform declaring the
matching release. Declare the platform with the helper the extension generates into the
`@matlab_toolchains` hub. The digest-pinned image goes here:

```starlark
# In a BUILD.bazel file:
load("@matlab_toolchains//:platforms.bzl", "matlab_exec_platform")

matlab_exec_platform(
    name = "matlab_container_platform",
    release = "R2026a",
    image = "docker.io/mathworks/matlab@sha256:<digest>",
)
```

Then select it — see `examples/user.example.bazelrc`.

- If the platform is not yours to edit, substitute the image with
  `--repo_env=MATLAB_CONTAINER_IMAGE=…@sha256:…`. It replaces a declared image and never
  adds one. See [Machine-local
  configuration](docs/toolchains.md#machine-local-configuration).
- On a remote executor, compiling generated code needs a **second** exec platform,
  declared with the hub's `generic_exec_platform` helper and registered first. See
  [Remote execution needs two exec
  platforms](docs/toolchains.md#remote-execution-needs-two-exec-platforms).
- Remote builds are driven from Linux&reg;, WSL, or CI, not from a native Windows&reg; host. A
  Windows host builds locally, where every rule works given an install that has the
  products those rules invoke. See [Remote execution is driven from a Linux
  client](docs/toolchains.md#remote-execution-is-driven-from-a-linux-client) and [Products
  on a native Windows host](docs/toolchains.md#products-on-a-native-windows-host).

## Usage

Run a MATLAB statement:

```starlark
load("@rules_matlab//matlab:defs.bzl", "matlab_run")

matlab_run(
    name = "hello",
    statement = "disp(version)",
)
```

```bash
bazel run //:hello
```

Generate code from a Simulink model and gate on Simulink Test and Model Advisor. What gets
generated is set in the model's Configuration Parameters, not in rule attributes:

```starlark
load(
    "@rules_matlab//matlab:defs.bzl",
    "simulink_codegen",
    "simulink_test",
    "simulink_modeladvisor_test",
)

simulink_codegen(
    name = "controller_code",
    model = "controller.slx",
)

simulink_test(
    name = "controller_behavior_test",
    test = "controller_tests.mldatx",
    data = ["controller.slx"],
)

simulink_modeladvisor_test(
    name = "controller_standards_test",
    test = "controller.slx",
    check_ids = ["mathworks.jmaab.jc_0011"],
)
```

```bash
bazel build //:controller_code
bazel test //:controller_behavior_test //:controller_standards_test
```

Compiling that output needs the generated file list at analysis time, so commit it once
and refresh it when the model changes:

```bash
bazel run //:controller_code.update_facts --run_validations=false
git diff controller_code_facts.bzl           # review, then commit
```

Once the `BUILD` file passes it back as `facts` (below), every build checks that file and
fails when the model has moved on. `--run_validations=false` is what lets the refresh itself
through.

<p align="center">
  <img src="docs/images/codegen-facts-workflow.svg" width="560"
       alt="One code generation run, the only step that needs MATLAB, produces the generated
            code and a facts file. update_facts copies the facts file into the source tree,
            where it is reviewed as a diff and committed. Every build re-checks it, and the
            C/C++ compile reads it without MATLAB.">
</p>

Load the file and pass the struct back to the target that produced it. The targets the
`cc_*` rules need are declared alongside it — `<name>.srcs`, `<name>.hdrs`, and, when the
closure has one, `<name>.main_srcs`:

```starlark
load("@rules_matlab//matlab:defs.bzl", "codegen_includes", "simulink_codegen")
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
    includes = codegen_includes(FACTS, codegen = "controller_code"),
)
```

These are ordinary labels: your own sources go in the same lists, and
`simulink_codegen_files` covers anything no helper projects.

A runnable consumer module lives in [`examples/`](examples/).

## Documentation

- [`docs/rules.md`](docs/rules.md) — rule and provider reference.
- [`docs/toolchains.md`](docs/toolchains.md) — toolchain resolution and how to provide
  MATLAB.
- [`docs/credentials.md`](docs/credentials.md) — the single reference for passing a token
  or license safely.
- [`docs/when-matlab-runs.md`](docs/when-matlab-runs.md) — which changes cause a licensed
  MATLAB launch, and how to bound that in a shared repository.
- [`docs/licensing.md`](docs/licensing.md) — where the MathWorks CI licensing guidance
  lives, and which products must be in the image.
- [`docs/comparison-with-cc.md`](docs/comparison-with-cc.md) — `rules_matlab` terms next
  to their `rules_cc` equivalents.
- [`examples/`](examples/) — a runnable consumer module.

## License

This project is licensed under the BSD 3-Clause License — see [`LICENSE.md`](LICENSE.md).
It does **not** include MATLAB; you must supply your own licensed installation.

MATLAB and Simulink are registered trademarks of The MathWorks, Inc. See
[mathworks.com/trademarks](https://www.mathworks.com/company/trademarks.html) for a list of
additional trademarks. Other product or brand names may be trademarks or registered
trademarks of their respective holders.

## Community Support

[MATLAB Central](https://www.mathworks.com/matlabcentral)

<!-- Copyright 2026 The MathWorks, Inc. -->
