# `rules_matlab` next to `rules_cc`

`rules_matlab` uses Bazel&trade;'s standard toolchain machinery: a rule requests a **toolchain
type**, and platform resolution supplies a registered toolchain. If you know how
`cc_binary` finds a compiler, you know how `matlab_run` finds MATLAB&reg;.

## Term for term

| Concept | C++ (`rules_cc`) | MATLAB (`rules_matlab`) |
|---|---|---|
| Rules you write | `cc_binary`, `cc_library`, `cc_test` | `matlab_run`, `matlab_build`, `matlab_test`, `simulink_codegen`, `simulink_codegen_files`, `simulink_codegen_facts_update`, `matlab_deps`, `simulink_build`, `simulink_test`, `simulink_modeladvisor_test` |
| Where rules load from | `@rules_cc//cc:defs.bzl` | `@rules_matlab//matlab:defs.bzl` |
| Callable from a symbolic macro | yes | yes; `simulink_codegen` takes its `FACTS` there as JSON — see [rules.md](rules.md#calling-it-from-a-symbolic-macro) |
| Toolchain type requested | `@bazel_tools//tools/cpp:toolchain_type` | `@rules_matlab//matlab:toolchain_type` |
| What resolves the toolchain | Bazel platform/toolchain resolution | the same resolution |
| The tool itself | a C/C++ compiler | a MATLAB installation |
| Provider the toolchain exposes | `CcToolchainInfo` | `MatlabToolchainInfo` |
| Provider a rule can produce | `CcInfo` (`cc_library`) | `SimulinkCodegenInfo` (`simulink_codegen`), `SimulinkBuildInfo` (`simulink_build`) |
| Registered toolchain | auto-detected from the host (implicit) | `@matlab_toolchains//:all` (you register) |
| Execution platform | the default host platform (implicit) | a `matlab_exec_platform` you declare |
| Pinning the tool identity | pinned toolchain version (e.g. `toolchains_llvm`) | a container image digest (`…@sha256:…`), or the installed release on host execution |
| Multiple versions | `--extra_toolchains` / platform constraints | one `matlab.toolchain(release = …)` per release, selected by exec platform |

## Setup, side by side

C++:

```starlark
# MODULE.bazel — the dependency is only for the load below.
# There is no toolchain to register: Bazel auto-detects a host compiler.
bazel_dep(name = "rules_cc", version = "0.0.17")
```

```starlark
# BUILD.bazel
load("@rules_cc//cc:defs.bzl", "cc_binary")

cc_binary(
    name = "hello",
    srcs = ["hello.cc"],
)
```

```bash
bazel run //:hello
```

MATLAB — the toolchain and the exec platform are explicit, because MATLAB is licensed and
cannot be shipped or auto-detected:

```starlark
# MODULE.bazel
bazel_dep(name = "rules_matlab", version = "0.1.0")

matlab = use_extension("@rules_matlab//matlab:extensions.bzl", "matlab")
matlab.toolchain(release = "R2026a")
use_repo(matlab, "matlab_toolchains")
register_toolchains("@matlab_toolchains//:all")
```

```starlark
# BUILD.bazel
load("@rules_matlab//matlab:defs.bzl", "matlab_run")
load("@matlab_toolchains//:platforms.bzl", "matlab_exec_platform")

matlab_run(
    name = "hello",
    statement = "disp(version)",
)

matlab_exec_platform(
    name = "matlab_platform",
    release = "R2026a",
    image = "docker.io/mathworks/matlab@sha256:<digest>",
)
```

```bash
bazel run //:hello \
  --extra_execution_platforms=//:matlab_platform \
  --host_platform=//:matlab_platform
```

In a real repo the two platform flags live in a `.bazelrc`, so the command is just
`bazel run //:hello` — see
[`examples/user.example.bazelrc`](../examples/user.example.bazelrc).

The MATLAB toolchain is **version-gated**: it matches only an execution platform that declares
the release as a `matlab_version` constraint, and a constraint can come only from a platform's
`constraint_values`, never from `exec_properties`. Either flag above puts your platform among
Bazel's candidates on its own; pass neither and analysis fails with
`No matching toolchains found`.

On [remote execution](toolchains.md#remote-execution-needs-two-exec-platforms) the two are no
longer interchangeable: `--extra_execution_platforms` lists both platforms and its order decides
which gets the C/C++ actions, while `--host_platform` names the generic one.

C++ needs neither flag: its toolchain is auto-detected and ungated. See
[toolchains.md](toolchains.md#multiple-releases).

## `simulink_codegen` is closer to `proto_library` than to `cc_library`

It runs a tool and produces generated sources plus a description of them, leaving the compile
to a later rule. It does **not** produce
[`CcInfo`](https://bazel.build/rules/lib/providers/CcInfo) and compiles nothing, so the MATLAB
image needs no C toolchain for it and the C toolchain needs no MATLAB. `simulink_build` does
need a C compiler on the machine or image that runs its action, because it compiles and links a
MEX file — see [rules.md](rules.md#simulink_build).

| C++ | MATLAB |
|---|---|
| `proto_library` runs `protoc` | `simulink_codegen` runs code generation |
| It also emits a descriptor set describing the protos | It also emits `<name>_buildinfo.json` describing the build — defines, include directories, dependency closure |
| `cc_proto_library` makes the output linkable | `simulink_codegen_files` + a `cc_library` you write |
| The file list is derived at analysis time | The file list is **committed**, so Bazel can analyse your `cc_*` targets with no MATLAB present. Producing the sources still needs the codegen action, or a cache hit |
| — | `<name>.update_facts` refreshes the committed list; every build fails if it is stale |

See [rules.md](rules.md#simulink_codegen) for the full contract,
[rules.md](rules.md#simulink_codegen_files) for the extraction step, and
[rules.md](rules.md#generate-the-file-list-review-it-commit-it) for the refresh loop.

## Glossary

Terms this module adds, plus the two Bazel ones it leans on hardest. Everything else —
action, provider, tree artifact — means what it means in any Bazel repository.

| Term | What it means here |
|---|---|
| **first-class toolchain** | MATLAB is requested through a `toolchain_type` and supplied by platform resolution, rather than assumed to exist on whichever machine runs Bazel. |
| **version-gated toolchain** | A MATLAB toolchain matches only an exec platform that declares the release as a `matlab_version` constraint. |
| **exec platform** vs **target platform** | Where an action runs, versus what its output is for. Everything here keys off the exec platform: it picks the toolchain and the launcher. Cross-compiling changes only the target platform, and re-runs no MATLAB action. |
| **launcher** | The per-OS script the toolchain supplies (`matlab_launcher.sh` / `matlab_launcher.ps1`) that starts MATLAB for an action. It is an action *input*, so it is part of the action key. |
| **`matlab-batch`** | The MathWorks command that runs MATLAB non-interactively and applies a batch licensing token. It is the default launch command, found on the image's `PATH`; host execution overrides it with an absolute `matlab-batch.exe` or `matlab.exe`. |
| **hermetic action** | Declared inputs and outputs, and an explicitly built environment. `simulink_codegen`, `simulink_build` and `matlab_build` are hermetic in this sense: they do not read `--action_env`, so a token cannot leak through them. |
| **action key** | Bazel's hash over an action's inputs, command line, and environment. Same key, same cache entry — so MATLAB does not launch again. What moves it: [when-matlab-runs.md](when-matlab-runs.md). |
| **capture** | `simulink_codegen` declares the generated build folder as a single directory output, kept as Simulink&reg; produced it rather than as a curated file list. |
| **facts file** (`<name>_facts.bzl`) | The generated file list, committed to your source tree — because Bazel needs `srcs` at load time, before any action has run. `<name>.update_facts` refreshes it. Unrelated to the facts a Bazel module extension can record in `MODULE.bazel.lock`. |
| **deps file** (`<name>_deps.bzl`) | What `matlab_deps` writes. The facts file describes code generation's **output** and is checked on every build; this one is a draft of a target's **input** list, written once to get started and checked by nothing. |
| **staleness gate** | The check that fails the build when the committed facts file no longer matches what code generation produced. It compares files and starts no MATLAB. |
| **buildinfo** (`<name>_buildinfo.json`) | The build described as data — defines, include directories, dependency closure — so a `cc_*` rule can be configured from what Simulink actually did. |
| **Configuration Parameters** | The model's own settings, and the only place that decides *what* gets generated. No rule attribute sets target language, toolchain, or code style. |
| **host / local-docker / remote execution** | The three ways MATLAB is provided — installed natively; run via `docker run` from the host; or already in the worker's image on a remote executor. See [toolchains.md](toolchains.md#providing-matlab). |
| **batch licensing token** | A host-ID-independent credential, usable in containers and CI. What it is: [licensing.md](licensing.md). How to pass it without leaking it: [credentials.md](credentials.md). |

<!-- Copyright 2026 The MathWorks, Inc. -->
