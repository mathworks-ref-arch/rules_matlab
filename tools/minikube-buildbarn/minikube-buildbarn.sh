#!/usr/bin/env bash
# Copyright 2026 The MathWorks, Inc.

set -euo pipefail

action="deploy"
namespace="buildbarn"
matlab_image=""
runner_image="matlab-toolchain-compiler:r2026a"
license_env_file=""
frontend_address="8980:8980"
worker_replicas=2
bb_storage_image="ghcr.io/buildbarn/bb-storage:20260609T094425Z-10acc76"
bb_scheduler_image="ghcr.io/buildbarn/bb-scheduler:20260527T162223Z-c48dcda"
bb_worker_image="ghcr.io/buildbarn/bb-worker:20260527T162223Z-c48dcda"
bb_runner_installer_image="ghcr.io/buildbarn/bb-runner-installer:20260527T162223Z-c48dcda"
load_matlab_image=0
keep_rendered_manifests=0

usage() {
  cat <<'EOF'
Usage:
  tools/minikube-buildbarn/minikube-buildbarn.sh [options]

Options:
  --action <deploy|teardown|render|port-forward|status>
  --namespace <name>
  --matlab-image <content-addressed image reference the workers advertise;
                  defaults to $MATLAB_CONTAINER_IMAGE>
  --runner-image <kubernetes runner image tag>
  --license-env-file <path>
  --frontend-address <local:remote>
  --worker-replicas <count>
  --bb-storage-image <image>
  --bb-scheduler-image <image>
  --bb-worker-image <image>
  --bb-runner-installer-image <image>
  --load-matlab-image
  --keep-rendered-manifests
  -h, --help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --action)
      action="${2:?missing value for --action}"
      shift 2
      ;;
    --namespace)
      namespace="${2:?missing value for --namespace}"
      shift 2
      ;;
    --matlab-image)
      matlab_image="${2:?missing value for --matlab-image}"
      shift 2
      ;;
    --runner-image)
      runner_image="${2:?missing value for --runner-image}"
      shift 2
      ;;
    --license-env-file)
      license_env_file="${2:?missing value for --license-env-file}"
      shift 2
      ;;
    --frontend-address)
      frontend_address="${2:?missing value for --frontend-address}"
      shift 2
      ;;
    --worker-replicas)
      worker_replicas="${2:?missing value for --worker-replicas}"
      shift 2
      ;;
    --bb-storage-image)
      bb_storage_image="${2:?missing value for --bb-storage-image}"
      shift 2
      ;;
    --bb-scheduler-image)
      bb_scheduler_image="${2:?missing value for --bb-scheduler-image}"
      shift 2
      ;;
    --bb-worker-image)
      bb_worker_image="${2:?missing value for --bb-worker-image}"
      shift 2
      ;;
    --bb-runner-installer-image)
      bb_runner_installer_image="${2:?missing value for --bb-runner-installer-image}"
      shift 2
      ;;
    --load-matlab-image)
      load_matlab_image=1
      shift
      ;;
    --keep-rendered-manifests)
      keep_rendered_manifests=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "${action}" in
  deploy|teardown|render|port-forward|status) ;;
  *)
    echo "Invalid action: ${action}" >&2
    exit 2
    ;;
esac

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
template_dir="${repo_root}/tools/minikube-buildbarn/minikube-k8s"

if [[ -z "${license_env_file}" ]]; then
  license_env_file="${repo_root}/examples/.env.local"
fi

require_command() {
  local name="$1"
  if ! command -v "${name}" >/dev/null 2>&1; then
    echo "Required command '${name}' was not found on PATH." >&2
    exit 1
  fi
}

read_license_file() {
  local path="$1"
  local token

  if [[ ! -f "${path}" ]]; then
    echo "License env file not found: ${path}" >&2
    exit 1
  fi

  token="$(grep -E '^[[:space:]]*MLM_LICENSE_TOKEN=' "${path}" | tail -1 || true)"
  if [[ -z "${token}" ]]; then
    echo "License env file does not contain MLM_LICENSE_TOKEN: ${path}" >&2
    exit 1
  fi

  token="${token#*=}"
  printf '%s\n' "${token}"
}

new_render_dir() {
  mktemp -d "${TMPDIR:-/tmp}/buildbarn-minikube-XXXXXXXXXXXX"
}

render_template() {
  local source_path="$1"
  local destination_path="$2"

  sed \
    -e "s|__NAMESPACE__|${namespace}|g" \
    -e "s|__MATLAB_PLATFORM_IMAGE__|${resolved_matlab_image}|g" \
    -e "s|__WORKER_REPLICAS__|${worker_replicas}|g" \
    -e "s|__RUNNER_IMAGE__|${runner_image}|g" \
    -e "s|__BB_STORAGE_IMAGE__|${bb_storage_image}|g" \
    -e "s|__BB_SCHEDULER_IMAGE__|${bb_scheduler_image}|g" \
    -e "s|__BB_WORKER_IMAGE__|${bb_worker_image}|g" \
    -e "s|__BB_RUNNER_INSTALLER_IMAGE__|${bb_runner_installer_image}|g" \
    "${source_path}" > "${destination_path}"
}

render_manifests() {
  local output_dir="$1"

  for name in namespace.yaml storage.yaml scheduler.yaml frontend.yaml runner-wrapper.yaml worker.yaml; do
    render_template "${template_dir}/${name}" "${output_dir}/${name}"
  done
}

# The `container-image` value the workers ADVERTISE. The scheduler matches it
# against what Bazel requests as an opaque string, byte for byte, and nothing
# pulls it — so it must equal the image on //:matlab_container_platform on the
# Bazel side. Supply it here and via --repo_env=MATLAB_CONTAINER_IMAGE there.
get_matlab_image() {
  if [[ -n "${matlab_image}" ]]; then
    printf '%s\n' "${matlab_image}"
    return
  fi

  if [[ -n "${MATLAB_CONTAINER_IMAGE:-}" ]]; then
    printf '%s\n' "${MATLAB_CONTAINER_IMAGE}"
    return
  fi

  cat >&2 <<'EOF'
No MATLAB image to advertise. Pass --matlab-image <ref> or set MATLAB_CONTAINER_IMAGE.

Use the same value Bazel requests, which for this deployment is the local image
ID of the loaded MATLAB image:

  docker image inspect --format '{{.Id}}' matlab-toolchain:r2026a

and in examples/user.bazelrc:

  common:remote_minikube --repo_env=MATLAB_CONTAINER_IMAGE=sha256:<id>

A mismatch does not fail: the action queues forever and the scheduler reports
"No workers exist for ... platform".
EOF
  exit 1
}

apply_license_secret() {
  local token
  token="$(read_license_file "${license_env_file}")"
  kubectl create secret generic matlab-license \
    --namespace "${namespace}" \
    --from-literal="MLM_LICENSE_TOKEN=${token}" \
    --dry-run=client \
    -o yaml | kubectl apply -f -
}

apply_manifests() {
  local rendered_dir="$1"
  local name

  for name in storage.yaml scheduler.yaml frontend.yaml runner-wrapper.yaml worker.yaml; do
    kubectl apply -f "${rendered_dir}/${name}"
  done
}

wait_for_rollout() {
  kubectl rollout status deployment/bb-storage --namespace "${namespace}" --timeout=180s
  kubectl rollout status deployment/bb-scheduler --namespace "${namespace}" --timeout=180s
  kubectl rollout status deployment/bb-frontend --namespace "${namespace}" --timeout=180s
  kubectl rollout status deployment/matlab-worker --namespace "${namespace}" --timeout=300s
}

case "${action}" in
  status)
    require_command kubectl
    kubectl get pods --namespace "${namespace}" -o wide
    exit 0
    ;;
  port-forward)
    require_command kubectl
    kubectl port-forward --namespace "${namespace}" svc/bb-frontend "${frontend_address}"
    exit 0
    ;;
  teardown)
    require_command kubectl
    kubectl delete namespace "${namespace}" --ignore-not-found
    exit 0
    ;;
esac

resolved_matlab_image="$(get_matlab_image)"
if [[ "${resolved_matlab_image}" =~ sha256:0{64}$ ]]; then
  echo "The MATLAB image is still the placeholder digest. Set a real image before deploying." >&2
  exit 1
fi

if [[ "${load_matlab_image}" -eq 1 ]]; then
  require_command minikube
  minikube image load "${runner_image}"
fi

rendered_dir="$(new_render_dir)"
cleanup() {
  if [[ "${keep_rendered_manifests}" -eq 0 && -d "${rendered_dir}" ]]; then
    rm -rf "${rendered_dir}"
  fi
}
trap cleanup EXIT

render_manifests "${rendered_dir}"

if [[ "${action}" == "render" ]]; then
  echo "Rendered manifests to ${rendered_dir}"
  trap - EXIT
  exit 0
fi

require_command kubectl
kubectl apply -f "${rendered_dir}/namespace.yaml"
apply_license_secret
apply_manifests "${rendered_dir}"
wait_for_rollout

echo "Buildbarn is deployed in namespace '${namespace}'."
echo "Start the frontend tunnel with:"
echo "  bash ${script_dir}/minikube-buildbarn.sh --action port-forward"
