"""Build facts for OuterLoop_Control. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:OuterLoop_Control_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "OuterLoop_Control",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "OuterLoop_Control",
            "flag": "-DMODEL=OuterLoop_Control",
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
    inputs = [
        {
            "path": "codegen/ProcessAdvisor/01_Requirements/HighLevelReqs.slmx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/01_Requirements/HighLevelReqs.slreqx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/01_Requirements/SystemReqs.slreqx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/block_libraries/ControlLib.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/data/csSingleInstance.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/data/DD_OuterLoop_Control.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/OuterLoop_Control_Harness_HLR_6.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/OuterLoop_Control_Harness_HLR_7.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/OuterLoop_Control_Harness_HLR_8.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/OuterLoop_Control_harnessInfo.xml",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/OuterLoop_Control~mdl.slmx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
    ],
    outputs = [
        {
            "path": "slprj/ert/OuterLoop_Control/OuterLoop_Control.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/OuterLoop_Control/OuterLoop_Control.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/OuterLoop_Control/OuterLoop_Control_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/OuterLoop_Control/OuterLoop_Control_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
    ],
    entryPoints = [],
    includeDirs = [
        {
            "path": "slprj/ert/OuterLoop_Control",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
