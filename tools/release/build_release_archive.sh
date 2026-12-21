#!/usr/bin/env bash
# Copyright 2026 The MathWorks, Inc.
#
# Build the release archive for a rules_matlab version, ready for a GitHub
# release and for Bazel Central Registry submission.
#
# It produces `rules_matlab-vX.Y.Z.tar.gz` whose contents are rooted at
# `rules_matlab-X.Y.Z/` (matching the strip_prefix in .bcr/source.template.json),
# with the version stamped into the archived MODULE.bazel, and prints the BCR
# `integrity` value (base64-encoded SHA-256) for source.template.json.
#
# Usage:
#   tools/release/build_release_archive.sh X.Y.Z [OUTPUT_DIR]
#
# The archive excludes VCS metadata, Bazel symlinks/outputs, the examples module,
# and local dev files so it is a clean, self-contained module.
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "usage: $0 X.Y.Z [OUTPUT_DIR]" >&2
  exit 2
fi

VERSION="$1"
if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$ ]]; then
  echo "error: version '${VERSION}' is not a semantic version (X.Y.Z)" >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUTPUT_DIR="${2:-${REPO_ROOT}/dist}"
PREFIX="rules_matlab-${VERSION}"
TARBALL="${OUTPUT_DIR}/rules_matlab-v${VERSION}.tar.gz"

mkdir -p "${OUTPUT_DIR}"

# Stage a clean copy so we can stamp the version into MODULE.bazel without
# touching the working tree, and control exactly what ships.
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
DEST="${STAGE}/${PREFIX}"
mkdir -p "${DEST}"

# Copy the module contents. `git archive` gives us "tracked files only", which
# keeps build outputs, .git, and untracked scratch out of the release.
git -C "${REPO_ROOT}" archive --format=tar HEAD | tar -x -C "${DEST}"

# Files that should not ship in the module archive: the examples module is used
# by the BCR presubmit from the repo, not shipped inside the module; dev-only and
# release tooling are not part of the consumable module.
#
# `tools/` is pruned PER-SUBDIR, not wholesale: the root BUILD.bazel's
# //:buildifier aliases point into //tools/buildifier, so dropping that package
# breaks `bazel build //...` inside the archive. Keep the buildifier driver; drop
# the dev-only image/release/WSL tooling, and drop the buildbarn directories —
# they are operator tooling for a build farm, not part of the module.
rm -rf \
  "${DEST}/examples" \
  "${DEST}/.github" \
  "${DEST}/.bcr" \
  "${DEST}/tools/docker" \
  "${DEST}/tools/k8s-buildbarn" \
  "${DEST}/tools/minikube-buildbarn" \
  "${DEST}/tools/release" \
  "${DEST}/tools/wsl"

# Stamp the version into the archived MODULE.bazel (version = "0.0.0" -> VERSION).
MODULE_FILE="${DEST}/MODULE.bazel"
if ! grep -q 'version = "0.0.0"' "${MODULE_FILE}"; then
  echo "warning: expected 'version = \"0.0.0\"' in MODULE.bazel; leaving as-is" >&2
else
  # Portable in-place edit (works with both GNU and BSD sed).
  sed "s/version = \"0.0.0\"/version = \"${VERSION}\"/" "${MODULE_FILE}" > "${MODULE_FILE}.tmp"
  mv "${MODULE_FILE}.tmp" "${MODULE_FILE}"
fi

# Deterministic tarball: sorted names, fixed owner/mtime, so the integrity hash
# is reproducible across machines.
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
tar --sort=name \
    --mtime="@${SOURCE_DATE_EPOCH}" \
    --owner=0 --group=0 --numeric-owner \
    -C "${STAGE}" \
    -czf "${TARBALL}" \
    "${PREFIX}"

# The hex digest, for the human-readable log line below.
if command -v sha256sum >/dev/null 2>&1; then
  RAW_HASH="$(sha256sum "${TARBALL}" | cut -d' ' -f1)"
elif command -v shasum >/dev/null 2>&1; then
  RAW_HASH="$(shasum -a 256 "${TARBALL}" | cut -d' ' -f1)"
elif command -v openssl >/dev/null 2>&1; then
  # `awk '{print $NF}'` rather than `-r` + cut: it reads both openssl output
  # shapes (`SHA2-256(file)= <hex>` and the `-r` style `<hex> *file`), so it does
  # not depend on which one this openssl produces.
  RAW_HASH="$(openssl dgst -sha256 "${TARBALL}" | awk '{print $NF}')"
else
  echo "error: no SHA-256 tool found (need sha256sum, shasum, or openssl)" >&2
  exit 1
fi

# BCR integrity: sha256-<base64(raw sha256 bytes)>. This is base64 of the 32 RAW
# bytes, not of the hex string, so the hex above cannot be piped into base64.
#
# `openssl dgst -binary` produces those raw bytes directly; the fallbacks decode
# ${RAW_HASH}. Every branch produces identical output.
#
# Do not reach for `printf '%b'` or `printf` with \x escapes here: some shells
# (notably MSYS bash) do not expand those and base64 the literal text instead of
# the bytes, giving a wrong hash rather than a clean failure. `xxd` is a last
# resort only — it ships with vim, not coreutils, so minimal CI images lack it.
if command -v openssl >/dev/null 2>&1; then
  INTEGRITY="sha256-$(openssl dgst -sha256 -binary "${TARBALL}" | base64)"
elif command -v python3 >/dev/null 2>&1; then
  INTEGRITY="sha256-$(python3 -c 'import base64,binascii,sys;print(base64.b64encode(binascii.unhexlify(sys.argv[1])).decode())' "${RAW_HASH}")"
elif command -v perl >/dev/null 2>&1; then
  INTEGRITY="sha256-$(printf '%s' "${RAW_HASH}" | perl -ne 's/([0-9a-f]{2})/chr(hex($1))/gie; print' | base64)"
elif command -v xxd >/dev/null 2>&1; then
  INTEGRITY="sha256-$(printf '%s' "${RAW_HASH}" | xxd -r -p | base64)"
else
  echo "error: cannot compute the BCR integrity hash: none of openssl," >&2
  echo "       python3, perl, or xxd is available." >&2
  exit 1
fi

# base64 wraps long lines on some platforms; the integrity value must be one line.
INTEGRITY="$(printf '%s' "${INTEGRITY}" | tr -d '\n\r')"

echo ""
echo "Built:      ${TARBALL}"
echo "sha256:     ${RAW_HASH}"
echo "integrity:  ${INTEGRITY}"

# Machine-readable side-car for automation (the release workflow reads this
# instead of scraping stdout).
printf '%s\n' "${INTEGRITY}" > "${OUTPUT_DIR}/integrity.txt"

echo ""
echo "For .bcr/source.template.json (Publish to BCR fills this automatically on"
echo "release; shown here for manual submission):"
echo "  \"integrity\": \"${INTEGRITY}\""
echo "  \"strip_prefix\": \"${PREFIX}\""
