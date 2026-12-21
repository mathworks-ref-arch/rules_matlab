# Copyright 2026 The MathWorks, Inc.

"""How a stale facts file is reported, shared by the side that spots it and the side
that raises it.

A committed `<name>_facts.bzl` written by an older `rules_matlab` has to be caught, and
the ONE PLACE IT MUST NOT BE CAUGHT is the schema check in `codegen_facts.bzl`, at load
time. The remedy is to re-run the `simulink_codegen` target's `.update_facts`, which lives
in the same package as the `simulink_codegen_files` calls that project the file; Bazel
loads a package whole, so a `fail()` during loading takes down the target that would fix
the problem:

    ERROR: Skipping '//codegen/counter:counter_code.update_facts': error loading
    package 'codegen/counter': Package 'codegen/counter' contains errors

So the check is deferred to analysis time. On a schema mismatch the projection helpers hand
back this marker plus the diagnostic in place of a path list, and `simulink_codegen_files`
raises it on sight. Analysis is per-target, so `bazel run //pkg:model_code.update_facts`
goes through while `bazel build //pkg:model` fails with the message saying why.

A schema bump also makes the committed file differ from the regenerated one, so the drift
gate in `internal/facts_gate.bzl` fires on the same run — one phase later, and cleared by
the `--run_validations=false` the diagnostic names.

The marker opens with a character `simulink_codegen_files` already refuses in a path, so a
route that skipped the check still could not turn it into a copy action.
"""

# Not a path, and deliberately cannot be mistaken for one.
_MARKER = "!! stale facts file: "

def stale_facts_paths(diagnostic):
    """What a projection helper returns in place of paths when the schema is wrong.

    Args:
      diagnostic: what to tell the user, without a trailing period.

    Returns:
      A one-element list to use as a `simulink_codegen_files` `paths` value.
    """
    return [_MARKER + diagnostic]

def stale_facts_diagnostic(paths):
    """The diagnostic `paths` carries, or None if it is an ordinary path list.

    Args:
      paths: the value of a `simulink_codegen_files` `paths` attribute.

    Returns:
      The message to `fail()` with, or None.
    """
    for p in paths:
        if p.startswith(_MARKER):
            return p[len(_MARKER):]
    return None
