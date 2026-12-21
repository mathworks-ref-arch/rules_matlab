"""Dependencies of model_b at depth "compile". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/modelref:model_b_deps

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

MODEL_B_DEPS = [
    "//codegen/modelref:mdlref_banner.cgt",
    "//codegen/modelref:model_b_extra.m",
    "//codegen/modelref:model_b_params.m",
    "//codegen/modelref:shared_util.slx",
    "//codegen/modelref:shared_util_data.mat",
]
