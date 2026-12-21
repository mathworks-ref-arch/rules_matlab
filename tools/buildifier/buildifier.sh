#!/usr/bin/env bash
# Copyright 2026 The MathWorks, Inc.
#
# Repo-owned buildifier driver: formats/lints every Starlark file in the repo.
#
# Usage: `bazel run //:buildifier` (fix) / `bazel run //:buildifier.check`.
# Mode comes from the target's `args`; extra flags may be appended after `--`.
#
# DO NOT REPLACE THIS WITH the `buildifier()` macro from @buildifier_prebuilt. Its
# generated Windows `.bat` launcher makes `bazel run //:buildifier` a silent no-op
# on a native-Windows host: it resolves the wrong MANIFEST column (dying with
# "Failed to find buildifier at ..."), and its `cd "%BUILD_WORKSPACE_DIRECTORY%"`
# has no `/d`, so with the output base on C: and the repo on D: buildifier lints
# the empty runfiles tree and EXITS 0 — `buildifier.check` then passes
# unconditionally.
#
# An sh_binary avoids both: `bazel run` gives it a real runfiles handle plus
# RUNFILES_MANIFEST_FILE, and `cd` in bash is drive-agnostic. Same pattern as
# //matlab/private/launcher.

set -euo pipefail

# --- begin runfiles.bash initialization v3 ---
# Canonical preamble from @bazel_tools//tools/bash/runfiles; makes `rlocation`
# work under `bazel run` whether or not the runfiles tree was materialized.
set -uo pipefail
set +e
f=bazel_tools/tools/bash/runfiles/runfiles.bash
source "${RUNFILES_DIR:-/dev/null}/$f" 2>/dev/null ||
  source "$(grep -sm1 "^$f " "${RUNFILES_MANIFEST_FILE:-/dev/null}" | cut -f2- -d' ')" 2>/dev/null ||
  source "$0.runfiles/$f" 2>/dev/null ||
  source "$(grep -sm1 "^$f " "$0.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null ||
  source "$(grep -sm1 "^$f " "$0.exe.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null ||
  {
    echo >&2 "ERROR: cannot find $f"
    exit 1
  }
f=
set -e
# --- end runfiles.bash initialization v3 ---

buildifier="$(rlocation buildifier_prebuilt/buildifier/buildifier)"
if [[ -z "${buildifier}" || ! -e "${buildifier}" ]]; then
  echo >&2 "ERROR: could not resolve buildifier from runfiles"
  exit 1
fi

# `bazel run` sets this to the source tree; a bare invocation has no workspace to
# operate on, so fail loudly rather than silently linting the runfiles tree.
if [[ -z "${BUILD_WORKSPACE_DIRECTORY:-}" ]]; then
  echo >&2 "ERROR: BUILD_WORKSPACE_DIRECTORY is unset; run this via \`bazel run\`"
  exit 1
fi
cd "${BUILD_WORKSPACE_DIRECTORY}"

# `-prune` (not just `-type f`) on the convenience symlinks: on Windows they are
# junctions, which `find` may descend into as ordinary directories, and linting
# the output base would be both wrong and enormous.
#
# Collected with `while read` rather than `mapfile`, which needs bash 4 — macOS
# ships 3.2 and is a supported dev platform (see --config=macos in .bazelrc).
files=()
while IFS= read -r file; do
  files+=("${file}")
done < <(
  find . \
    \( -name .git -o -name 'bazel-*' -o -name dist \) -prune -o \
    -type f \
    \( -name '*.bzl' \
    -o -name '*.sky' \
    -o -name '*.bazel' \
    -o -name '*.BUILD' \
    -o -name BUILD \
    -o -name WORKSPACE \
    -o -name WORKSPACE.bzlmod \
    \) -print
)

if [[ ${#files[@]} -eq 0 ]]; then
  echo >&2 "ERROR: no Starlark files found under ${BUILD_WORKSPACE_DIRECTORY}"
  exit 1
fi

# buildifier exits 4 on "would reformat"/lint findings in check mode, 1 on a real
# error; both must propagate so CI fails.
exec "${buildifier}" "$@" "${files[@]}"
