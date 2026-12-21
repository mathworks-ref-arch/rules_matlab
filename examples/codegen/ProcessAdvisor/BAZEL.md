# Writing the `BUILD.bazel` for this project

Five models in a MATLAB&reg; project, one top model over four referenced models:

```
Flight_Control
  +-- AHRS_Voter
  +-- Actuator_Control
  +-- InnerLoop_Control
  +-- OuterLoop_Control
```

Generate all five, compile and link them, and run the project's own tests:

```bash
bazel build //codegen/ProcessAdvisor:all                  # code generation
bazel build //codegen/ProcessAdvisor:Flight_Control_app    # compile and link
bazel test //codegen/ProcessAdvisor:all                    # Test Manager + Model Advisor
```

Run every command below from the workspace root that contains `codegen/`.

Do the four steps in order — each needs the output of the one before. The test targets in
[Testing the models](#testing-the-models) are independent of all four.

## 1. Declare the project and one target per model

```starlark
filegroup(
    name = "padvProject",
    srcs = [
        "ProcessAdvisorExample.prj",
        "tools/prjCleanup.m",
    ] + glob(["resources/**"]),
)
```

`:padvProject` is the project **definition** — the `.prj` and the `resources/` tree that holds
the folder list and the startup and shutdown scripts. Every target below names it; the runner
opens the project before loading a model, so the models resolve their dictionaries,
configuration sets and libraries as they do in the desktop, from the folders the project
defines.

Then one `simulink_codegen` per model. The four referenced models take
`code_target = "model_reference"`; the top model keeps the default. `deps` mirrors the
hierarchy, and each target declares only the files **its own** model reads:

```starlark
simulink_codegen(
    name = "AHRS_Voter_code",
    srcs = [
        "02_Models/AHRS_Voter/specification/data/DD_AHRS_Voter.sldd",
        "02_Models/common/specification/data/csSingleInstance.sldd",
    ],
    code_target = "model_reference",
    model = "02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
    project = ":padvProject",
)

simulink_codegen(
    name = "Flight_Control_code",
    srcs = ["02_Models/Flight_Control/specification/data/DD_Flight_Control.sldd"],
    model = "02_Models/Flight_Control/specification/Flight_Control.slx",
    project = ":padvProject",
    deps = [
        ":AHRS_Voter_code",
        ":Actuator_Control_code",
        ":InnerLoop_Control_code",
        ":OuterLoop_Control_code",
    ],
)
```

To avoid starting from a blank list,
[`matlab_deps`](../../../docs/rules.md#matlab_deps) derives a first draft. Give it the **same**
`project` label, or it sees only the files sitting beside the model:

```bash
bazel run //codegen/ProcessAdvisor:AHRS_Voter_deps
```

It is a draft; [step 3](#3-correct-srcs-against-what-the-build-read) makes the list right.

No `facts` yet — there is nothing to load. Verify the targets analyze, then generate:

```bash
bazel build --nobuild //codegen/ProcessAdvisor:all
bazel build //codegen/ProcessAdvisor:all
```

The four referenced models generate in parallel; the top model's action stages their trees in
and reports them as up to date:

```
### Model reference code generation target for AHRS_Voter is up to date.
1 of 5 models built (4 models already up to date)
```

## 2. Generate the file lists

Starlark cannot read a file while Bazel&trade; loads a `BUILD` file, so the list of generated
files is committed beside it. One command per model:

```bash
bazel run //codegen/ProcessAdvisor:AHRS_Voter_code.update_facts --run_validations=false
bazel run //codegen/ProcessAdvisor:Actuator_Control_code.update_facts --run_validations=false
bazel run //codegen/ProcessAdvisor:InnerLoop_Control_code.update_facts --run_validations=false
bazel run //codegen/ProcessAdvisor:OuterLoop_Control_code.update_facts --run_validations=false
bazel run //codegen/ProcessAdvisor:Flight_Control_code.update_facts --run_validations=false
```

`--run_validations=false` is part of the command: once a facts file is passed as `facts`,
every build checks it, including this refresh.

Load each one and pass it to its target:

```starlark
load(":AHRS_Voter_code_facts.bzl", AHRS_FACTS = "FACTS")

simulink_codegen(
    name = "AHRS_Voter_code",
    facts = AHRS_FACTS,
    ...
)
```

## 3. Correct `srcs` against what the build read

`project` says where MATLAB looks; `srcs` is what exists in the sandbox. The facts record what
code generation actually read, under `inputs[]` in `<name>_buildinfo.json`, and
`model_inputs(FACTS)` prints the same list at load time. It adds the files the model diagram
does not show — traceability data, the requirement sets the models are linked to, and
externally-saved test harnesses:

```starlark
"01_Requirements/HighLevelReqs.slmx",
"01_Requirements/HighLevelReqs.slreqx",
"01_Requirements/SystemReqs.slreqx",
"02_Models/AHRS_Voter/specification/AHRS_Voter~mdl.slmx",
"02_Models/AHRS_Voter/specification/AHRS_Voter_harnessInfo.xml",
"02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_11.slx",
```

Each model's list is a named constant (`AHRS_FILES`, `OUTER_FILES`, …) because the test
targets below stage the same files.

Every path in `inputs[]` must be reachable from that target's `srcs` or from a `deps` edge
— a `deps` edge carries the dependency's `model` and `srcs` upwards, which is why
`Flight_Control_code` names only its own dictionary.

Rebuild with the check active — no flag this time:

```bash
bazel build //codegen/ProcessAdvisor:all
```

An under-declared `srcs` only fails where there is a sandbox. Confirm the declaration on a
lane that has one:

```bash
bazel build --spawn_strategy=sandboxed //codegen/ProcessAdvisor:all
```

## 4. Compile and link

The `#include` graph in the generated code copies the model reference graph, so the C
targets copy `deps` again. One `cc_library` per model:

```starlark
cc_library(
    name = "AHRS_Voter",
    srcs = [":AHRS_Voter_code.srcs"],
    hdrs = [":AHRS_Voter_code.hdrs"],
    includes = codegen_includes(AHRS_FACTS, codegen = "AHRS_Voter_code"),
    local_defines = codegen_defines(AHRS_FACTS),
)

cc_library(
    name = "Flight_Control",
    srcs = [":Flight_Control_code.srcs"],
    hdrs = [":Flight_Control_code.hdrs"],
    defines = codegen_defines(FLIGHT_FACTS),
    includes = codegen_includes(FLIGHT_FACTS, codegen = "Flight_Control_code"),
    deps = [
        ":AHRS_Voter",
        ":Actuator_Control",
        ":InnerLoop_Control",
        ":OuterLoop_Control",
    ],
)

cc_binary(
    name = "Flight_Control_app",
    srcs = [":Flight_Control_code.main_srcs"],
    deps = [":Flight_Control"],
)
```

`local_defines` on the four referenced models, not `defines`: each model's facts carry
their own `-DMODEL=<name>`, and `defines` propagate to every dependent's compile, so five
of them would reach the same file at once. `Flight_Control` uses `defines` because
`ert_main.c` is compiled outside that library, in the binary.

`.srcs`, `.hdrs` and `.main_srcs` are declared by `simulink_codegen(facts = ...)`; nothing
extracts files by hand. `.main_srcs` exists only on `Flight_Control_code`, the one model
configured to generate an example main.

```bash
bazel build //codegen/ProcessAdvisor:Flight_Control_app
```

The models here generate standard C types, so there is no `rtwtypes.h` and nothing under
`slprj/ert/_sharedutils/` to compile — each library holds only its own model's files. A project
whose models share generated utilities puts them in the first target of the `deps` chain that
generates them.

## Testing the models

The project already carries its gates: Test Manager files under each model's `test_cases/`
folder, and a Model Advisor configuration in `tools/sampleChecks.json`. Both become test
targets, and both take the same `project` label as the code generation targets.

```starlark
simulink_test(
    name = "AHRS_Voter_test",
    test = "02_Models/AHRS_Voter/test_cases/AHRS_Voter_REQ_Based_Test.mldatx",
    data = [AHRS_MODEL] + AHRS_FILES + SHARED_DATA,
    project = ":padvProject",
)

simulink_modeladvisor_test(
    name = "AHRS_Voter_advisor",
    test = AHRS_MODEL,
    config = "tools/sampleChecks.json",
    data = AHRS_FILES + SHARED_DATA,
    project = ":padvProject",
)
```

```bash
bazel test //codegen/ProcessAdvisor:all
```

**`project` is what makes a `.mldatx` work here.** It names its model and its harnesses by
**name**, and it sits two folders from the model; with the project open those names resolve. Its
input and baseline spreadsheets are recorded as **paths**, resolved from the `test_cases/` folder
they sit in, so those resolve either way.

`data` is to a test what `srcs` is to code generation — the project says where MATLAB looks,
`data` is what Bazel stages. No test rule writes a file list to compare against, so the shared
dictionaries and requirement sets are declared for every test at once (`SHARED_DATA`);
over-declaring costs a staged file, under-declaring costs a failure.

`matlab_deps` reads the spreadsheets out of the test file, no `project` required:

```bash
bazel run //codegen/ProcessAdvisor:OuterLoop_Control_test_deps
```

It writes the input, baseline and parameter-set files its cases point at, plus the `.slmx`
requirement links beside the test file, and prints the model, harnesses and requirement sets —
recorded as names, so they stay hand-declared. Details in
[`matlab_deps`](../../../docs/rules.md#a-mldatx-yields-part-of-a-data).

`config` rather than `check_ids` keeps the check selection in the file the Model Advisor
Configuration Editor writes, and keeps install-specific check IDs out of `BUILD.bazel`.

A test rule has no `deps`, so `Flight_Control_advisor` stages the whole hierarchy — the four
referenced models and everything they read — because loading the top model loads its children.

## Troubleshooting

**Warnings about a missing dictionary, configuration set or function.** The `project`
attribute is missing or names the wrong filegroup. The build succeeds against defaults:

```
Warning: Model 'AHRS_Voter' unable to find data dictionary 'DD_AHRS_Voter.sldd'.
Warning: Unable to find configuration set 'csSingleInstance' for the active
         configuration reference 'Reference'
Warning: Unrecognized function or variable 'localDD_Actuator_Control'.
```

**`Problem encountered closing project`** as MATLAB exits. A script the project runs is
not declared; add it to the `padvProject` filegroup. The action has already succeeded.

**A model saved in a newer release than the toolchain** does not load. Export it to the
toolchain's release with `Simulink.exportToVersion`, or point the toolchain at the release
the models were saved in.

**`is out of date`** from a build. Code generation now reports a different file list than
the committed one. Refresh that model's facts as in step 2, review the diff, commit it.

<!-- Copyright 2026 The MathWorks, Inc. -->
