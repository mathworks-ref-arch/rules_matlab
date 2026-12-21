# Copyright 2026 The MathWorks, Inc.

"""`$(location ...)` expansion for text that MATLAB reads, not a shell.

`ctx.expand_location` shell-quotes a path holding anything outside
`[A-Za-z0-9@%_+:,./-]`, so `'$(location out file.txt)'` in a MATLAB statement becomes
`''bazel-out/.../out file.txt''`, which does not parse. The functions here expand each
single-path placeholder on its own and strip that quoting, so the path arrives exactly
as written on disk.
"""

# The `$(...)` functions that yield ONE path. The plural forms join several paths with
# spaces, where the quoting is what keeps them apart, so they are left to Bazel.
_SINGLE_PATH_FUNCTIONS = ["location", "execpath", "rootpath", "rlocationpath"]

def shell_unquote(s):
    """Undo Bazel's quoting of one path: `'a b'` -> `a b`, `'it'\\''s'` -> `it's`.

    Args:
      s: one path as `ctx.expand_location` returned it.

    Returns:
      The path as it is on disk. A path Bazel left bare is returned unchanged.
    """
    if len(s) >= 2 and s.startswith("'") and s.endswith("'"):
        return s[1:-1].replace("'\\''", "'")
    return s

def expand_single_paths(text, expand, rename = {}):
    """Replace every single-path placeholder in `text` with its unquoted expansion.

    Args:
      text: the string to expand.
      expand: called with one placeholder, e.g. `$(location :x)`, returning what
        `ctx.expand_location` would.
      rename: placeholder functions to expand as another, e.g.
        `{"location": "rlocationpath"}`.

    Returns:
      `text` with those placeholders expanded and every other `$(...)` left as written.
    """
    pieces = []
    rest = text
    for _ in range(text.count("$(")):
        start = rest.find("$(")
        end = rest.find(")", start)
        if start < 0 or end < 0:
            break
        token = rest[start:end + 1]
        pieces.append(rest[:start])
        function = token[2:-1].split(" ", 1)[0]
        if function in _SINGLE_PATH_FUNCTIONS:
            if function in rename:
                token = "$(" + rename[function] + token[2 + len(function):]
            pieces.append(shell_unquote(expand(token)))
        else:
            pieces.append(token)
        rest = rest[end + 1:]
    pieces.append(rest)
    return "".join(pieces)

def expand_location_for_matlab(ctx, text, targets, rename = {}):
    """`ctx.expand_location`, minus the shell quoting on single-path placeholders.

    Args:
      ctx: the rule context.
      text: the string to expand.
      targets: what the placeholders may name, as for `ctx.expand_location`.
      rename: as for `expand_single_paths`.

    Returns:
      The expanded string. Like `ctx.expand_location`, it fails on an undeclared label.
    """
    text = expand_single_paths(
        text,
        lambda token: ctx.expand_location(token, targets = targets),
        rename,
    )
    return ctx.expand_location(text, targets = targets)
