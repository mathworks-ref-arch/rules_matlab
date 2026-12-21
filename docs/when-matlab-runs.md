# When MATLAB runs

A MATLAB&reg; launch takes minutes and consumes a licence; everything around it takes seconds. Which
changes cause one is a build-graph question with an exact answer for your repository. For how a
credential reaches MATLAB safely see [credentials.md](credentials.md); for entitlement questions
see [licensing.md](licensing.md).

## Only a change that reaches a MATLAB target can launch MATLAB

Ask Bazel&trade;:

```bash
# Which MATLAB-launching targets does this file reach?
bazel query 'kind("^(simulink_codegen|matlab_build|simulink_build|matlab_test|simulink_test|simulink_modeladvisor_test) rule$",
                  rdeps(//..., //path/to:changed_file))'
```

An empty result means no MATLAB action can be invalidated by that file. A non-empty result is
the exact list, one launch each. The query is analysis-only and starts no MATLAB.

**Anchor the rule kinds with `^…$`.** A bare `simulink_codegen` also matches
`simulink_codegen_files` and `simulink_codegen_facts_update`, neither of which launches MATLAB.

[`matlab_run`](rules.md#matlab_run) and [`matlab_deps`](rules.md#matlab_deps) are left out
deliberately: both launch only when you `bazel run` them, so no build or test invokes either.

A `simulink_codegen` action's inputs are the model, the files you declared in its `srcs`, and
the launcher and helper scripts this module ships — nothing else in your repository.

A [`simulink_build`](rules.md#simulink_build) action's inputs are the model, the files you
declared in its `srcs`, the `.slxc`, model and `srcs` of every target its `deps` reach, the
files you declared in `project`, and the launcher and helper scripts this module ships —
nothing else in your repository.

## What re-runs a MATLAB action, and what does not

| Does **not** re-run a MATLAB action | Why |
|---|---|
| `-c opt`, `-c dbg` | The compilation mode is pinned for MATLAB actions. Your `cc_*` targets keep honouring `-c` normally. |
| `--copt` and other C/C++ compiler flags | They never reach a MATLAB action. |
| A different C compiler behind a `simulink_build` | The compiler is not in the action key, so the target is a cache hit. Its `.slxc` is specific to the compiler that produced it, and a consumer whose compiler differs ignores it and builds the simulation target itself. |
| Retargeting with `--platforms` | The action's command line does not move with the target platform, and the MATLAB toolchain is gated on the *exec* platform alone. |
| Compiling and linking the generated code | Extracting files from the captured output and building them are ordinary actions with no MATLAB in them. |
| Editing a committed `*_facts.bzl` | Re-runs the staleness check, which compares two files and needs no MATLAB. |

| **Does** re-run it | Scope |
|---|---|
| The model, or anything in its `srcs` — referenced models, data dictionaries, `.m` parameter files, code templates | Every `simulink_codegen` target whose closure contains it |
| The model, anything in its `srcs` or `project`, or anything a `deps` target carries | Every `simulink_build` target whose closure contains it, and every `simulink_test` whose `deps` reach it |
| A different MATLAB release — the one **declared** in `matlab.toolchain(release = …)` | Every MATLAB action. A shared cache keeps a separate entry per release. See [Declared, not installed](#declared-not-installed) |
| Running the action on a different OS | Every MATLAB action. The launcher is an action input and differs per OS, so a mixed-OS team does not share cache entries for MATLAB actions. |

### Declared, not installed

Bazel keys on what you **declare** — the release in `matlab.toolchain(release = …)` and the
launch command — not on what is installed. Update a MATLAB installation in place, to a release
you did not declare or to a later update of the declared one, and nothing in the action moves,
so a cache can still serve the code the older installation generated.

To make an update move the key, set a **build id** and change it with the installation:

```starlark
matlab.toolchain(
    release = "R2026a",
    build_id = "R2026a_u2",  # R2026a_u3 after the next update
)
```

Or per machine, in a gitignored `user.bazelrc`: `common --repo_env=MATLAB_BUILD_ID=R2026a_u2`,
which wins over the committed value. Nothing reads the id. It is added to the environment of
every MATLAB build action and written into each test wrapper, so a new value re-runs
them, and it adds nothing when empty, which is the default. It takes letters, digits and
`. _ + -`. Changing it is still a manual step: Bazel does not look at the installation.

A launch command that names an absolute path with a stamp in a directory, such as
`/opt/matlab/R2026a_u5/bin/matlab`, moves the key too (see [The launch
command](toolchains.md#the-launch-command)). A path that stays put through the update, or a
bare `matlab-batch` or `matlab`, leaves it where it was.

A `simulink_codegen` target's `<name>_buildinfo.json` checks the declaration — its `release`
comes from the MATLAB that actually ran:

```bash
bazel build //path/to:model_code
python -c "import json;print(json.load(open('bazel-bin/path/to/model_code_buildinfo.json'))['release'])"
```

If that disagrees with `MODULE.bazel`, fix the declaration. The value is the release label,
such as `R2026a`, so it cannot tell two updates of one release apart (the build id is not
recorded), and after a cache hit it reports the run that filled the cache.

### Re-running code generation does not recompile the C

The captured folder is not byte-reproducible — Simulink&reg;'s own bookkeeping (the `.mat` files, the
generated makefile, `codedescriptor.dmr`) differs on every run — but the sources and headers your
facts file names come out identical, so the `cc_library` compiles behind them stay cached. When
the generated code does change, only the translation units whose bytes moved are recompiled.

**One model setting forfeits this.** The shipped `ert_code_template.cgt` puts
`%<SourceGeneratedOn>` — the date and time of the run — in every file's banner, so a model
pointing at it rewrites every `.c` and `.h` on each run and every compile behind them re-runs.
In a custom banner template (`ERTHdrFileBannerTemplate` / `ERTSrcFileBannerTemplate`), leave
that token out, and `%<ModelVersion>`, which changes whenever the model is saved after an
edit. `examples/codegen/modelref/mdlref_banner.cgt` is the shipped template with both
removed. One file ignores the template: `slprj/<target>/_sharedutils/const_params.c`,
written when a model reference build has constant data such as a lookup table's. Simulink
writes its banner itself, so that file changes on every run and its compile re-runs.

## Two levers bound the traffic

1. **Keep `srcs` tight, and keep one model per `simulink_codegen` target.** The closure is the
   blast radius: a shared model that three others reference costs four launches when it changes,
   and a wide `glob` enlarges that invisibly. `matlab_deps` gives you a precise closure to start
   from.
2. **Share a cache.** Graph reach tells you only whether the *action changed* — an unchanged
   action still runs on any machine that has never run it. A populated `--remote_cache` is what
   keeps MATLAB off a non-MATLAB committer's path. Every config can use one; on a local-docker
   lane the machines must also agree on the absolute paths in the action key — see [A shared
   remote cache needs agreeing paths](toolchains.md#a-shared-remote-cache-needs-agreeing-paths).
   Populate it from a lane that enforces declared inputs — [Sharing a cache from a lane that does
   not enforce](toolchains.md#sharing-a-cache-from-a-lane-that-does-not-enforce).

How many licences the remaining traffic needs, and whether your entitlement covers running it on
automation servers, is an entitlement question — see [licensing.md](licensing.md).

<!-- Copyright 2026 The MathWorks, Inc. -->
