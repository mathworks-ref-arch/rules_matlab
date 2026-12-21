"""Files read by Model Advisor on AHRS_Voter at depth "run". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:AHRS_Voter_advisor_deps

DEPTH REACHED: run. A depth names a ceiling, so every rung up to
it ran and their answers are unioned - a deeper depth can only ever
add files, never remove one.

IT COVERS THE CHECKS THAT RAN, which here was the checks in sampleChecks.json
(selection: config). A check's callback loads when that check runs and
not otherwise, so this list is only a `data` for a simulink_modeladvisor_test that
runs THE SAME selection. Point both at the same `config`, or give both the
same `check_ids`.

This is a `data` list, and it is what only a RUN can produce: an
`sl_customization.m` and a custom check's callback are not reachable from
the model, so no static analysis of it would ever name them. On a model whose
checks are all built-in there is less here than that suggests - the built-in
callbacks live under matlabroot and have no labels - and the difference
appears the moment a check is custom.

Give the simulink_modeladvisor_test an `observed` attribute to keep this honest: that
report records the workspace files each run actually reads and compares them
every time, so an under-declared `data` stops being invisible.
"""

AHRS_VOTER_ADVISOR_DEPS = [
    "//codegen/ProcessAdvisor:02_Models/AHRS_Voter/specification/data/DD_AHRS_Voter.sldd",
    "//codegen/ProcessAdvisor:02_Models/common/specification/data/csSingleInstance.sldd",
]
