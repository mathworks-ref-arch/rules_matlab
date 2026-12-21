# Copyright 2026 The MathWorks, Inc.

"""The drift gate: a validation action that fails a build whose committed facts
`.bzl` no longer matches what code generation just reported.

The committed file is a build INPUT — it is what tells `cc_library` which generated
files to compile — and nothing about editing a model updates it, so it goes stale
silently unless something compares the two.

A VALIDATION ACTION, not part of the codegen action: it is keyed on both files and
re-runs only the comparison, where putting the committed file into the codegen action's
key would re-run a licensed, minutes-long regeneration on every edit of it.

**Why the failure message names `--run_validations=false`.** Bazel runs a target's
validation actions when the target is built AND when anything that depends on it is
built — including under `bazel run`, where the failure aborts before the executable
starts (`ERROR: Build failed. Not running target`). The remedy for a stale file is
`bazel run <name>.update_facts`, which depends on the codegen target, so without the flag
the gate blocks its own remedy.
"""

load("//matlab/rules/internal:windows.bzl", "POWERSHELL")

# How many differing lines the report prints before it stops. Past a handful, the
# refreshed file plus `git diff` is the better tool.
_MAX_REPORTED_LINES = 20

def facts_gate_message_lines(dest, update_label):
    """The failure report, shared verbatim by both platforms.

    ASCII ONLY, NO APOSTROPHES, NO BACKSLASHES: these lines go into a quoted `sh`
    heredoc and into single-quoted PowerShell strings, where an apostrophe would close
    the string, and Windows PowerShell reads a BOM-less file as ANSI, turning a
    non-ASCII character into mojibake. Backticks are safe in both.

    Args:
      dest: the committed file's path, as the user sees it in their source tree.
      update_label: the `.update_facts` label that refreshes it.

    Returns:
      list[str]: the lines to print, without trailing newlines.
    """
    return [
        "simulink_codegen: {} is out of date.".format(dest),
        "",
        "Code generation now reports different build facts than the committed file",
        "records, so this build is compiling from a stale file list. Refresh it,",
        "review the diff, and commit it:",
        "",
        "    bazel run {} --run_validations=false".format(update_label),
        "",
        "Then reconcile the `srcs` of the simulink_codegen target with the `inputs`",
        "list the refreshed file records: `inputs` is what code generation actually",
        "read. It is a floor and not a ceiling, since a file reached through a",
        "computed name cannot be discovered, so review it rather than pasting it.",
        "",
        "The flag is needed on that command because this check runs for every target",
        "that depends on this one, and .update_facts is one of them: without the flag",
        "the remedy is blocked by the failure it exists to clear.",
        "",
        "--- {} (committed)".format(dest),
        "+++ regenerated",
    ]

# --- POSIX -----------------------------------------------------------------------

# `#!/bin/sh` and nothing that depends on a PATH the caller happens to have: an action's
# environment is not the client's. `diff` and `tail` come from the static action PATH.
#
# diff's exit status is three-valued — 0 same, 1 differing, >1 trouble — and only 1 means
# drift; anything else is reported as what it is.
_POSIX_TEMPLATE = """\
#!/bin/sh
set -eu
committed="$1"
generated="$2"
marker="$3"

status=0
out="$(diff -u --strip-trailing-cr "$committed" "$generated")" || status=$?
if [ "$status" -eq 0 ]; then
  : > "$marker"
  exit 0
fi
if [ "$status" -gt 1 ]; then
  echo "simulink_codegen: could not compare $committed with $generated" >&2
  exit 1
fi

cat >&2 <<'MATLAB_CODEGEN_FACTS_GATE'
{message}
MATLAB_CODEGEN_FACTS_GATE
# Drop diff's own two header lines: they name execroot paths, which the labels above
# already cover.
printf '%s\\n' "$out" | tail -n +3 >&2
exit 1
"""

def _posix_script(message_lines):
    return _POSIX_TEMPLATE.format(message = "\n".join(message_lines))

# --- Windows ---------------------------------------------------------------------

# Placeholders are substituted with `.replace`, not `.format`: PowerShell is full of
# braces and escaping every one of them would make the template unreadable.
_POWERSHELL_TEMPLATE = """\
# GENERATED FILE - DO NOT EDIT. The comparison half of the simulink_codegen drift gate.
param([string]$Committed, [string]$Generated, [string]$Marker)
$ErrorActionPreference = 'Stop'

# ReadAllText rather than Get-Content -Raw, which yields $null for an empty file. Only
# the CR of a CRLF is dropped: with core.autocrlf=true the committed file has CRLF
# endings while code generation always writes LF, and that difference is not drift.
function Read-Normalized([string]$path) {
    return [IO.File]::ReadAllText($path).Replace("`r`n", "`n")
}

$a = Read-Normalized $Committed
$b = Read-Normalized $Generated
if ($a -ceq $b) {
    [IO.File]::WriteAllText($Marker, '')
    exit 0
}

{message}

# -ceq throughout: PowerShell's -eq is case-INSENSITIVE on strings, which would hide
# a renamed file whose name differs only in case.
$committedLines = $a -split "`n"
$generatedLines = $b -split "`n"
$count = [Math]::Max($committedLines.Length, $generatedLines.Length)
$shown = 0
for ($i = 0; $i -lt $count; $i++) {
    $x = if ($i -lt $committedLines.Length) { $committedLines[$i] } else { '<no such line>' }
    $y = if ($i -lt $generatedLines.Length) { $generatedLines[$i] } else { '<no such line>' }
    if ($x -ceq $y) { continue }
    [Console]::Error.WriteLine("line {0}:" -f ($i + 1))
    [Console]::Error.WriteLine("  - {0}" -f $x)
    [Console]::Error.WriteLine("  + {0}" -f $y)
    $shown++
    if ($shown -ge {max_lines}) {
        [Console]::Error.WriteLine("... further differences not shown; run the command above and read the git diff.")
        break
    }
}
exit 1
"""

def _powershell_comparer(message_lines):
    # [Console]::Error rather than Write-Host, which writes to the host UI stream; Bazel
    # shows an action's stderr.
    emit = "\n".join([
        "[Console]::Error.WriteLine('{}')".format(line)
        for line in message_lines
    ])
    return _POWERSHELL_TEMPLATE.replace(
        "{message}",
        emit,
    ).replace(
        "{max_lines}",
        str(_MAX_REPORTED_LINES),
    )

def _windows_launcher():
    # `%~dpn0.ps1` is this .cmd's own path with the extension swapped, so the pair stays
    # together wherever Bazel runs it from, and `%*` forwards the three paths. PowerShell
    # by absolute path, since an action's PATH does not carry System32. CRLF for cmd.exe.
    return "\r\n".join([
        "@echo off",
        "setlocal",
        POWERSHELL + " -NoProfile -ExecutionPolicy Bypass -File \"%~dpn0.ps1\" %*",
        "exit /b %ERRORLEVEL%",
        "",
    ])

# --- the action ------------------------------------------------------------------

def declare_facts_drift_gate(ctx, *, generated, committed, dest, update_label, is_windows):
    """Declare the comparison action and return the marker to validate on.

    Args:
      ctx: the rule context.
      generated: File, the facts `.bzl` this build just wrote.
      committed: File, the copy in the source tree.
      dest: str, how to name the committed copy in the message.
      update_label: str, the `.update_facts` label that refreshes it.
      is_windows: bool, whether the action will run on Windows.

    Returns:
      File: the marker the action writes when the two match. Put it in
      `OutputGroupInfo(_validation = ...)` and Bazel takes care of the rest.
    """
    marker = ctx.actions.declare_file(ctx.label.name + "_facts_gate.ok")
    message_lines = facts_gate_message_lines(dest, update_label)
    inputs = [committed, generated]

    if is_windows:
        # A `.ps1` cannot be an action executable (error 193), so the executable is a
        # `.cmd` launcher and the comparison is the `.ps1` beside it.
        script = ctx.actions.declare_file(ctx.label.name + "_facts_gate.cmd")
        comparer = ctx.actions.declare_file(ctx.label.name + "_facts_gate.ps1")
        ctx.actions.write(output = comparer, content = _powershell_comparer(message_lines))
        ctx.actions.write(output = script, is_executable = True, content = _windows_launcher())
        inputs.append(comparer)
    else:
        script = ctx.actions.declare_file(ctx.label.name + "_facts_gate.sh")
        ctx.actions.write(
            output = script,
            is_executable = True,
            content = _posix_script(message_lines),
        )

    ctx.actions.run(
        executable = script,
        arguments = [committed.path, generated.path, marker.path],
        inputs = inputs,
        outputs = [marker],
        mnemonic = "MatlabFactsGate",
        progress_message = "Checking %s is up to date" % dest,
        # A file comparison: no MATLAB, no toolchain. Stated explicitly because the
        # rule itself does resolve one.
        toolchain = None,
    )
    return marker
