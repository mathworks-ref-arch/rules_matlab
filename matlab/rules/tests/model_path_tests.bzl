# Copyright 2026 The MathWorks, Inc.

"""Unit tests for the model folders a runner adds to the MATLAB path."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//matlab/rules/internal:model_path.bzl", "model_folders")

def _nothing_when_every_model_is_beside_the_own_one(ctx):
    env = unittest.begin(ctx)

    # The shipped layout. Empty means the runner gets no extra argument, so the action
    # key every existing target has stays where it is.
    asserts.equals(env, [], model_folders(
        "codegen/modelref/model_top.slx",
        [
            "codegen/modelref/model_top.slx",
            "codegen/modelref/model_a.slx",
            "codegen/modelref/shared_util.slx",
            "codegen/modelref/shared_util_data.mat",
        ],
    ))
    asserts.equals(env, [], model_folders("counter.slx", ["counter.slx", "lib.slx"]))
    return unittest.end(env)

nothing_when_every_model_is_beside_the_own_one_test = unittest.make(_nothing_when_every_model_is_beside_the_own_one)

def _model_files_elsewhere_sorted_and_distinct(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["libs/blocks", "models/a", "models/shared"],
        model_folders(
            "models/top/top.slx",
            [
                "models/top/top.slx",
                "models/shared/shared.slx",
                "models/a/a.slx",
                "models/shared/other.mdl",
                "libs/blocks/blocks.slx",
                "models/a/a_data.mat",
            ],
        ),
    )

    # A dictionary, a script, a MAT-file, a protected model and a MEX file are found by
    # name too; other files are not.
    asserts.equals(
        env,
        ["b", "c", "d", "e", "h", "i", "j", "k"],
        model_folders(
            "a/m.slx",
            [
                "a/m.slx",
                "b/cal.mat",
                "c/s.sldd",
                "d/params.m",
                "e/tool.p",
                "f/notes.txt",
                "g/lib.c",
                "h/live.mlx",
                "i/child.slxp",
                "j/sfun.mexw64",
                "j/sfun.mexa64",
                "k/sfun.mexmaca64",
                "l/sfun.c",
                "l/sfun.tlc",
            ],
        ),
    )
    return unittest.end(env)

model_files_elsewhere_sorted_and_distinct_test = unittest.make(_model_files_elsewhere_sorted_and_distinct)

def _root_package_is_dot(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, ["."], model_folders("sub/m.slx", ["sub/m.slx", "root.slx"]))
    asserts.equals(env, ["sub"], model_folders("root.slx", ["root.slx", "sub/m.slx"]))
    return unittest.end(env)

root_package_is_dot_test = unittest.make(_root_package_is_dot)

def _namespace_class_and_private_folders_step_up(ctx):
    env = unittest.begin(ctx)

    # MATLAB refuses these folders on the path and finds their files through the folder
    # above them.
    asserts.equals(
        env,
        ["libs", "tools"],
        model_folders(
            "models/top.slx",
            [
                "models/top.slx",
                "tools/+util/scale.m",
                "tools/+util/+sub/twice.m",
                "tools/@cls/cls.m",
                "tools/+util/@pc/pc.m",
                "tools/private/helper.p",
                "libs/+blocks/private/data.mat",
            ],
        ),
    )

    # Only trailing ones: a plain folder inside a namespace folder can go on the path.
    asserts.equals(env, ["t/+p/data"], model_folders("m.slx", ["m.slx", "t/+p/data/cal.mat"]))

    # Stepping up can reach the own folder, which the runner adds already, or the root.
    asserts.equals(env, [], model_folders("a/m.slx", ["a/m.slx", "a/+util/f.m"]))
    asserts.equals(env, ["."], model_folders("sub/m.slx", ["sub/m.slx", "+util/f.m"]))
    return unittest.end(env)

namespace_class_and_private_folders_step_up_test = unittest.make(_namespace_class_and_private_folders_step_up)

def _nothing_in_a_project(ctx):
    env = unittest.begin(ctx)

    # The project's own path decides where names resolve, as it does in the desktop.
    asserts.equals(env, [], model_folders(
        "02_Models/top/top.slx",
        ["02_Models/top/top.slx", "02_Models/child/child.slx"],
        "Project.prj",
    ))
    return unittest.end(env)

nothing_in_a_project_test = unittest.make(_nothing_in_a_project)

def _runfiles_paths(ctx):
    env = unittest.begin(ctx)

    # A test passes runfiles-relative paths, where a dependency repository's files sit
    # under their own repository name.
    asserts.equals(
        env,
        ["other_repo/models"],
        model_folders(
            "_main/test/counter_test.mldatx",
            [
                "_main/test/counter_test.mldatx",
                "_main/test/counter.slx",
                "other_repo/models/child.slx",
            ],
        ),
    )
    return unittest.end(env)

runfiles_paths_test = unittest.make(_runfiles_paths)

def model_path_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        nothing_when_every_model_is_beside_the_own_one_test,
        model_files_elsewhere_sorted_and_distinct_test,
        root_package_is_dot_test,
        namespace_class_and_private_folders_step_up_test,
        nothing_in_a_project_test,
        runfiles_paths_test,
    )
