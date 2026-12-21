"""Build facts for Flight_Control. GENERATED FILE - DO NOT EDIT.

Regenerate with:
    bazel run //codegen/ProcessAdvisor:Flight_Control_code.update_facts --run_validations=false

Read this through the helpers in @rules_matlab//matlab:defs.bzl
(codegen_srcs, codegen_hdrs, codegen_includes, codegen_defines,
model_inputs) rather than by indexing the fields directly.
"""

FACTS = struct(
    schema = 5,
    model = "Flight_Control",
    release = "R2026a",
    defines = [
        {
            "key": "MODEL",
            "value": "Flight_Control",
            "flag": "-DMODEL=Flight_Control",
        },
        {
            "key": "NUMST",
            "value": "2",
            "flag": "-DNUMST=2",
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
            "value": "1",
            "flag": "-DMT=1",
        },
    ],
    config = {
        "TGT_FCN_LIB": "ISO_C",
        "TARGET_LANG_EXT": "c",
        "CODE_INTERFACE_PACKAGING": "Nonreusable function",
        "GEN_SAMPLE_MAIN": "1",
        "MULTITASKING": "1",
        "MEM_ALLOC": "RT_STATIC",
        "MODELREFS": "AHRS_Voter InnerLoop_Control Actuator_Control OuterLoop_Control",
    },
    modelRefs = [
        {
            "name": "AHRS_Voter_rtwlib",
            "path": "slprj/ert/AHRS_Voter",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
        {
            "name": "Actuator_Control_rtwlib",
            "path": "slprj/ert/Actuator_Control",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
        {
            "name": "InnerLoop_Control_rtwlib",
            "path": "slprj/ert/InnerLoop_Control",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
        {
            "name": "OuterLoop_Control_rtwlib",
            "path": "slprj/ert/OuterLoop_Control",
            "anchor": "codegen",
            "linkOnly": False,
            "precompiled": False,
            "hasChildBuildInfo": True,
        },
    ],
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
            "path": "codegen/ProcessAdvisor/02_Models/Actuator_Control/specification/Actuator_Control.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/Actuator_Control/specification/Actuator_Control~mdl.slmx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/Actuator_Control/specification/data/DD_Actuator_Control.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/Actuator_Control/specification/data/localDD_Actuator_Control.m",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/AHRS_Voter/specification/AHRS_Voter.slx",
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
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/block_libraries/ControlLib.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/block_libraries/FilterLib.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/common/specification/data/csMultiInstance.sldd",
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
        {
            "path": "codegen/ProcessAdvisor/02_Models/Flight_Control/specification/data/DD_Flight_Control.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/Flight_Control/specification/Flight_Control~mdl.slmx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/InnerLoop_Control/specification/data/DD_InnerLoop_Control.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/InnerLoop_Control/specification/InnerLoop_Control.slx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/InnerLoop_Control/specification/InnerLoop_Control~mdl.slmx",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/data/DD_OuterLoop_Control.sldd",
            "anchor": "workspace",
            "origin": "fileDependencyAnalysis",
        },
        {
            "path": "codegen/ProcessAdvisor/02_Models/OuterLoop_Control/specification/OuterLoop_Control.slx",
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
            "path": "Flight_Control_ert_rtw/Flight_Control.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "Flight_Control_ert_rtw/ert_main.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "Flight_Control_ert_rtw/Flight_Control.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "Flight_Control_ert_rtw/Flight_Control_private.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
        {
            "path": "Flight_Control_ert_rtw/Flight_Control_types.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
    ],
    entryPoints = [
        "Flight_Control_ert_rtw/ert_main.c",
    ],
    includeDirs = [
        {
            "path": "Flight_Control_ert_rtw",
            "anchor": "codegen",
            "category": "generated",
        },
    ],
)
