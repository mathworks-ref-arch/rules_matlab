# Copyright 2026 The MathWorks, Inc.

"""Read a committed `<name>_facts.bzl` and project it into `cc_*` attributes.

`simulink_codegen` writes `<name>_facts.bzl` beside its tree artifact. Copy that file
into your source tree (see `simulink_codegen_facts_update`), commit it, and load it:

```starlark
load("@rules_matlab//matlab:defs.bzl",
     "simulink_codegen", "codegen_includes", "codegen_defines")
load(":counter_code_facts.bzl", "FACTS")

# `facts` is what makes this target declare :counter_code.srcs, .hdrs and
# .main_srcs alongside itself, each holding the files its role projects.
simulink_codegen(name = "counter_code", model = "counter.slx", facts = FACTS)

cc_library(
    name = "counter",
    srcs = [":counter_code.srcs"],
    hdrs = [":counter_code.hdrs"],
    includes = codegen_includes(FACTS, codegen = "counter_code"),
    defines = codegen_defines(FACTS),
)
```

`includes` and `defines` stay in your hands because they are `cc_library` attributes;
this ruleset writes no `cc_*` target and produces no `CcInfo`. `srcs`/`hdrs` are
`simulink_codegen_files` targets, which is why those *can* be declared for you.

The `BUILD` file above does not change as a model grows: adding a subsystem changes the
contents of `counter_code_facts.bzl`, not the targets that read it.

**What is not projected.** Files whose role is neither `source` nor `include` — `.arxml`,
`.a2l`, an HTML report — are deliverables rather than translation units, and no function
here returns them. Take those from the tree artifact directly.

**Custom code is not projected either.** Sources and headers the model's configuration
brings in (`CustomSource`, `CustomInclude`, headers that `CustomHeaderCode` includes) are
recorded with `anchor: "workspace"`: they are your files, not part of the tree. Compile
them in your own `cc_library`, with their directory in its `includes`.

`FACTS`'s field names (`includeDirs`, `modelRefs`) are those of the JSON document the same
action writes.

**`outputs` and `inputs`.** `FACTS.outputs` is what code generation wrote, and every
function here projects from it. `FACTS.inputs` is the other direction — the files the
build read — which `model_inputs` returns as workspace-relative paths for comparison
against the `srcs` you declared.
"""

load("//matlab/rules:codegen_files.bzl", "CODEGEN_HDRS_SUFFIX")
load("//matlab/rules/internal:stale_facts.bzl", "stale_facts_paths")

# The schema `FACTS` is known to have. A file written by an older `rules_matlab` is
# reported rather than silently misread.
_SCHEMA = 5

def _check(facts):
    """Reject a value that is not a facts struct; report one of the wrong schema.

    Args:
      facts: the value the caller passed as `FACTS`.

    Returns:
      A diagnostic when `facts` is a facts struct of a schema these helpers do not
      read, or None when it is one they do.

    A wrong *schema* is returned, not raised: the fix is the `.update_facts` target next
    door, and a `fail()` during loading would take that target down too (see
    internal/stale_facts.bzl). A value that is not a facts struct at all is a `BUILD`
    file mistake, so that one is raised.
    """
    if not hasattr(facts, "schema"):
        fail("Expected the FACTS struct from a <name>_facts.bzl, got %r. Load it " % (facts,) +
             "with: load(\":<name>_facts.bzl\", \"FACTS\")")
    if facts.schema != _SCHEMA:
        return ("this facts file is schema %s but rules_matlab reads schema %d; " +
                "regenerate it by running the simulink_codegen target's " +
                "`.update_facts` target with --run_validations=false") % (facts.schema, _SCHEMA)
    return None

def _in_tree(entry):
    """Whether a facts entry is a path inside the captured tree.

    Args:
      entry: an `outputs` or `includeDirs` entry.

    Returns:
      True, except for a `workspace`-anchored entry such as custom code.
    """
    return entry["anchor"] != "workspace"

def _sources(facts, entry_point):
    """Source paths that are, or are not, in `facts.entryPoints`.

    `entryPoints` is recorded by the MATLAB action, which reads each source and decides
    whether it defines `main()`. NOTHING HERE INSPECTS A FILENAME — a renamed or
    hand-written entry point is just as real as `rt_main`/`ert_main`.
    """

    # A dict rather than a repeated `in` over the list, since this runs once per source.
    mains = {p: None for p in facts.entryPoints}
    return [
        f["path"]
        for f in facts.outputs
        if f["role"] == "source" and _in_tree(f) and (f["path"] in mains) == entry_point
    ]

def codegen_srcs(facts):
    """Generated and runtime sources to compile, excluding any `main()`.

    Args:
      facts: the `FACTS` struct loaded from a `<name>_facts.bzl`.

    Returns:
      Tree-relative paths, for a `simulink_codegen_files` `paths` attribute.
    """
    problem = _check(facts)
    if problem:
        return stale_facts_paths(problem)
    return _sources(facts, False)

def codegen_main_srcs(facts):
    """The sources that define `main()`, if code generation produced any.

    Excluded from `codegen_srcs`, because a `main()` in a `cc_library` cannot be linked
    into another binary. Compile them into a `cc_binary` that depends on the library, or
    ignore them and write your own entry point.

    Args:
      facts: the `FACTS` struct loaded from a `<name>_facts.bzl`.

    Returns:
      Tree-relative paths; empty when nothing in the closure defines `main()` —
      an AUTOSAR component, for instance, is a library and has no entry point.
    """
    problem = _check(facts)
    if problem:
        return stale_facts_paths(problem)
    return _sources(facts, True)

def codegen_hdrs(facts):
    """Headers the generated code includes, generated and runtime alike.

    Args:
      facts: the `FACTS` struct loaded from a `<name>_facts.bzl`.

    Returns:
      Tree-relative paths, for a `simulink_codegen_files` `paths` attribute.
    """
    problem = _check(facts)
    if problem:
        return stale_facts_paths(problem)
    return [f["path"] for f in facts.outputs if f["role"] == "include" and _in_tree(f)]

def model_inputs(facts):
    """Files the model read during code generation, as workspace-relative paths.

    Args:
      facts: the `FACTS` struct loaded from a `<name>_facts.bzl`.

    Returns:
      Paths relative to the workspace root, in the order code generation reported
      them, each usable as a label from the workspace root (`//pkg:file`, or just
      `pkg/file` from a `BUILD` file at the root). Empty when the facts file is of a
      schema this version does not read.

    Use this to check the `srcs` you declared on the `simulink_codegen` target: every path
    here has to be reachable, or the build depends on something Bazel is not tracking and
    will not rebuild when it changes.

    **THIS IS A LOWER BOUND.** Static analysis plus observation of what MATLAB loaded
    covers a script reached by a computed name, but not a *data* file reached that way and
    not the files a MEX function opens itself. It tells you what you are definitely
    missing, not that you are missing nothing.
    """
    if _check(facts):
        return []
    return [f["path"] for f in facts.inputs]

def codegen_includes(facts, prefix = "", codegen = None):
    """Include directories, in code generation's own precedence order.

    Args:
      facts: the `FACTS` struct loaded from a `<name>_facts.bzl`.
      prefix: prepended to every entry. Set this to the name of the
        `simulink_codegen_files` target holding your headers, plus a `/` — that rule
        puts its outputs under `<name>/`, so an unprefixed path would not resolve.
      codegen: the NAME of the `simulink_codegen` target, when you let it declare the
        extraction targets for you by passing it `facts`. Equivalent to
        `prefix = "<codegen>.hdrs/"`, and preferable to writing that out, where a typo
        surfaces as a missing header in a compile rather than as a bad label. Mutually
        exclusive with `prefix`.

    Returns:
      Paths for a `cc_library` `includes` attribute. NOT sorted: the order is the
      include search order, and reordering it changes which header wins. Directories
      of custom code (`anchor: "workspace"`) are left out; add them yourself.
      Empty when the facts file is of a schema this version does not read.
    """
    if codegen != None:
        if prefix:
            fail("codegen_includes: pass `codegen` or `prefix`, not both — " +
                 "`codegen = %r` already means `prefix = %r`." %
                 (codegen, codegen + CODEGEN_HDRS_SUFFIX + "/"))
        prefix = codegen + CODEGEN_HDRS_SUFFIX + "/"
    if _check(facts):
        # `includes` belongs to `cc_library`, so no marker can carry a diagnostic the way
        # `codegen_srcs` does. The `simulink_codegen_files` holding the sources fails
        # during analysis, before any compile could miss a header.
        return []
    out = []
    for d in facts.includeDirs:
        if not _in_tree(d):
            continue

        # A file at the tree root has no directory part: the prefix alone, minus the
        # separator cc_library would object to.
        out.append(prefix + d["path"] if d["path"] else prefix.rstrip("/"))
    return out

def codegen_defines(facts):
    """Preprocessor defines as `KEY=value`, or bare `KEY` where there is no value.

    Args:
      facts: the `FACTS` struct loaded from a `<name>_facts.bzl`.

    Returns:
      Values for a `cc_library` `defines` attribute, without the `-D` prefix Bazel
      adds itself. NOT sorted: the order is the one code generation reported. Empty
      when the facts file is of a schema this version does not read.
    """
    if _check(facts):
        # As in `codegen_includes`: no marker can travel through a `cc_library`
        # attribute. Drop the defines and `rt_logging.h` takes its MAT-file branch,
        # including a header the recorded closure does not contain.
        return []
    out = []
    for d in facts.defines:
        out.append("%s=%s" % (d["key"], d["value"]) if d["value"] else d["key"])
    return out
