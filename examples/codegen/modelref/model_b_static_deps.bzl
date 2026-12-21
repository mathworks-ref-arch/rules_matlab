"""Dependencies of model_b at depth "static". GENERATED FILE - review, then commit.

Regenerate with:
    bazel run //codegen/modelref:model_b_static_deps

DEPTH REACHED: static. A depth names a ceiling, so every rung up to
it ran and their answers are unioned - a deeper depth can only ever
add files, never remove one.

STATIC ANALYSIS ONLY, so this is a starting point and not a complete
list: a file reached through a name built at run time cannot appear
here. Raise depth to "compile" to add what the model actually binds,
or once the model builds, the `inputs` list in its build facts reports
what code generation read, indirection included - check this against
that.

This is a `srcs` list. It records what the MODEL depends on, which is not
the same as everything the target must declare: a referenced model and its
data arrive through a `deps` edge, and belong to the target that generates
them.
"""

MODEL_B_STATIC_DEPS = [
    "//codegen/modelref:mdlref_banner.cgt",
    "//codegen/modelref:model_b_params.m",
    "//codegen/modelref:shared_util.slx",
    "//codegen/modelref:shared_util_data.mat",
]
