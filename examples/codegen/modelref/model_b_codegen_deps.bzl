"""Dependencies of model_b at depth "codegen". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/modelref:model_b_codegen_deps

DEPTH REACHED: codegen. A depth names a ceiling, so every rung up to
it ran and their answers are unioned - a deeper depth can only ever
add files, never remove one.

The static closure PLUS everything a compile and a full `slbuild`
opened, which is the most this rule can observe. Observed means LOADED,
so a file the code generator only READS is here only if the static
closure named it: a `.tlc` is interpreted by TLC and never loaded by
MATLAB. Nor is this a guarantee - a run records the files THIS
configuration reached, so another target, another active variant or
another set of parameters can read a file that is not here. The
`inputs` list in the model's build facts remains the authority - check
this against that.

This is a `srcs` list. It records what the MODEL depends on, which is not
the same as everything the target must declare: a referenced model and its
data arrive through a `deps` edge, and belong to the target that generates
them.

The codegen rung built the model as a referenced model
(`code_target = "model_reference"`), the way its `simulink_codegen` does.
"""

MODEL_B_CODEGEN_DEPS = [
    "//codegen/modelref:mdlref_banner.cgt",
    "//codegen/modelref:model_b_extra.m",
    "//codegen/modelref:model_b_params.m",
    "//codegen/modelref:shared_util.slx",
    "//codegen/modelref:shared_util_data.mat",
]
