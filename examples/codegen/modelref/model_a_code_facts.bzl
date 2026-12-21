"""Build facts for model_a. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/modelref:model_a_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "model_a",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "model_a",
            "flag": "-DMODEL=model_a",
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
        "MODELREFS": "shared_util",
    },
    modelRefs = [
        {
            "name": "shared_util_rtwlib",
            "path": "slprj/ert/shared_util",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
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
            "path": "codegen/modelref/shared_util.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/modelref/shared_util_data.mat",
            "anchor": "workspace",
            "origin": "modelWorkspaceDepChecksums",
        },
    ],
    outputs = [
        {
            "path": "slprj/ert/model_a/model_a.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/model_a/model_a.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/model_a/model_a_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/model_a/model_a_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
    ],
    entryPoints = [],
    includeDirs = [
        {
            "path": "slprj/ert/model_a",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
