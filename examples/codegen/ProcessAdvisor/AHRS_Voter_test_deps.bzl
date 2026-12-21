"""Files read by AHRS_Voter_REQ_Based_Test at depth "run". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:AHRS_Voter_test_deps

DEPTH REACHED: run. A depth names a ceiling, so every rung up to
it ran and their answers are unioned - a deeper depth can only ever
add files, never remove one.

The case data PLUS the model, the harnesses and the requirement sets the
cases name - which the static read could only report as NAMES - plus every
workspace `.m` and MEX file executing the cases loaded. That is the
difference the "run" rung buys, so this is a plausible whole `data` rather
than a fragment.

The names are RESOLVED, not watched. The Test Manager closes the models it
opens, so what the run contributes for those is the proof that every name
resolves and the path each one resolves to. A harness stored inside its
model resolves to nothing here, correctly: it has no file of its own to
declare.

It is still what THIS run reached. A case that is disabled, or one the run
skipped, contributes only what the static read found for it, and a file a
callback reaches through a name built at run time appears only if the run
took that branch.

No build facts exist to check this against - no test rule writes any - so
this is the only mechanical account of these paths there is.
"""

AHRS_VOTER_TEST_DEPS = [
    "//codegen/ProcessAdvisor:01_Requirements/HighLevelReqs.slreqx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_11.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_12.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_13.slx",
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/test_cases/AHRS_Voter_REQ_Based_Test.slmx",
]
