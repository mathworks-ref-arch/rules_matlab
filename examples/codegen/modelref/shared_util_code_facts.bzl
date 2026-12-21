"""Build facts for shared_util. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/modelref:shared_util_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "shared_util",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "shared_util",
            "flag": "-DMODEL=shared_util",
        },
        {
            "key": "NUMST",
            "value": "1",
            "flag": "-DNUMST=1",
        },
        {
            "key": "NCSTATES",
            "value": "0",
            "flag": "-DNCSTATES=0",
        },
        {
            "key": "HAVESTDIO",
            "value": "",
            "flag": "-DHAVESTDIO",
        },
        {
            "key": "MODEL_HAS_DYNAMICALLY_LOADED_SFCNS",
            "value": "0",
            "flag": "-DMODEL_HAS_DYNAMICALLY_LOADED_SFCNS=0",
        },
        {
            "key": "CLASSIC_INTERFACE",
            "value": "0",
            "flag": "-DCLASSIC_INTERFACE=0",
        },
        {
            "key": "ALLOCATIONFCN",
            "value": "0",
            "flag": "-DALLOCATIONFCN=0",
        },
        {
            "key": "TID01EQ",
            "value": "0",
            "flag": "-DTID01EQ=0",
        },
        {
            "key": "TERMFCN",
            "value": "1",
            "flag": "-DTERMFCN=1",
        },
        {
            "key": "ONESTEPFCN",
            "value": "1",
            "flag": "-DONESTEPFCN=1",
        },
        {
            "key": "MAT_FILE",
            "value": "0",
            "flag": "-DMAT_FILE=0",
        },
        {
            "key": "MULTI_INSTANCE_CODE",
            "value": "0",
            "flag": "-DMULTI_INSTANCE_CODE=0",
        },
        {
            "key": "INTEGER_CODE",
            "value": "0",
            "flag": "-DINTEGER_CODE=0",
        },
        {
            "key": "MT",
            "value": "0",
            "flag": "-DMT=0",
        },
    ],
    config = {
        "TGT_FCN_LIB": "ISO_C",
        "TARGET_LANG_EXT": "c",
        "CODE_INTERFACE_PACKAGING": "Nonreusable function",
        "GEN_SAMPLE_MAIN": "0",
        "MULTITASKING": "0",
        "MEM_ALLOC": "RT_STATIC",
        "MODELREFS": "",
    },
    modelRefs = [
        {
            "name": "rtwshared",
            "path": "slprj/ert/_sharedutils",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
    ],
    inputs = [
        {
            "path": "codegen/modelref/mdlref_banner.cgt",
            "anchor": "workspace",
            "origin": "CGTChecksums",
        },
        {
            "path": "codegen/modelref/shared_util_data.mat",
            "anchor": "workspace",
            "origin": "modelWorkspaceDepChecksums",
        },
    ],
    outputs = [
        {
            "path": "slprj/ert/shared_util/shared_util.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/shared_util/shared_util.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/shared_util/shared_util_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/shared_util/shared_util_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/_sharedutils/complex_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "",
        },
        {
            "path": "slprj/ert/_sharedutils/look1_binlxpw.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "",
        },
        {
            "path": "slprj/ert/_sharedutils/buildInfo.mat",
            "anchor": "codegen",
            "category": "generated",
            "role": "",
            "group": "",
        },
        {
            "path": "slprj/ert/_sharedutils/const_params.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "",
        },
        {
            "path": "slprj/ert/_sharedutils/look1_binlxpw.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "",
        },
    ],
    entryPoints = [],
    includeDirs = [
        {
            "path": "slprj/ert/shared_util",
            "anchor": "codegen",
            "category": "generated",
        },
        {
            "path": "slprj/ert/_sharedutils",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
