"""Build facts for autosar_counter. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/autosar:autosar_counter_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "autosar_counter",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "autosar_counter",
            "flag": "-DMODEL=autosar_counter",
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
            "value": "0",
            "flag": "-DTERMFCN=0",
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
            "path": "autosar_counter_autosar_rtw/autosar_counter.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter_component.arxml",
            "anchor": "codegen",
            "category": "generated",
            "role": "other",
            "group": "ARXML",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter_datatype.arxml",
            "anchor": "codegen",
            "category": "generated",
            "role": "other",
            "group": "ARXML",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter_implementation.arxml",
            "anchor": "codegen",
            "category": "generated",
            "role": "other",
            "group": "ARXML",
        },
        {
            "path": "autosar_counter_autosar_rtw/autosar_counter_interface.arxml",
            "anchor": "codegen",
            "category": "generated",
            "role": "other",
            "group": "ARXML",
        },
    ],
    entryPoints = [],
    includeDirs = [
        {
            "path": "autosar_counter_autosar_rtw",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
