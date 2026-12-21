# Copyright 2026 The MathWorks, Inc.

"""The folders a runner adds to the MATLAB path besides its own model's.

Simulink finds a referenced or protected model, a block library, a data dictionary and an
S-function by name on the MATLAB path, and a callback finds a script, a function or a
MAT-file the same way. A runner adds only the folder of the model or test file it was
given, so such a file in another package reaches the action but is not found without its
own folder on the path. A project sets the path itself, so a target that names one gets
nothing added.
"""

# The files found by name on the path: models, protected models and libraries, data
# dictionaries, S-function and other MEX files, and what a callback calls or loads by
# name.
_BY_NAME = (
    ".slx",
    ".mdl",
    ".slxp",
    ".sldd",
    ".m",
    ".mlx",
    ".p",
    ".mat",
    ".mexw64",
    ".mexa64",
    ".mexmaca64",
    ".mexmaci64",
)

def _folder(path):
    """The folder of a `/`-separated path, `.` for one with none."""
    if "/" in path:
        return path.rsplit("/", 1)[0]
    return "."

def _path_folder(path):
    """The folder that puts the file at `path` on the MATLAB path.

    MATLAB refuses a namespace (`+name`), class (`@name`) or `private` folder on the path
    and reaches their files through the folder above them, so trailing ones are dropped:
    `tools/+util/+sub/f.m` and `tools/@cls/cls.m` both give `tools`.
    """
    parts = path.split("/")[:-1]
    keep = len(parts)
    for part in reversed(parts):
        if not (part.startswith(("+", "@")) or part == "private"):
            break
        keep -= 1
    return "/".join(parts[:keep]) or "."

def model_folders(own_path, paths, project = None):
    """The folders to add for the files in `paths` found by name, other than `own_path`'s.

    Args:
      own_path: the model or test file the runner already adds the folder of.
      paths: every input path, in the same form as `own_path` — execroot-relative for
        an action, runfiles-relative for a test.
      project: the target's project definition file, if it names one.

    Returns:
      The folders, sorted and distinct. Empty when every such file is reached through
      `own_path`'s folder, beside it or in a namespace, class or `private` folder under
      it, or when `project` is set, so a caller can leave the argument out and keep its
      action key.
    """
    if project:
        return []
    own = _folder(own_path)
    folders = {}
    for path in paths:
        if path.endswith(_BY_NAME):
            folder = _path_folder(path)
            if folder != own:
                folders[folder] = True
    return sorted(folders.keys())
