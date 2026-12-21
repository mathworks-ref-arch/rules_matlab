"""Build facts for model_top. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/modelref:model_top_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "model_top",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "model_top",
            "flag": "-DMODEL=model_top",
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
        "GEN_SAMPLE_MAIN": "1",
        "MULTITASKING": "0",
        "MEM_ALLOC": "RT_STATIC",
        "MODELREFS": "model_a model_b",
    },
    modelRefs = [
        {
            "name": "model_a_rtwlib",
            "path": "slprj/ert/model_a",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
        {
            "name": "model_b_rtwlib",
            "path": "slprj/ert/model_b",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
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
            "path": "codegen/modelref/model_a.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/modelref/model_b.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/modelref/model_b_extra.m",
            "anchor": "workspace",
            "origin": "inmem",
        },
        {
            "path": "codegen/modelref/model_b_params.m",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/modelref/model_params.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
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
            "path": "model_top_ert_rtw/ert_main.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "model_top_ert_rtw/model_top.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "model_top_ert_rtw/model_top.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "model_top_ert_rtw/model_top_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "model_top_ert_rtw/model_top_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
    ],
    entryPoints = [
        "model_top_ert_rtw/ert_main.c",
    ],
    includeDirs = [
        {
            "path": "model_top_ert_rtw",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
