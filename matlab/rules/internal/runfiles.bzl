# Copyright 2026 The MathWorks, Inc.

"""Runfiles path helper shared by the rules that emit `bazel run` wrappers.

Shared rather than copied: how a `File`'s `short_path` maps to the string `rlocation`
expects is easy to get wrong in a way that works when `rules_matlab` is the main repository
and breaks when it is consumed as a dependency — the only way a user uses it.
"""

def rlocation_path(ctx, file):
    """Runfiles-root-relative path for `rlocation` (repo-mapping aware).

    `short_path` is `pkg/file` for a same-repo File and `../repo/pkg/file` for a foreign
    one. `rlocation` wants `<apparent_repo>/<pkg>/<file>`, and the `_repo_mapping` file
    resolves the apparent repo. Hardcoding `_main/…` breaks when `rules_matlab` is consumed
    as a dependency.

    Args:
      ctx: the rule context, read for `workspace_name`.
      file: the `File` the emitted wrapper has to find at run time.

    Returns:
      The string to pass to `rlocation`.
    """
    if file.short_path.startswith("../"):
        return file.short_path[len("../"):]
    return ctx.workspace_name + "/" + file.short_path

def manifest_key(rlocation):
    """How the runfiles MANIFEST spells `rlocation` in its first column.

    A path holding a space, newline or backslash is escaped there (`\\s`, `\\n`, `\\b`)
    on a line that starts with a space. A `.cmd` that compares the raw path against the
    first column never matches it; `for /f` drops the leading space by itself.

    Args:
      rlocation: an `rlocation_path` result.

    Returns:
      The string the first column holds for it.
    """
    if " " not in rlocation and "\n" not in rlocation and "\\" not in rlocation:
        return rlocation
    return rlocation.replace("\\", "\\b").replace(" ", "\\s").replace("\n", "\\n")
