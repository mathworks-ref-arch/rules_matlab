"""Files read by OuterLoop_Control_REQ_Based_Test at depth "static". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:OuterLoop_Control_test_deps

DEPTH REACHED: static. A depth names a ceiling, so every rung up to
it ran and their answers are unioned - a deeper depth can only ever
add files, never remove one.

A `data` FRAGMENT, NOT A `data`. It holds what the test cases point at by
PATH - their inputs, baselines and parameter sets - plus the requirement
links beside the test file. Everything the test file names WITHOUT a path
is absent: its model, its harnesses and its requirement sets are recorded
as names, and a name cannot become a label without the project open. The
run that wrote this printed each one it saw; declare those in `data`
yourself, or raise depth to "run" and let the run resolve them. Pointing a
second matlab_deps at the model covers the other half either way.

No build facts exist to check this against - no test rule writes any - so
this is the only mechanical account of these paths there is.
"""

OUTERLOOP_CONTROL_TEST_DEPS = [
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/HLR_6_Baseline_Data.xlsx",
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/HLR_6_Input_Data.xlsx",
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/HLR_7_Baseline_Data.xlsx",
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/HLR_7_Input_Data.xlsx",
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/HLR_8_Baseline_Data.xlsx",
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/HLR_8_Input_Data.xlsx",
    "//codegen/ProcessAdvisor:02_Models/OuterLoop_Control/test_cases/OuterLoop_Control_REQ_Based_Test.slmx",
]
