# Local Remote Execution Runbook

Run `rules_matlab/examples` on a Buildbarn cluster in Minikube, with Bazel&trade; talking to
`grpc://localhost:8980`.

## Prerequisites

- A **Linux&reg;/WSL Bazel client** with `gcc` installed, at the runner image's major version
  (13) — see [The Bazel client must be Linux/WSL](#the-bazel-client-must-be-linuxwsl) and
  [Match the client's gcc to the image](#match-the-clients-gcc-to-the-image). The cluster
  itself can be managed from PowerShell&trade; or bash.
- `minikube`, `kubectl` and `docker` on `PATH`, with Minikube running:

  ```bash
  minikube start
  minikube update-context
  kubectl get nodes
  ```

- The runner image built and loaded. It is a MATLAB&reg; image plus a C/C++ compiler:

  ```bash
  tools/docker/build-matlab-sharedHome-image.sh          # -> matlab-toolchain:r2026a
  docker build -f tools/minikube-buildbarn/minikube-rbe-compiler.Dockerfile \
      -t matlab-toolchain-compiler:r2026a tools/minikube-buildbarn
  ```

  The first command pulls `mathworks/matlab-deps:R2026a`, so it needs working network
  access to Docker&reg; Hub. If you already have a matching local `matlab-toolchain:r2026a`
  image, the rest of the Minikube flow can still be validated without rebuilding it.

- `examples/.env.local` holding the batch licensing token, which the deploy script turns
  into the `matlab-license` secret:

  ```text
  MLM_LICENSE_TOKEN=...
  ```

### Prepare the WSL client

The runbook assumes **Ubuntu&reg;/WSL2** and uses the Linux-side `bash`, `docker`,
`kubectl`, `minikube` and `bazel` commands throughout. `bazelisk` is fine too, as long
as you invoke the same Bazel version consistently.

Install the basic Linux build tools first:

```bash
sudo apt-get update
sudo apt-get install -y build-essential curl ca-certificates
gcc --version
```

On Ubuntu 24.04 this is gcc 13, the same as the runner image. On any other distro, check
[Match the client's gcc to the image](#match-the-clients-gcc-to-the-image) before the first
build.

Install Bazel via **Bazelisk** and expose it as `bazel`:

```bash
curl -fsSL \
  https://github.com/bazelbuild/bazelisk/releases/latest/download/bazelisk-linux-amd64 \
  -o bazel
chmod +x bazel
sudo mv bazel /usr/local/bin/bazel
bazel version
```

If you prefer to keep the binary named `bazelisk`, substitute `bazelisk` for `bazel` in
the build commands below.

Install `kubectl`:

```bash
curl -LO "https://dl.k8s.io/release/$(curl -fsSL https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
chmod +x kubectl
sudo mv kubectl /usr/local/bin/kubectl
kubectl version --client
```

Enable Docker Desktop's **WSL2 integration** for the distro you use for Bazel:

1. Open Docker Desktop on Windows&reg;.
2. Go to `Settings` -> `Resources` -> `WSL Integration`.
3. Enable integration for your Ubuntu distro.
4. In WSL, verify Docker works:

```bash
docker version
```

If WSL prints `The command 'docker' could not be found in this WSL 2 distro`, the
integration is still off for that distro.

Install Minikube inside WSL:

```bash
curl -LO https://storage.googleapis.com/minikube/releases/latest/minikube-linux-amd64
sudo install minikube-linux-amd64 /usr/local/bin/minikube
minikube version
```

Start Minikube from WSL with the **docker** driver:

```bash
minikube config set rootless false
minikube start --driver=docker
kubectl config current-context
kubectl get nodes -o wide
```

Only if you already have a stale `minikube` profile from an earlier setup mistake or from a
different driver, replace it before switching drivers:

```bash
minikube delete -p minikube
minikube config set rootless false
minikube start --driver=docker
```

### Use one Docker engine throughout

`docker build`, `minikube image load` and `minikube start` must all talk to the **same**
Docker daemon. Docker Desktop on Windows and a `dockerd` inside a WSL distribution hold
separate image stores while reporting the same version and `DockerRootDir`, and neither
warns you. If you launch Minikube from WSL, build and load the runner image from WSL too.

One tag with two IDs means you have crossed engines:

```bash
docker image inspect --format '{{.Id}}' matlab-toolchain:r2026a   # run in each shell
```

`minikube image load` cannot see an image built on the other daemon. The
`MATLAB_CONTAINER_IMAGE` value is separate: it is only an opaque scheduling token, so the
deploy script and Bazel just need to use the same string byte for byte.

## 1. Configure Bazel

Copy the template and enable the config:

```bash
cd examples
cp user.example.bazelrc user.bazelrc
```

Then in `user.bazelrc`:

- Set the image the workers will advertise. It is a local image ID, since nothing pulls
  it:

  ```bash
  docker image inspect --format '{{.Id}}' matlab-toolchain:r2026a
  ```

  ```text
  common:remote_minikube --repo_env=MATLAB_CONTAINER_IMAGE=sha256:<id>
  ```

  Pass the same value to the deploy script, via `MATLAB_CONTAINER_IMAGE` or
  `--matlab-image` / `-MatlabImage`.

- Comment out any active `common --config=<local config>` line.
  `--extra_execution_platforms` accumulates rather than overrides, so a local platform
  would join the list ahead of the container one and win for every action.

Select the config per command with `--config=remote_minikube`, or add
`common --config=remote_minikube` at the bottom of the file.

## 2. Deploy

From the repo root:

```bash
bash tools/minikube-buildbarn/minikube-buildbarn.sh --action deploy --load-matlab-image
```

```powershell
powershell -ExecutionPolicy Bypass -File tools\minikube-buildbarn\minikube-buildbarn.ps1 -Action deploy -LoadMatlabImage
```

The script renders the templates in `minikube-k8s/` into a temp directory, applies the
`matlab-license` secret from `examples/.env.local`, and applies the manifests. Give it the
same advertised image you put in `user.bazelrc`, via `MATLAB_CONTAINER_IMAGE` in the
environment or `--matlab-image` / `-MatlabImage`.

Useful options: `--load-matlab-image` (`minikube image load` for the runner image),
`--worker-replicas <n>` (default 2), `--action render` (render only, print the directory),
`--action status`, `--action teardown`.

Confirm the four workloads are up:

```bash
kubectl get pods -n buildbarn -o wide
```

`bb-storage`, `bb-scheduler`, `bb-frontend`, `matlab-worker`.

## 3. Port-forward the frontend

This has to stay running for as long as Bazel uses the config:

```bash
bash tools/minikube-buildbarn/minikube-buildbarn.sh --action port-forward
```

Equivalent to `kubectl port-forward -n buildbarn svc/bb-frontend 8980:8980`.

`localhost:8980` is a gRPC&reg; REAPI endpoint, not a browser UI.

## 4. Build

From a Linux/WSL client, in `examples/`:

```bash
bazel build //:save_mat --config=remote_minikube \
    --noremote_accept_cached --execution_log_json_file=/tmp/rbe-exec.json

bazel build //codegen/counter:counter_app --config=remote_minikube \
    --noremote_accept_cached --execution_log_json_file=/tmp/rbe-counter-app.json
```

`//:save_mat` is a small `matlab_build` target with a declared output.
`//codegen/counter:counter_app` also compiles and links the generated code, exercising the
C/C++ half in the same runner image.

`--noremote_accept_cached` is required: a cache hit never reaches a worker. Bazel's local
action cache short-circuits earlier still — add `bazel clean` for a cold run.

The setup is working when both builds succeed and each log records `"runner": "remote"`:

```bash
grep -c '"runner": *"remote"' /tmp/rbe-exec.json
```

To confirm a remote **cache** hit, build again without `--noremote_accept_cached` and look
for `"cacheHit": true`.

## 5. Inspect what ran

```bash
# Server-side action records (the `runner` container is quiet by comparison)
kubectl logs -n buildbarn deploy/matlab-worker -c worker --tail=200

# An action's own stderr
bazel build //codegen/counter:counter_app --config=remote_minikube --verbose_failures

# Tests
bazel test //test:counter_test --config=remote_minikube --test_output=errors
```

The manifests also enable Buildbarn's diagnostics HTTP servers. Forward them as needed:

```bash
kubectl port-forward -n buildbarn deployment/bb-frontend 9980:9980
kubectl port-forward -n buildbarn deployment/bb-scheduler 7982:7982 9981:9980
kubectl port-forward -n buildbarn deployment/bb-storage 9982:9980
kubectl port-forward -n buildbarn deployment/matlab-worker 9983:9980
```

They expose `/metrics`, not a root page — `http://localhost:9980/` returning `404` is
normal. `http://localhost:7982/` is the scheduler's admin surface and is the one worth
opening in a browser.

## Licensing

The deploy script applies the `matlab-license` secret and mounts a wrapper script into the
runner container. `remote_minikube` points MATLAB launches at it:

```text
/opt/rules_matlab/bin/matlab-batch-wrapper.sh
```

The wrapper reads the token from `/var/run/secrets/matlab-license/MLM_LICENSE_TOKEN`,
exports it, and execs `matlab-batch`. Licensing is entirely worker-side: do not set
`MLM_LICENSE_TOKEN` in this config, and do not forward it from the client.

## The Bazel client must be Linux/WSL

`examples/` registers no C++ toolchain, so Bazel uses the one `rules_cc` auto-detects on
the client. A Windows client's toolchain carries `windows/x86_64` constraints the Linux exec
platform cannot satisfy, and analysis fails before any action is dispatched — naming the
platform, not the client:

```text
Unable to find a CC toolchain using toolchain resolution.
Target: @@rules_cc+//cc:current_cc_toolchain, Platform: @@//:matlab_container_platform
```

A Linux/WSL client yields `/usr/bin/gcc` with absolute paths the runner image satisfies,
provided both are the same gcc **major** version. The client compiles nothing, but the
toolchain is generated from the client's compiler and the worker runs it against the
image's. Its builtin include directories are version-numbered
(`/usr/lib/gcc/x86_64-linux-gnu/13/include`), and Bazel cannot check them.

### Match the client's gcc to the image

The runner image is Ubuntu 24.04, so its gcc is 13. Compare the two:

```bash
gcc -dumpversion                                                                # client
docker run --rm --entrypoint gcc matlab-toolchain-compiler:r2026a -dumpversion  # image
```

If they agree there is nothing to do. If not — Debian&reg; 13 defaults to gcc 14, for example —
install the image's major alongside the default and point the toolchain at it in
`user.bazelrc`:

```bash
sudo apt-get install -y gcc-13 g++-13
```

```text
common:remote_minikube --repo_env=CC=/usr/bin/gcc-13
```

Both packages are needed; without `g++-13` the C++ include directories cannot be read. The
runner image has `/usr/bin/gcc-13` as well, so the toolchain names a compiler that exists on
both sides. Changing `CC` regenerates the toolchain, so there is no cache to clear; switching
between this config and a local one regenerates it each time.

The linker is detected on the client too, and `lld` is preferred over `gold`. If the client
has `/usr/bin/ld.lld`, the toolchain links with it, and the runner image has none: add `lld`
to the runner image, or remove it from the client.

After a build that compiles C/C++, confirm what was generated, from `examples/`:

```bash
OB=$(bazel info output_base)/external/rules_cc++cc_configure_extension+local_config_cc
cat "$OB/builtin_include_directory_paths"   # the gcc directories should say 13
grep -E '"gcc":|fuse-ld' "$OB/BUILD"         # /usr/bin/gcc-13 (or /usr/bin/gcc), and gold
```

Only the Bazel client is constrained. Deploy, status and port-forward can be driven from
PowerShell, and the port-forward on `localhost:8980` is reachable from WSL.

`bazel run` builds the launcher remotely but executes it **locally**, so the client must be
able to exec it. WSL runs the `.sh` wrapper; a native Windows client reports error 193 even
when the target built cleanly.

## Troubleshooting

| Symptom | Cause |
|---|---|
| Build hangs; scheduler logs `No workers exist for ... platform` | The advertised `container-image` and the one Bazel requests differ. Compare `MATLAB_CONTAINER_IMAGE` in `user.bazelrc` with what the deploy script was given. The values are matched as opaque strings, so any difference queues forever. |
| `minikube image load` fails with `No such image`, or a rebuild never reaches Minikube | The image exists on a different Docker daemon than the one Minikube uses. Build and load the runner image from the same shell/environment. See [Use one Docker engine throughout](#use-one-docker-engine-throughout). |
| `Cannot read link (name=…bazel-testlogs): unknown link type` from `bazel.exe` | A WSL client wrote the convenience symlinks into a checkout also used by native Bazel. Add `common:remote_minikube --symlink_prefix=/`. |
| `Unable to find a CC toolchain ... Platform: @@//:matlab_container_platform` | Windows Bazel client. See above. |
| Every action reports `internal`, nothing dispatches | A local-docker config is also active: those actions are tagged `no-remote-exec`. Comment out the `common --config=<local config>` line. |
| `Error while uploading artifact with digest '<hash>/...'` | The per-RPC deadline expired over the port-forward. Raise `--remote_timeout`. |
| Missing header, or `absolute path inclusion(s) found in rule '//pkg:target'` naming e.g. `/usr/lib/gcc/x86_64-linux-gnu/13/include/stddef.h` | The client's `gcc` major version and the runner image's differ. Pin the image's version with `--repo_env=CC`; see [Match the client's gcc to the image](#match-the-clients-gcc-to-the-image). |
| Compiles succeed, the remote link fails with `collect2: fatal error: cannot find 'ld'` | The toolchain asks for `-fuse-ld=lld` because the client has `ld.lld`; the runner image does not. The message names `ld`, which the image does have. See [Match the client's gcc to the image](#match-the-clients-gcc-to-the-image). |

<!-- Copyright 2026 The MathWorks, Inc. -->
