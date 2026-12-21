#!/usr/bin/env bash
# Copyright 2024-2026 The MathWorks, Inc.
#
# Generate the `passwd` and `group` files to bind-mount over the dynamicUser
# MATLAB container's /var/lib/extrausers, so an arbitrary runtime uid/gid
# resolves to a real user/group inside the container.
#
# It defaults to the CURRENT host user, so bind-mounted build outputs stay owned
# by you. Override any field via the environment.
#
# The files go to ${TMPDIR:-/tmp}/extrausers unless OUT_DIR says otherwise; the
# passwd/group next to this script are samples and are never rewritten.
#
# Usage:
#   tools/docker/example_extrausers/generate-extrausers.sh            # use current host user
#   MATLAB_USER=ci MATLAB_UID=1500 MATLAB_GROUP=ci MATLAB_GID=1500 \
#       tools/docker/example_extrausers/generate-extrausers.sh
#   OUT_DIR=/tmp/eu tools/docker/example_extrausers/generate-extrausers.sh
#
# Then launch the container with the directory the script reports:
#   docker run --rm -u "${MATLAB_UID}:${MATLAB_GID}" \
#     -v "${TMPDIR:-/tmp}/extrausers:/var/lib/extrausers:ro" \
#     matlab-toolchain-dynamicuser:r2026a ...
set -euo pipefail

# Identity to bake into the files. Defaults to the current host user/group.
MATLAB_USER="${MATLAB_USER:-$(id -un)}"
MATLAB_UID="${MATLAB_UID:-$(id -u)}"
MATLAB_GROUP="${MATLAB_GROUP:-$(id -gn)}"
MATLAB_GID="${MATLAB_GID:-$(id -g)}"

# HOME inside the container. Keep /home/matlab: the dynamicUser image makes that
# tree world-writable, so it is writable for any uid.
MATLAB_HOME="${MATLAB_HOME:-/home/matlab}"
MATLAB_SHELL="${MATLAB_SHELL:-/bin/bash}"

# Where to write the files. Defaults to a scratch directory, so the samples
# committed next to this script are left alone.
OUT_DIR="${OUT_DIR:-${TMPDIR:-/tmp}/extrausers}"

mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"

cat > "${OUT_DIR}/passwd" <<EOF
# Format: name:password:uid:gid:gecos:home_directory:login_shell
${MATLAB_USER}:x:${MATLAB_UID}:${MATLAB_GID}:MATLAB user:${MATLAB_HOME}:${MATLAB_SHELL}
EOF

cat > "${OUT_DIR}/group" <<EOF
# Format: name:password:gid:member_list
${MATLAB_GROUP}:x:${MATLAB_GID}:
EOF

echo "Wrote extrausers files to ${OUT_DIR}:"
echo "  user  : ${MATLAB_USER} (uid ${MATLAB_UID})"
echo "  group : ${MATLAB_GROUP} (gid ${MATLAB_GID})"
echo "  home  : ${MATLAB_HOME}"
echo
echo "Run the dynamicUser container with:"
echo "  docker run --rm -u ${MATLAB_UID}:${MATLAB_GID} \\"
echo "    -v \"${OUT_DIR}:/var/lib/extrausers:ro\" \\"
echo "    matlab-toolchain-dynamicuser:r2026a ..."
