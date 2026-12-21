# Copyright 2026 The MathWorks, Inc.

"""The `project` attribute: staging a MATLAB project's definition into an action.

Shared by `simulink_codegen`, `simulink_build`, `simulink_test`, `simulink_modeladvisor_test`
and `matlab_deps`.
Each of them takes one label covering a project DEFINITION — the `.prj` plus the
`resources/` tree, or a `matlab.toml` alone — and passes the `.prj` or `matlab.toml` on
to its runner, which opens the project before it loads a model.

`matlab_deps` IS THE ODD ONE, worth knowing before changing anything here: it is a
`bazel run` helper, so its runner opens the project in the user's source tree rather than
in a sandbox, and the path it passes is relative to that tree, not an action path.
"""

PROJECT_HELPER_ATTR = {
    "_project_helper": attr.label(
        allow_single_file = True,
        default = "//matlab/private/matlab_runner:openMatlabProject.m",
        doc = "Helper that opens the MATLAB project named by `project`; staged " +
              "where the runner's own `addpath` already reaches it — beside the " +
              "runner for the three build rules, and inside the temporary folder " +
              "`matlab_deps` copies its runner into.",
    ),
}

def project_definition(ctx):
    """The definition file of the target's MATLAB project and every file defining it.

    The definition is picked out of the attribute's files rather than taken from a
    separate attribute, so a consumer names ONE `filegroup` covering it — the `.prj` and
    the `resources/` tree, which are useless apart. A project defined by a `matlab.toml`
    (R2026b and newer) needs that one file. The runner opens the folder containing the
    definition, so there must be one: exactly one `.prj`, or else exactly one
    `matlab.toml`. A `matlab.toml` beside a `.prj` rides along as a file.

    Args:
      ctx: the rule context. The rule must carry a `project` label attribute.

    Returns:
      `(definition, files)` — the `.prj` or `matlab.toml` File and every file the
      attribute supplies, to be staged together. `(None, [])` when the target names no
      project.
    """
    files = ctx.files.project
    if not files:
        return None, []

    prjs = [f for f in files if f.extension == "prj"]
    tomls = [f for f in files if f.basename == "matlab.toml"]
    if len(prjs) == 1:
        return prjs[0], files
    if not prjs and len(tomls) == 1:
        return tomls[0], files
    fail(("%s: `project` must supply the project's definition: exactly one .prj file " +
          "with its `resources/` tree, or one matlab.toml. Found %d .prj and %d " +
          "matlab.toml. Usually one filegroup:\n\n" +
          "    filegroup(name = \"project\", srcs = [\"MyProject.prj\"] + " +
          "glob([\"resources/**\"]))\n\n" +
          "or, for a matlab.toml project, `project = \"matlab.toml\"`.") %
         (str(ctx.label), len(prjs), len(tomls)))
