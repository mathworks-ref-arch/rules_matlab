#!/usr/bin/env bash
# Copyright 2024-2026 The MathWorks, Inc.
#
# Provision MATLAB NATIVELY inside a WSL (Ubuntu) instance — no Docker.
#
# The host-execution counterpart to build-matlab-sharedHome-image.sh: it installs
# MATLAB onto the WSL distro's own filesystem so the Bazel rules run MATLAB
# directly on the host, which is the launcher's path when MATLAB_LOCAL_DOCKER_IMAGE
# is unset.
#
# Two phases:
#   1. Base OS dependencies — the shared-library / tool set MATLAB needs at
#      runtime, read from base-dependencies_<release>.txt (apt).
#   2. MATLAB itself + toolboxes — via MATLAB Package Manager (mpm), plus the
#      matlab-batch wrapper for batch-token licensing.
#
# Run it INSIDE the target WSL instance (bash on Linux), e.g.:
#   wsl.exe -d <distro> -- bash /mnt/<drive>/path/to/rules_matlab/tools/wsl/install-matlab-wsl.sh
# or, from a shell already in the distro:
#   ./install-matlab-wsl.sh
#
# Usage / overrides (environment):
#   MATLAB_RELEASE=R2026a           # release to install (uppercase)
#   MATLAB_INSTALL_LOCATION=/opt/…  # install prefix
#   MATLAB_PRODUCT_LIST="MATLAB …"  # mpm product list (see default below)
#   DEPS_FILE=/path/to/deps.txt     # apt package list (default: matches release)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- Configuration (override via environment) -------------------------------

# MATLAB release to install. Uppercase, e.g. R2026a.
MATLAB_RELEASE="${MATLAB_RELEASE:-R2026a}"

# Short release tag used to locate the dependency list: R2026a -> 26a.
release_short="$(echo "${MATLAB_RELEASE}" | sed -E 's/^R20//' | tr '[:upper:]' '[:lower:]')"

# apt package list (the runtime shared libs MATLAB links against). One package
# per line; blank lines and #comments are ignored.
DEPS_FILE="${DEPS_FILE:-${SCRIPT_DIR}/base-dependencies_${release_short}.txt}"

# Where MATLAB is installed on the host. /opt keeps it out of any user's home so
# every WSL user shares one install; support packages still go to the invoking
# user's HOME (see the mpm call below).
MATLAB_INSTALL_LOCATION="${MATLAB_INSTALL_LOCATION:-/opt/matlab/${MATLAB_RELEASE}}"

# Products to install. mpm uses underscores for spaces and keeps hyphens.
# Kept in sync with build-matlab-sharedHome-image.sh so host-execution and container modes
# offer the same toolbox set to the Bazel rules.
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

# ---- Preflight --------------------------------------------------------------

if [[ ! -f "${DEPS_FILE}" ]]; then
  echo "install-matlab-wsl: dependency list not found: ${DEPS_FILE}" >&2
  echo "  (expected base-dependencies_${release_short}.txt for ${MATLAB_RELEASE};" >&2
  echo "   override with DEPS_FILE=/path/to/list.txt)" >&2
  exit 1
fi

echo "Installing MATLAB natively into this WSL instance"
echo "  release  : ${MATLAB_RELEASE}"
echo "  install  : ${MATLAB_INSTALL_LOCATION}"
echo "  deps file: ${DEPS_FILE}"
echo "  products :"
# shellcheck disable=SC2086
for p in ${MATLAB_PRODUCT_LIST}; do echo "    - ${p}"; done
echo

# ---- Phase 1: base OS dependencies ------------------------------------------

# Read the package list, tolerating Windows CRLF line endings (this repo lives on
# an NTFS drive) and stripping #comments / blank lines. Without `tr -d '\r'` each
# package name would carry a trailing CR and apt would reject it.
mapfile -t deps < <(tr -d '\r' < "${DEPS_FILE}" | sed -E 's/#.*$//' | grep -oE '\S+' || true)
if [[ "${#deps[@]}" -eq 0 ]]; then
  echo "install-matlab-wsl: no packages parsed from ${DEPS_FILE}" >&2
  exit 1
fi

echo "==> Installing ${#deps[@]} base dependencies via apt"
sudo DEBIAN_FRONTEND=noninteractive apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends --yes "${deps[@]}"

# ---- Phase 2: MATLAB via mpm ------------------------------------------------

workdir="$(mktemp -d)"
trap 'rm -rf "${workdir}"' EXIT

echo "==> Downloading MATLAB Package Manager (mpm)"
wget -q https://www.mathworks.com/mpm/glnxa64/mpm -O "${workdir}/mpm"
chmod +x "${workdir}/mpm"

echo "==> Installing MATLAB ${MATLAB_RELEASE} + toolboxes into ${MATLAB_INSTALL_LOCATION}"
# sudo to write under /opt; HOME is passed through explicitly so mpm installs
# support packages into the INVOKING user's home (sudo's env_reset would otherwise
# point HOME at root's). On failure, surface mpm's log before exiting.
# shellcheck disable=SC2086
sudo HOME="${HOME}" "${workdir}/mpm" install \
  --release="${MATLAB_RELEASE}" \
  --destination="${MATLAB_INSTALL_LOCATION}" \
  --products ${MATLAB_PRODUCT_LIST} \
  || { echo "mpm installation failed; log follows:" >&2; cat /tmp/mathworks_root.log 2>/dev/null >&2 || true; exit 1; }

# Put `matlab` on PATH for every user of this instance.
sudo ln -sf "${MATLAB_INSTALL_LOCATION}/bin/matlab" /usr/local/bin/matlab

echo "==> Installing matlab-batch (batch-token licensing wrapper)"
wget -q 'https://raw.githubusercontent.com/mathworks-ref-arch/matlab-dockerfile/main/alternates/non-interactive/install/install-matlab-batch.sh' \
  -O "${workdir}/install-matlab-batch.sh"
sudo bash "${workdir}/install-matlab-batch.sh"

# ---- Done -------------------------------------------------------------------

echo
echo "MATLAB ${MATLAB_RELEASE} installed at ${MATLAB_INSTALL_LOCATION}"
echo "  matlab      -> $(command -v matlab || echo '/usr/local/bin/matlab')"
echo "  matlab-batch -> $(command -v matlab-batch || echo '(installed to /usr/local/bin)')"
echo
echo "Next steps for host-execution mode:"
echo "  * Leave MATLAB_LOCAL_DOCKER_IMAGE unset so the launcher runs MATLAB on the host."
echo "  * Provide a license: export MLM_LICENSE_TOKEN=… (batch token) before running Bazel,"
echo "    or configure a license server."
echo "      WARNING: with the token exported, do NOT add --test_env/--run_env/--action_env"
echo "      =MLM_LICENSE_TOKEN while --disk_cache, --remote_cache or --remote_executor is in"
echo "      play — Bazel writes it into the cache in plaintext. See docs/credentials.md."
echo "  * Smoke test:  matlab-batch \"disp(['R' version('-release')])\""
