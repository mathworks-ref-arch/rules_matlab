#!/usr/bin/env bash
# Copyright 2024-2026 The MathWorks, Inc.
#
# Build a non-interactive MATLAB Docker image for the Bazel MATLAB toolchain,
# using the staticUser Dockerfile, which bakes in one fixed non-root user at build
# time. Set MATLAB_USER/UID/GROUP/GID to a host user so bind-mount outputs are
# owned by the expected uid/gid.
#
# MATLAB_PRODUCT_LIST below is the toolbox set this repo's rules use
# (see docs/rules.md); trim or extend it as needed.
#
# Usage:
#   tools/docker/build-matlab-staticUser-image.sh                 # build with defaults
#   MATLAB_RELEASE=R2026a tools/docker/build-matlab-staticUser-image.sh
#   IMAGE_TAG=my_matlab:dev tools/docker/build-matlab-staticUser-image.sh
#   MATLAB_USER=jenkins MATLAB_UID=1001 MATLAB_GROUP=jenkins MATLAB_GID=1001 \
#       tools/docker/build-matlab-staticUser-image.sh
#
# After the build, pin the image by digest for reproducible/qualifiable runs:
#   docker inspect --format='{{index .RepoDigests 0}}' "${IMAGE_TAG}"

set -euo pipefail

# On Windows/Git Bash (MSYS), `--build-arg MATLAB_INSTALL_LOCATION=/opt/matlab/...`
# is rewritten into a Windows path before docker sees it, and mpm rejects that as
# "invalid characters". Exclude only that build-arg; docker still needs the
# context/Dockerfile paths converted.
export MSYS2_ARG_CONV_EXCL='MATLAB_INSTALL_LOCATION='

# ---- Configuration (override via environment) -------------------------------

# MATLAB release to install. Uppercase, e.g. R2026a.
MATLAB_RELEASE="${MATLAB_RELEASE:-R2026a}"

# Products to install. mpm uses underscores for spaces and keeps hyphens.
# Keep this list in sync with the toolbox set the Bazel rules assume.
MATLAB_PRODUCT_LIST="${MATLAB_PRODUCT_LIST:-\
MATLAB \
Simulink \
MATLAB_Coder \
Simulink_Coder \
Embedded_Coder \
Stateflow \
Fixed-Point_Designer \
AUTOSAR_Blockset \
Simulink_Check \
Simulink_Test \
Simulink_Coverage \
Requirements_Toolbox \
MATLAB_Report_Generator \
Simulink_Report_Generator \
CI/CD_Automation_for_Simulink_Check}"

# Where MATLAB is installed inside the image.
MATLAB_INSTALL_LOCATION="${MATLAB_INSTALL_LOCATION:-/opt/matlab/${MATLAB_RELEASE}}"

# Baked-in non-root user: name, uid, primary group name, and gid. Override to
# match a host user for bind-mount ownership.
MATLAB_USER="${MATLAB_USER:-matlab}"
MATLAB_UID="${MATLAB_UID:-1001}"
MATLAB_GROUP="${MATLAB_GROUP:-matlab}"
MATLAB_GID="${MATLAB_GID:-1001}"

# Tag for the resulting image. Lowercased release by default,
# e.g. matlab-toolchain-staticuser:r2026a.
IMAGE_TAG="${IMAGE_TAG:-matlab-toolchain-staticuser:$(echo "${MATLAB_RELEASE}" | tr '[:upper:]' '[:lower:]')}"

# ---- Build ------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCKERFILE="${SCRIPT_DIR}/non-interactive.staticUser.Dockerfile"

echo "Building MATLAB image (staticUser)"
echo "  release : ${MATLAB_RELEASE}"
echo "  install : ${MATLAB_INSTALL_LOCATION}"
echo "  user    : ${MATLAB_USER} (uid ${MATLAB_UID})"
echo "  group   : ${MATLAB_GROUP} (gid ${MATLAB_GID})"
echo "  tag     : ${IMAGE_TAG}"
echo "  products:"
# shellcheck disable=SC2086
for p in ${MATLAB_PRODUCT_LIST}; do echo "    - ${p}"; done

docker build \
  --file "${DOCKERFILE}" \
  --build-arg "MATLAB_RELEASE=${MATLAB_RELEASE}" \
  --build-arg "MATLAB_PRODUCT_LIST=${MATLAB_PRODUCT_LIST}" \
  --build-arg "MATLAB_INSTALL_LOCATION=${MATLAB_INSTALL_LOCATION}" \
  --build-arg "MATLAB_USER=${MATLAB_USER}" \
  --build-arg "MATLAB_UID=${MATLAB_UID}" \
  --build-arg "MATLAB_GROUP=${MATLAB_GROUP}" \
  --build-arg "MATLAB_GID=${MATLAB_GID}" \
  --tag "${IMAGE_TAG}" \
  "${SCRIPT_DIR}"

echo
echo "Built ${IMAGE_TAG}"
echo "Pin by digest for reproducible runs:"
echo "  docker inspect --format='{{index .RepoDigests 0}}' \"${IMAGE_TAG}\""
