# Copyright 2026 The MathWorks, Inc.

"""Unit tests for the `codegen_*` facts helpers.

These functions run at LOAD time, so building a target exercises nothing about them: an
error here becomes a wrong file list, a lost `-D` or a reordered include path, and the
build still succeeds.

Fixtures are hand-written, not loaded from `//examples`: that module's committed facts
files are unreachable from here, and a fixture can hold a case no model in this repository
generates — a C++ entry point, a source whose NAME looks like a harness, a closure with no
entry point.

Each fixture is the shape `build_facts.m` emits, trimmed to the fields under test.
`_check` reads `schema` first, so every fixture must carry it.
"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(
    "//matlab/rules:codegen_facts.bzl",
    "codegen_defines",
    "codegen_hdrs",
    "codegen_includes",
    "codegen_main_srcs",
    "codegen_srcs",
    "model_inputs",
)
load("//matlab/rules:codegen_files.bzl", "CODEGEN_HDRS_SUFFIX")

# Duplicated from `_SCHEMA` in codegen_facts.bzl rather than imported: a fixture that
# tracked the implementation could not detect a schema bump, which the staleness tests
# below exist to catch.
_SCHEMA = 5

def _file(path, role, group = "BuildDir", category = "generated", anchor = "codegen"):
    return {
        "path": path,
        "anchor": anchor,
        "category": category,
        "role": role,
        "group": group,
    }

# A model that generates its own entry point. `ert_main.c` and the model's own source
# share the `BuildDir` group, so the split cannot be made from `group`.
_WITH_GENERATED_MAIN = struct(
    schema = _SCHEMA,
    outputs = [
        _file("m_ert_rtw/m.c", "source"),
        _file("m_ert_rtw/ert_main.c", "source"),
        _file("m_ert_rtw/m.h", "include"),
        _file("m_ert_rtw/rtwtypes.h", "include"),
    ],
    includeDirs = [],
    defines = [],
    entryPoints = ["m_ert_rtw/ert_main.c"],
)

# The installation harness instead: different group and category, same result. Also one
# file whose role is `other`, which no helper may return.
_WITH_INSTALLED_MAIN = struct(
    schema = _SCHEMA,
    outputs = [
        _file("m_ert_rtw/m.c", "source"),
        _file(
            "_matlabroot/rtw/c/src/common/rt_main.c",
            "source",
            group = "Legacy",
            category = "matlabroot",
        ),
        _file("m_ert_rtw/m.h", "include"),
        _file("m_ert_rtw/report.html", "other", group = "Report"),
        _file("kernel32.lib", "syslib", group = "SysLib"),
    ],
    includeDirs = [],
    defines = [],
    entryPoints = ["_matlabroot/rtw/c/src/common/rt_main.c"],
)

# A C++ entry point. `entryPoints` holds paths, so the extension is not a case the helpers
# have to know about.
_CPP_MAIN = struct(
    schema = _SCHEMA,
    outputs = [
        _file("m_ert_rtw/m.cpp", "source"),
        _file("m_ert_rtw/ert_main.cpp", "source"),
    ],
    includeDirs = [],
    defines = [],
    entryPoints = ["m_ert_rtw/ert_main.cpp"],
)

# THE REGRESSION FIXTURE. Both sources are named exactly like harnesses the product ships
# — `rt_cppclass_main.cpp` and `rt_malloc_main.c` — but neither is this closure's recorded
# entry point. Matching on those names would put both in `codegen_main_srcs` and drop the
# real entry point.
_MISLEADING_NAMES = struct(
    schema = _SCHEMA,
    outputs = [
        _file("m_ert_rtw/rt_cppclass_main.cpp", "source"),
        _file("m_ert_rtw/rt_malloc_main.c", "source"),
        _file("m_ert_rtw/launch.c", "source"),
    ],
    includeDirs = [],
    defines = [],
    entryPoints = ["m_ert_rtw/launch.c"],
)

# A component, not a program: an AUTOSAR closure has no entry point at all.
_NO_MAIN = struct(
    schema = _SCHEMA,
    outputs = [
        _file("m_autosar_rtw/m.c", "source"),
        _file("m_autosar_rtw/m.h", "include"),
        _file("m_autosar_rtw/m_component.arxml", "other", group = "ARXML"),
    ],
    includeDirs = [],
    defines = [],
    entryPoints = [],
)

# Include directories in code generation's own precedence order, NOT sorted — `z` before
# `a` is what makes "not sorted" testable. The empty path is a header at the root of the
# captured tree.
_DIRS = struct(
    schema = _SCHEMA,
    outputs = [],
    includeDirs = [
        {"path": "z_ert_rtw", "anchor": "codegen", "category": "generated"},
        {"path": "_matlabroot/rtw/c/src", "anchor": "codegen", "category": "matlabroot"},
        {"path": "a_shared", "anchor": "codegen", "category": "generated"},
        {"path": "", "anchor": "codegen", "category": "generated"},
    ],
    defines = [],
    entryPoints = [],
)

# `flag` holds a deliberately WRONG value in every entry, so it shows up in the output if
# a helper ever reads it. None may: Bazel's `defines` attribute adds the `-D` itself, and
# passing `flag` through would emit `-D-DKEY=…`.
_DEFINES = struct(
    schema = _SCHEMA,
    outputs = [],
    includeDirs = [],
    defines = [
        {"key": "MODEL", "value": "counter", "flag": "-DWRONG"},
        {"key": "HAVESTDIO", "value": "", "flag": "-DWRONG"},
        {"key": "MAT_FILE", "value": "0", "flag": "-DWRONG"},
        {"key": "AAA_LAST", "value": "1", "flag": "-DWRONG"},
    ],
    entryPoints = [],
)

# What the build READ: workspace-relative, not tree-relative, and deliberately resembling
# nothing in `outputs`. `origin` records which mechanism knew about each file; no helper
# returns it, hence the absurd value.
_INPUTS = struct(
    schema = _SCHEMA,
    outputs = [_file("m_ert_rtw/m.c", "source")],
    inputs = [
        {"path": "codegen/m.slx", "anchor": "workspace", "origin": "WRONG"},
        {"path": "codegen/params.sldd", "anchor": "workspace", "origin": "WRONG"},
        {"path": "shared/lib/util.slx", "anchor": "workspace", "origin": "WRONG"},
    ],
    includeDirs = [],
    defines = [],
    entryPoints = [],
)

# One schema behind, and shaped like it: the previous schema called the generated closure
# `files` and carried no `inputs`. A helper that read a field before checking `schema`
# would fail on a field that is genuinely absent, as it would on a real stale file.
_STALE = struct(
    schema = _SCHEMA - 1,
    files = [
        {
            "path": "m_ert_rtw/m.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
            "entryPoint": False,
        },
    ],
    includeDirs = [{"path": "m_ert_rtw", "anchor": "codegen", "category": "generated"}],
    defines = [{"key": "MODEL", "value": "m", "flag": "-DMODEL=m"}],
)

def _split_generated_main(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["m_ert_rtw/m.c"],
        codegen_srcs(_WITH_GENERATED_MAIN),
        "codegen_srcs must exclude the recorded entry point",
    )
    asserts.equals(
        env,
        ["m_ert_rtw/ert_main.c"],
        codegen_main_srcs(_WITH_GENERATED_MAIN),
        "codegen_main_srcs must return exactly the recorded entry point",
    )
    return unittest.end(env)

split_generated_main_test = unittest.make(_split_generated_main)

def _split_installed_main(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["m_ert_rtw/m.c"],
        codegen_srcs(_WITH_INSTALLED_MAIN),
        "an entry point from the installation is excluded the same way",
    )
    asserts.equals(
        env,
        ["_matlabroot/rtw/c/src/common/rt_main.c"],
        codegen_main_srcs(_WITH_INSTALLED_MAIN),
    )
    return unittest.end(env)

split_installed_main_test = unittest.make(_split_installed_main)

def _cpp_main(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, ["m_ert_rtw/m.cpp"], codegen_srcs(_CPP_MAIN))
    asserts.equals(
        env,
        ["m_ert_rtw/ert_main.cpp"],
        codegen_main_srcs(_CPP_MAIN),
        "a C++ entry point is a path like any other; the extension is not consulted",
    )
    return unittest.end(env)

cpp_main_test = unittest.make(_cpp_main)

def _names_are_not_the_signal(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["m_ert_rtw/rt_cppclass_main.cpp", "m_ert_rtw/rt_malloc_main.c"],
        codegen_srcs(_MISLEADING_NAMES),
        "a source whose NAME looks like a harness stays a source unless recorded " +
        "as an entry point",
    )
    asserts.equals(
        env,
        ["m_ert_rtw/launch.c"],
        codegen_main_srcs(_MISLEADING_NAMES),
        "the recorded entry point is returned whatever it is called",
    )
    return unittest.end(env)

names_are_not_the_signal_test = unittest.make(_names_are_not_the_signal)

def _no_main(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        [],
        codegen_main_srcs(_NO_MAIN),
        "a component has no entry point, and the empty list is the answer",
    )
    asserts.equals(
        env,
        ["m_autosar_rtw/m.c"],
        codegen_srcs(_NO_MAIN),
        "with no entry point recorded, every source is a library source",
    )
    return unittest.end(env)

no_main_test = unittest.make(_no_main)

def _roles(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["m_ert_rtw/m.h"],
        codegen_hdrs(_WITH_INSTALLED_MAIN),
        "codegen_hdrs returns role == include only: not the report, not the syslib",
    )

    # Disjointness across all three helpers is what lets a `cc_library` take both lists
    # without compiling a file twice.
    srcs = codegen_srcs(_WITH_INSTALLED_MAIN)
    mains = codegen_main_srcs(_WITH_INSTALLED_MAIN)
    hdrs = codegen_hdrs(_WITH_INSTALLED_MAIN)
    for p in hdrs:
        asserts.false(env, p in srcs, "%s is in both hdrs and srcs" % p)
        asserts.false(env, p in mains, "%s is in both hdrs and main_srcs" % p)
    for p in mains:
        asserts.false(env, p in srcs, "%s is in both main_srcs and srcs" % p)
    return unittest.end(env)

roles_test = unittest.make(_roles)

def _includes_order_and_prefix(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        [
            "hdrs/z_ert_rtw",
            "hdrs/_matlabroot/rtw/c/src",
            "hdrs/a_shared",
            "hdrs",
        ],
        codegen_includes(_DIRS, prefix = "hdrs/"),
        "include order is search precedence and must not be sorted; the root " +
        "directory is the prefix without its separator",
    )
    asserts.equals(
        env,
        ["z_ert_rtw", "_matlabroot/rtw/c/src", "a_shared", ""],
        codegen_includes(_DIRS),
        "prefix defaults to empty",
    )

    # The `codegen = ` form has to land on the SAME strings the macro's own `<name>.hdrs`
    # target roots its outputs under. A hand-written prefix can drift from the target name,
    # and the symptom is a header the compiler cannot find rather than a bad label.
    asserts.equals(
        env,
        codegen_includes(_DIRS, prefix = "m_code" + CODEGEN_HDRS_SUFFIX + "/"),
        codegen_includes(_DIRS, codegen = "m_code"),
        "codegen = <name> must mean exactly prefix = <name> + the hdrs suffix + /",
    )
    return unittest.end(env)

includes_order_and_prefix_test = unittest.make(_includes_order_and_prefix)

def _defines_order_and_form(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["MODEL=counter", "HAVESTDIO", "MAT_FILE=0", "AAA_LAST=1"],
        codegen_defines(_DEFINES),
        "defines keep code generation's order, drop the -D, and render a valueless " +
        "define as a bare key",
    )
    return unittest.end(env)

defines_order_and_form_test = unittest.make(_defines_order_and_form)

def _inputs(ctx):
    env = unittest.begin(ctx)
    asserts.equals(
        env,
        ["codegen/m.slx", "codegen/params.sldd", "shared/lib/util.slx"],
        model_inputs(_INPUTS),
        "model_inputs returns the recorded paths in order, and nothing but the paths",
    )

    # `inputs` and `outputs` are separate lists over separate trees, and reading one for
    # the other returns plausible-looking paths, so the separation is asserted.
    asserts.equals(
        env,
        ["m_ert_rtw/m.c"],
        codegen_srcs(_INPUTS),
        "the source list still comes from outputs, unaffected by inputs",
    )
    for p in model_inputs(_INPUTS):
        asserts.false(env, p in codegen_srcs(_INPUTS), "%s crossed over from inputs" % p)
    return unittest.end(env)

inputs_test = unittest.make(_inputs)

def _stale_schema(ctx):
    env = unittest.begin(ctx)

    # A stale facts file is reported at ANALYSIS time, keeping the `.update_facts` target
    # in the same package loadable, so these calls must NOT fail here: they return a single
    # entry carrying the diagnostic, which `simulink_codegen_files` raises. Asserted
    # through the message, the marker constant being private to internal/stale_facts.bzl.
    for got in [codegen_srcs(_STALE), codegen_hdrs(_STALE), codegen_main_srcs(_STALE)]:
        asserts.equals(env, 1, len(got), "a stale facts file yields one entry")
        asserts.true(
            env,
            "schema %d" % (_SCHEMA - 1) in got[0],
            "the diagnostic names the schema found: %s" % got[0],
        )
        asserts.true(
            env,
            "schema %d" % _SCHEMA in got[0],
            "the diagnostic names the schema expected: %s" % got[0],
        )
        asserts.true(
            env,
            "update_facts" in got[0],
            "the diagnostic names the target that fixes it: %s" % got[0],
        )

    # These two feed `cc_library` attributes, which cannot carry a diagnostic, so they
    # return nothing.
    asserts.equals(env, [], codegen_includes(_STALE, prefix = "hdrs/"))
    asserts.equals(env, [], codegen_defines(_STALE))

    # `model_inputs` feeds a `srcs` attribute, which cannot carry a diagnostic either.
    # `_STALE` has no `inputs` field, so this also proves `schema` is checked first.
    asserts.equals(env, [], model_inputs(_STALE))
    return unittest.end(env)

stale_schema_test = unittest.make(_stale_schema)

# Custom code named in the model's configuration. It is recorded at its source-tree path,
# which no extraction target can copy out of the tree. A custom `main()` is an entry point
# like the generated one, and stays out of `codegen_main_srcs` for the same reason.
_CUSTOM_CODE = struct(
    schema = _SCHEMA,
    outputs = [
        _file("m_ert_rtw/m.c", "source"),
        _file("m_ert_rtw/ert_main.c", "source"),
        _file("m_ert_rtw/m.h", "include"),
        _file("pkg/custom.c", "source", category = "custom", anchor = "workspace"),
        _file("pkg/custom_main.c", "source", category = "custom", anchor = "workspace"),
        _file("pkg/custom.h", "include", category = "custom", anchor = "workspace"),
    ],
    includeDirs = [
        {"path": "m_ert_rtw", "anchor": "codegen", "category": "generated"},
        {"path": "pkg", "anchor": "workspace", "category": "custom"},
    ],
    defines = [],
    entryPoints = ["m_ert_rtw/ert_main.c", "pkg/custom_main.c"],
)

def _custom_code_not_projected(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, ["m_ert_rtw/m.c"], codegen_srcs(_CUSTOM_CODE))
    asserts.equals(env, ["m_ert_rtw/ert_main.c"], codegen_main_srcs(_CUSTOM_CODE))
    asserts.equals(env, ["m_ert_rtw/m.h"], codegen_hdrs(_CUSTOM_CODE))
    asserts.equals(env, ["m_ert_rtw"], codegen_includes(_CUSTOM_CODE))
    return unittest.end(env)

custom_code_not_projected_test = unittest.make(_custom_code_not_projected)

def codegen_facts_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        split_generated_main_test,
        split_installed_main_test,
        cpp_main_test,
        names_are_not_the_signal_test,
        no_main_test,
        roles_test,
        includes_order_and_prefix_test,
        defines_order_and_form_test,
        inputs_test,
        stale_schema_test,
        custom_code_not_projected_test,
    )
