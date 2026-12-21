# Copyright 2026 The MathWorks, Inc.

"""A committed facts file for codegen_macro_tests.bzl, hand-written in the shape
`build_facts.m` emits and trimmed to the fields the extraction targets read."""

FACTS = struct(
    schema = 5,
    model = "codegen_fixture",
    outputs = [
        {
            "path": "codegen_fixture_ert_rtw/codegen_fixture.c",
            "anchor": "codegen",
            "category": "generated",
            "role": "source",
            "group": "BuildDir",
        },
        {
            "path": "codegen_fixture_ert_rtw/codegen_fixture.h",
            "anchor": "codegen",
            "category": "generated",
            "role": "include",
            "group": "BuildDir",
        },
    ],
    entryPoints = [],
)
