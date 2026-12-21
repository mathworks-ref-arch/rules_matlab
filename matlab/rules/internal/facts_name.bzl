# Copyright 2026 The MathWorks, Inc.

"""The `facts_name` attribute: what to call the committed facts file.

Read by `simulink_codegen`'s rule, which declares the generated file under this name, and
by its macro, which names the committed copy for the drift gate and points
`.update_facts` at it. Both must use one value, so the default lives here rather than in
either of them.

The name is interpolated into the drift gate's `sh` and `.cmd` comparison scripts and into
the update target's copy scripts, so it is screened to a plain relative path — a whitelist
rather than a blocklist, which covers shell metacharacters, glob metacharacters,
backslashes and non-ASCII in one rule.

`fail()` stays in the caller; this returns the reason instead, so it can be unit tested.
"""

DEFAULT_FACTS_SUFFIX = "_facts.bzl"

# Letters, digits, underscore, hyphen, dot, and `/` between folders. Spelled out rather
# than tested with `isalnum()`, so the ASCII-only guarantee the generated scripts need is
# explicit.
_ALLOWED = ("abcdefghijklmnopqrstuvwxyz" +
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ" +
            "0123456789_-./")

FACTS_NAME_ATTR = {
    "facts_name": attr.string(
        doc = "What to call the facts file, instead of `<name>_facts.bzl`. The same " +
              "name is used for the generated file, for the committed copy " +
              "`<name>.update_facts` writes, and for the drift gate that compares " +
              "them.\n\n" +
              "    facts_name = \"controller_mode1.bzl\"\n" +
              "    facts_name = \"models/controller/controller_facts.bzl\"\n\n" +
              "A path relative to the `BUILD` file — letters, digits, underscore, " +
              "hyphen, dot and `/` — ending in `.bzl`, because a `BUILD` file has to " +
              "be able to `load()` it. A folder in it must not have a `BUILD` file of " +
              "its own, and must not be `<name>/`, where the generated code goes.\n\n" +
              "Setting or changing it on a target that passes `facts` fails the build " +
              "with `missing input file` until `<name>.update_facts` (with " +
              "`--run_validations=false`) has written the new file. Load that one, " +
              "then delete the old.\n\n" +
              "Two targets in one package must not share one; the committed file " +
              "belongs to exactly one target. `<name>_buildinfo.json` is unaffected.",
    ),
}

def facts_file_name(facts_name, target_name):
    """The facts file's name for a target: the attribute, or the default.

    Args:
      facts_name: the attribute's value, possibly empty.
      target_name: the `simulink_codegen` target's name.

    Returns:
      The file name.
    """
    return facts_name if facts_name else target_name + DEFAULT_FACTS_SUFFIX

def facts_name_problem(facts_name, target_name):
    """Why `facts_name` is unusable, or `None` if it is fine.

    Args:
      facts_name: the attribute's value. Only called when it is set.
      target_name: the `simulink_codegen` target's name.

    Returns:
      A phrase completing "`facts_name` ...", or `None`.
    """
    if not facts_name:
        return "is empty"
    for c in facts_name.elems():
        if c not in _ALLOWED:
            return ("contains %r — a facts file name may use letters, digits, " +
                    "underscore, hyphen, dot and `/`") % c
    folders = facts_name.split("/")
    file = folders.pop()
    for folder in folders:
        if not folder:
            return "has an empty folder name, or starts with `/`"
        if folder.startswith("."):
            return "has a folder starting with a dot, such as `..`"
    if file.startswith("."):
        return "starts with a dot, so it has no name before its extension"
    if not file.endswith(".bzl"):
        return "does not end in .bzl, so a BUILD file could not `load()` it"
    if facts_name.startswith(target_name + "/"):
        return "is inside `%s/`, the folder this target's generated code goes in" % target_name
    return None
