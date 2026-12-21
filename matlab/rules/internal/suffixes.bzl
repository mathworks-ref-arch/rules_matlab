# Copyright 2026 The MathWorks, Inc.

"""The `.update_facts` suffix, in the one place both sides of the pair can load it.

It is a CONTRACT: the MATLAB side prints `bazel run <label>.update_facts` in the header of
every generated facts file, the `simulink_codegen` macro declares the target that command
names, and the drift gate that macro also declares prints the same command when it fires.

That last one is why it lives here rather than beside the rule implementing the target:
`codegen_update.bzl` loads `codegen.bzl` for `SimulinkCodegenInfo`, so `codegen.bzl` cannot
load it back — a `.bzl` cycle is a load error. `codegen_update.bzl` re-exports this under
its own name, which is where the rest of the ruleset reads it.

The other naming suffixes (`.srcs`, `.hdrs`, `.main_srcs`) stay beside the rules that
implement them; nothing needs them across that cycle.
"""

UPDATE_FACTS_SUFFIX = ".update_facts"
