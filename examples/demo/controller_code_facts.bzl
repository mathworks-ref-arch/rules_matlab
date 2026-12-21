"""Build facts for controller. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //demo:controller_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "controller",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "controller",
            "flag": "-DMODEL=controller",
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
    modelRefs = [],
    inputs = [],
    outputs = [
        {
            "path": "controller_ert_rtw/controller.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "_matlabroot/rtw/c/src/common/rt_main.c",
            "anchor": "codegen",
            "category": "matlabroot",
            "role": "source",
            "group": "Legacy",
        },
        {
            "path": "controller_ert_rtw/controller.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "controller_ert_rtw/controller_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "controller_ert_rtw/controller_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "controller_ert_rtw/rtmodel.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "controller_ert_rtw/rtwtypes.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "_matlabroot/rtw/c/src/ext_mode/common/ext_work.h",
            "anchor": "codegen",
            "category": "matlabroot",
            "role": "include",
            "group": "Automatic",
        },
        {
            "path": "_matlabroot/rtw/c/src/rt_logging.h",
            "anchor": "codegen",
            "category": "matlabroot",
            "role": "include",
            "group": "Automatic",
        },
    ],
    entryPoints = [
        "_matlabroot/rtw/c/src/common/rt_main.c",
    ],
    includeDirs = [
        {
            "path": "controller_ert_rtw",
            "anchor": "codegen",
            "category": "generated",
        },
        {
            "path": "_matlabroot/rtw/c/src/ext_mode/common",
            "anchor": "codegen",
            "category": "matlabroot",
        },
        {
            "path": "_matlabroot/rtw/c/src",
            "anchor": "codegen",
            "category": "matlabroot",
        },
    ],
)
