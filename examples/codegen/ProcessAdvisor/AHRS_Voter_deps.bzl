"""Dependencies of AHRS_Voter at depth "compile". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:AHRS_Voter_deps

DEPTH REACHED: compile. A depth names a ceiling, so every rung up to
it ran and their answers are unioned - a deeper depth can only ever
add files, never remove one.

The static closure PLUS every workspace file an update-diagram compile
opened, so a dependency reached through a name built at run time is
here if the compile reached it. What is still missing is the
code-generation side's own MATLAB code: an S-function's
`rtwmakecfg.m` and a target's build hooks are loaded by `slbuild` and
by nothing before it. Raise depth to "codegen" for those, or check this
against the `inputs` list in the model's build facts.

This is a `srcs` list. It records what the MODEL depends on, which is not
the same as everything the target must declare: a referenced model and its
data arrive through a `deps` edge, and belong to the target that generates
them.
"""

AHRS_VOTER_DEPS = [
    "//codegen/ProcessAdvisor:01_Requirements/HighLevelReqs.slmx",
    "//codegen/ProcessAdvisor:01_Requirements/HighLevelReqs.slreqx",
    "//codegen/ProcessAdvisor:01_Requirements/SystemReqs.slreqx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_11.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_12.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_13.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_harnessInfo.xml",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter~mdl.slmx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/data/DD_AHRS_Voter.sldd",
    "//codegen/ProcessAdvisor:02_Models/common/specification/data/csSingleInstance.sldd",
    "//codegen/ProcessAdvisor:02_Models/common/specification/data_types/bus_types.sldd",
]
