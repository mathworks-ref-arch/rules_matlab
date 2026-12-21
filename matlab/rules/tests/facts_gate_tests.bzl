# Copyright 2026 The MathWorks, Inc.

"""Unit tests for the drift gate's failure message.

The message is a hardcoded literal, so what is tested is a CONTRACT the literal has to
keep and whose violation is silent. The same lines go into a quoted `sh` heredoc and into
single-quoted PowerShell strings, so one apostrophe breaks the PowerShell comparer at parse
time — on Windows only, in the failure path only. Non-ASCII is quieter still: Windows
PowerShell reads a BOM-less file as ANSI, and an em dash comes out as mojibake.

The remaining assertions pin content the message is required to carry; no build fails
without them.
"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//matlab/rules/internal:facts_gate.bzl", "facts_gate_message_lines")

_DEST = "codegen/counter/counter_code_facts.bzl"
_UPDATE_LABEL = "//codegen/counter:counter_code.update_facts"

# The printable ASCII the message may use. Anything else either breaks a shell quoting
# rule or does not survive the round trip into a generated script.
_ALLOWED = (
    " !#$%&()*+,-./0123456789:;<=>?@" +
    "ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_`" +
    "abcdefghijklmnopqrstuvwxyz{|}~"
)

def _message_is_shell_safe(ctx):
    env = unittest.begin(ctx)
    for line in facts_gate_message_lines(_DEST, _UPDATE_LABEL):
        for c in line.elems():
            asserts.true(
                env,
                c in _ALLOWED,
                ("%r in %r is not allowed in the gate message: an apostrophe ends a " +
                 "single-quoted PowerShell string, a backslash escapes in one shell " +
                 "and not the other, and a non-ASCII character reaches Windows " +
                 "PowerShell as mojibake") % (c, line),
            )
    return unittest.end(env)

message_is_shell_safe_test = unittest.make(_message_is_shell_safe)

def _message_carries_the_remedy(ctx):
    env = unittest.begin(ctx)
    lines = facts_gate_message_lines(_DEST, _UPDATE_LABEL)
    text = "\n".join(lines)

    asserts.true(env, _DEST in text, "the message must name the stale file")

    # One line, both halves: a user copies a command, not a paragraph. Without the
    # flag the command is blocked by this very gate.
    command = [line for line in lines if _UPDATE_LABEL in line]
    asserts.equals(env, 1, len(command), "exactly one line carries the refresh command")
    asserts.true(
        env,
        "--run_validations=false" in command[0],
        "the refresh command must carry the flag on the same line: %r" % command[0],
    )

    # The second half of the remedy: `srcs` is hand-maintained and `inputs` is what the
    # build actually read, so refreshing the file is not the end of it.
    asserts.true(env, "srcs" in text, "the message must point at `srcs`")
    asserts.true(env, "inputs" in text, "the message must point at the `inputs` list")
    return unittest.end(env)

message_carries_the_remedy_test = unittest.make(_message_carries_the_remedy)

def facts_gate_test_suite(name):
    """Declares every test above plus the suite that runs them.

    Args:
      name: the `test_suite` target name.
    """
    unittest.suite(
        name,
        message_is_shell_safe_test,
        message_carries_the_remedy_test,
    )
