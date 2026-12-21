"""Build facts for AHRS_Voter. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:AHRS_Voter_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "AHRS_Voter",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "AHRS_Voter",
            "flag": "-DMODEL=AHRS_Voter",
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
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_11.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_12.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter_Harness_HLR_13.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter_harnessInfo.xml",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter~mdl.slmx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/data/DD_AHRS_Voter.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/data/csSingleInstance.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/data_types/bus_types.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
    ],
    outputs = [
        {
            "path": "slprj/ert/AHRS_Voter/AHRS_Voter.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/AHRS_Voter/AHRS_Voter.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/AHRS_Voter/AHRS_Voter_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "slprj/ert/AHRS_Voter/AHRS_Voter_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
    ],
    entryPoints = [],
    includeDirs = [
        {
            "path": "slprj/ert/AHRS_Voter",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
