# Running a Buildbarn build farm on Kubernetes

A Helm&reg; chart that stands up a [Buildbarn](https://github.com/buildbarn)
remote-execution farm and points `rules_matlab` builds at it. MATLAB&reg; actions
(`simulink_codegen`, `matlab_build`, `matlab_test`, `simulink_test`,
`simulink_modeladvisor_test`) run in your MATLAB image, C/C++ actions run in a generic
build image, both share one cache, and each pool scales on its own. `matlab_run` is not
among them: it runs on the client.

| File | What it is |
|---|---|
| `k8s-helm/values.yaml` | Every setting, documented in place |
| `k8s-helm/templates/` | The manifests |
| `cc-runner.Dockerfile` | Builds the generic C/C++ image |

**Run every command below from this folder** (`tools/k8s-buildbarn/`), and install **one
release per namespace** — object names are not release-prefixed, so two releases in
one namespace collide.

## The farm

![Buildbarn farm topology](farm-topology.svg)

| Component | Role | Replicas |
|---|---|---|
| **bb-frontend** | The endpoint Bazel&trade; dials | `frontend.replicas` (2) |
| **bb-scheduler** | The queue; matches actions to pools by image | 1, fixed |
| **bb-storage** | CAS, action cache, file-system access cache | 1, fixed |
| **worker pods** | One `bb-worker` plus one *slot* container per concurrent action | per pool |

Bazel must dial **bb-frontend**, not the scheduler. Do not scale bb-scheduler or
bb-storage.

| Port | Where | What |
|---|---|---|
| 8980 | bb-frontend | The gRPC&reg; endpoint Bazel dials |
| 8981 | bb-storage | CAS / AC / FSAC |
| 8982 / 8983 | bb-scheduler | Client-facing / worker-facing |
| 7982 | bb-scheduler | Admin HTTP — the status page |
| 8984 | bb-scheduler | Queue state over gRPC |
| 9980 | every component | Prometheus&reg; metrics, at `/metrics` |

7982 and 8984 are not on the bb-scheduler Service; `port-forward` reaches them without
one. Neither serves the Execution or Capabilities APIs, so do not point Bazel at them.

On 9980, `/metrics` is the only path served; `/` answers `404 page not found`. 7982 is the
one port with a browseable page. Go profiling (`/debug/pprof/…`) is off by default;
`diagnostics.enablePprof` turns it on.

## Before you start

- **Helm 3** and **kubectl**.
- A Kubernetes&reg; cluster, version 1.28 or later. Any distribution.
- **A node pool for workers**, labelled and tainted `rules-matlab.io/pool=workers`
  (see [Sizing](#sizing)). This is the only cluster setup the chart cannot do.
- A container registry your cluster and your developers can both reach.
- **A MATLAB image** — build the **sharedHome** variant from `tools/docker/`.
- **A batch licensing token (`MLM_LICENSE_TOKEN`)** — to request one, see
  [devops-integration-guide/licensing.md](https://github.com/mathworks/devops-integration-guide/blob/main/licensing.md).
  Here it belongs in a cluster Secret and nowhere else; see
  [docs/credentials.md](../../docs/credentials.md).
- **Linux&reg;, WSL, or CI on the machine that runs `bazel`.** A native Windows&reg; client cannot
  drive a remote build. Tests die in their wrapper with `/usr/bin/env: 'bash': No such
  file or directory`, and any C++ target dies earlier, during analysis, at `0 processes`:

  ```
  ERROR: … While resolving toolchains for target //pkg/some_cc_target: No matching
  toolchains found for types:
    @@bazel_tools//tools/cpp:toolchain_type
  ```

  Neither message mentions the client. See
  [Remote execution is driven from a Linux client](../../docs/toolchains.md#remote-execution-is-driven-from-a-linux-client).

  Deploying and operating the farm is unaffected — run Helm and `kubectl` from anywhere.

## Deploying

### 1. Create the namespace

```bash
kubectl create namespace buildbarn
```

Create it up front, not with `helm install --create-namespace`, so the Secrets in
steps 3 and 4 can exist before the workers start.

### 2. Build and push the two images

```bash
# MATLAB image, from the repository root
tools/docker/build-matlab-sharedHome-image.sh
docker tag  matlab-toolchain:r2026a <registry>/matlab-toolchain:r2026a
docker push <registry>/matlab-toolchain:r2026a

# generic C/C++ image, from this folder
docker build -f cc-runner.Dockerfile -t <registry>/cc-runner:latest .
docker push <registry>/cc-runner:latest
```

Then read back the digests you will put in your values file:

```bash
docker inspect --format='{{index .RepoDigests 0}}' <registry>/matlab-toolchain:r2026a
docker inspect --format='{{index .RepoDigests 0}}' <registry>/cc-runner:latest
```

That reads the *local* image, so it answers only right after the push above; on a reinstall,
or from a machine that never built these, ask your registry. Confirm you got a `sha256:…`
before pasting it into a values file — an empty digest queues every action forever rather
than failing.

The generic image must carry the same compiler, at the same paths and major version, as the
machines that dispatch to it. `cc-runner.Dockerfile` is `FROM ubuntu:24.04` at gcc 13;
change the base image and `GCC_MAJOR` if your developers run something else. A single
developer on a different default instead installs gcc 13 alongside it and sets
`common:remote --repo_env=CC=/usr/bin/gcc-13`; see
[What the generic image must contain](../../docs/toolchains.md#what-the-generic-image-must-contain).

### 3. Create the registry pull Secret

Skip this if your images are public or your cluster authenticates to its registry
by identity. The Buildbarn images themselves are public.

Check what your Docker&reg; config holds for the registry before reusing it:

```bash
docker login <registry>
grep -A3 -E 'credsStore|"<registry>"' "$HOME/.docker/config.json"
```

An `auth` field means the credential is in the file:

```bash
kubectl -n buildbarn create secret generic registry-pull \
  --type=kubernetes.io/dockerconfigjson \
  --from-file=.dockerconfigjson="$HOME/.docker/config.json"
```

A `credsStore` line with no `auth` field means Docker keeps the credential in an OS keychain
Kubernetes cannot read. Build the Secret from the credential instead — also the form for a
CI machine with no Docker config:

```bash
read -rsp 'registry password: ' REG_PW && echo
kubectl -n buildbarn create secret docker-registry registry-pull \
  --docker-server=<registry> --docker-username=<user> --docker-password="$REG_PW"
unset REG_PW
```

A Secret built from a config file with no credential is accepted without complaint and fails
at the far end, as `ImagePullBackOff` on every worker pod.

### 4. Create the MATLAB license Secret

```bash
umask 077
printf %s '<your-token>' > /tmp/MLM_LICENSE_TOKEN
kubectl -n buildbarn create secret generic matlab-license \
  --from-file=/tmp/MLM_LICENSE_TOKEN
rm -f /tmp/MLM_LICENSE_TOKEN
```

Use `printf %s`, not a shell redirect — a stored trailing newline makes every MATLAB action
fail as if the token were invalid. The key name is the file's basename, so the file must be
named `MLM_LICENSE_TOKEN`. The Secret's name comes from `licenseSecret`, and only pools with
`licensed: true` receive it.

### 5. Write your values file

Save this as `my-values.yaml` — the name the remaining steps use:

```yaml
images:
  matlab: <registry>/matlab-toolchain@sha256:<digest>
  cc: <registry>/cc-runner@sha256:<digest>

imagePullSecret: registry-pull

workers:
  matlab:
    replicas: 2
  cc:
    replicas: 2
```

Only the keys you are changing; Helm merges the rest from `values.yaml`. To drop a
pool, set it to null:

```yaml
workers:
  cc: null
```

To see what would be sent to the cluster:

```bash
helm template farm k8s-helm/ -n buildbarn --values my-values.yaml
```

### 6. Install

```bash
helm install farm k8s-helm/ --namespace buildbarn --values my-values.yaml

kubectl -n buildbarn rollout status deploy/bb-storage deploy/bb-scheduler deploy/bb-frontend
kubectl -n buildbarn rollout status deploy/matlab-worker deploy/cc-worker
```

This also installs a Prometheus and the autoscaler CronJob; set
`prometheus.enabled: false` and `autoscaler.enabled: false` to leave both out.

### 7. Point Bazel at the farm

For a first build, port-forward the frontend:

```bash
kubectl -n buildbarn port-forward svc/bb-frontend 8980:8980
```

For real use set `frontend.service.type: LoadBalancer` (with whatever
`frontend.service.annotations` your provider needs), or use a gRPC-capable ingress
or service mesh, and give developers that address. Read
[Authorization](#authorization) first.

Then, in each developer's gitignored `user.bazelrc` — the same two digests this
release was installed with:

```
common --repo_env=MATLAB_CONTAINER_IMAGE=<registry>/matlab-toolchain@sha256:<digest>
common --repo_env=GENERIC_CONTAINER_IMAGE=<registry>/cc-runner@sha256:<digest>
build --remote_executor=grpc://localhost:8980
build --remote_local_fallback=false
```

Start with one small target rather than the whole suite:

```bash
cd ../../examples
bazel clean
bazel build //:save_mat --config=remote
```

`//:save_mat` is a `matlab_build` with one declared output, so it exercises the whole
path — frontend, scheduler, licensed worker, CAS — for the MATLAB pool. Do not use a
`matlab_run` target: those run on the client and pass whether or not the farm works.

Then the full suite, which also exercises the generic pool:

```bash
bazel test //... --config=remote
```

`--config=remote` is defined in `examples/.bazelrc`, which registers the two execution
platforms from `examples/platforms.bzl`. Keep the generic platform listed first: Bazel takes
the first compatible platform, and a C/C++ target matches both. Do not forward
`MLM_LICENSE_TOKEN` from the client in any form — licensing here is worker-side.

`bazel clean` first, or Bazel's own action cache answers every action before it reaches the
farm and the build passes having executed nothing remotely. Read the count in the summary:

```
INFO: N processes: N internal, N remote.
```

`remote` must be nonzero. A run served from the farm's cache is counted separately, as
`N remote cache hit`. To confirm MATLAB actions landed on the licensed pool:

```bash
kubectl -n buildbarn logs -l rules-matlab/worker-pool=matlab -c worker --tail=20 \
  --ignore-errors
```

Keep `--ignore-errors`: without it, one pod still in `PodInitializing` — normal after the
pool scaled up — makes `kubectl logs` abort for the whole selector.

## Verifying

```bash
kubectl -n buildbarn get pods

kubectl -n buildbarn port-forward deploy/bb-scheduler 7982:7982
# then open http://localhost:7982/
```

The page lists one platform queue per pool, each with workers attached and none drained. A
queue with no workers means the image string the workers advertise does not match the one
Bazel asks for.

Per-pool and cross-pool views:

```bash
kubectl -n buildbarn get pods -l rules-matlab/role=worker
kubectl -n buildbarn logs  -l rules-matlab/role=worker -c worker --tail=20 --ignore-errors
kubectl -n buildbarn get pods -l rules-matlab/worker-pool=matlab
```

## Sizing

Label and taint the worker pool before installing:

```bash
kubectl label nodes -l <your-pool-selector> rules-matlab.io/pool=workers
kubectl taint nodes -l <your-pool-selector> rules-matlab.io/pool=workers:NoSchedule
```

If you have no separate pool, set `workerNodePool.enabled: false` — and do not enable
cluster autoscaling, since nothing then keeps scale-in away from your cache.

**Add capacity with replicas, not `slotsPerPod`.** A pod's request is the sum of its slots
and the kube-scheduler places whole pods, so larger pods pack worse.

**Per-slot resource requests are required** — the chart refuses to render a pool without
them. Do not add limits: a memory limit's kill takes `bb_runner` with it and fails every
action in that slot.

**Cache size.** `storage.cas` splits the CAS into a fixed number of blocks and a blob must
fit inside one block, so block size is total ÷ block count. The shipped 19 GiB in 512 MiB
blocks suits generated code and test logs. The arithmetic is in `values.yaml`.

`execution.defaultTimeoutSeconds` also sets each worker pod's
`terminationGracePeriodSeconds`; raise them together.

## Metrics and autoscaling

Both are on by default. Off, each pool stays at the replica count in your values
file:

```yaml
prometheus:
  enabled: false
autoscaler:
  enabled: false
```

On, `bb-autoscaler` runs once a minute, reads outstanding actions per platform queue
from Prometheus, and sets `replicas` on each worker Deployment between that pool's
`autoscaling.minReplicas` and `maxReplicas`.

If you already run Prometheus, set `prometheus.enabled: false` and point
`autoscaler.prometheusEndpoint` at yours; it only has to scrape the
`prometheus.io/scrape` pods in this namespace.

`autoscaling.minReplicas: 0` scales a pool to zero. It needs the predeclared
platform queues the chart generates from `workers` — without them an idle farm
deletes its own queues and the next build fails outright instead of waiting.

```bash
kubectl -n buildbarn logs -l app=bb-autoscaler --tail=50
kubectl -n buildbarn get deploy -l rules-matlab/role=worker -w
```

A node group with no matching Prometheus sample is skipped with one warning line and
the CronJob still reports success, so that pool freezes at its current size.

## Upgrading, rolling back, removing

```bash
helm upgrade  farm k8s-helm/ --namespace buildbarn --values my-values.yaml
helm history  farm -n buildbarn
helm rollback farm <revision> -n buildbarn
helm uninstall farm --namespace buildbarn
```

Workloads hash the configuration they read, so pods consuming a changed ConfigMap roll.
`maxSurge: 0` makes a replacement worker pod wait for an old one to finish its action, so
`kubectl rollout status` sitting there for minutes is normal.

Storage is an `emptyDir`, so anything that restarts `bb-storage` — including a rollback —
gives you a cold cache. `helm uninstall` leaves the namespace and both Secrets behind.

To preview an upgrade, with the `helm-diff` plugin:

```bash
helm diff upgrade farm k8s-helm/ --namespace buildbarn --values my-values.yaml
```

## Authorization

**As shipped, every Buildbarn authorizer is `allow: {}`** — any client that can
reach the frontend can read the cache, write to it, and execute arbitrary actions on
your workers. That is fine for a `ClusterIP` Service on a private network, and not
acceptable for anything reachable more widely.

Before exposing the frontend beyond your cluster, put authentication in front of it:
replace the `allow: {}` entries in `templates/frontend-config.yaml` with Buildbarn's
`jwtAuthorizer` or `tlsClientCertificateAuthorizer`, or authenticate at an ingress
or service mesh. The frontend is the only component with a client-facing surface.

The license token stays in the licensed worker pods: it lives in a Secret, reaches the
`bb-worker` container as an environment variable, and is placed into MATLAB actions'
environments only — after the action's `Command` has been hashed, so it never enters the
build graph, an action key, a cache entry or an image layer. [Safe by
default](../../docs/credentials.md#what-ships-is-safe).

**Do not forward `MLM_LICENSE_TOKEN` from a client against this farm**, in either spelling.
Bazel resolves it client-side and writes it into this cluster's cache verbatim, and a
client-supplied value overrides the injected one, so a stale local token reddens tests
against a correctly licensed worker. See [Never forward the token once a cache is
involved](../../docs/credentials.md#never-forward-the-token-once-a-cache-is-involved).

## Troubleshooting

| Symptom | Fix |
|---|---|
| Every action queues forever; scheduler logs `No workers exist for … platform {…}` | An image reference disagrees. Compare the platform in that message against `MATLAB_CONTAINER_IMAGE` / `GENERIC_CONTAINER_IMAGE` character for character, including the `docker://` prefix. `OSFamily` must precede `container-image`; anything that *adds* a property (target `exec_properties`, `--remote_default_exec_properties`) also breaks the match. |
| Build fails instantly with `FAILED_PRECONDITION` on an idle farm | The pool serving that platform is missing from `workers`. Add it back. |
| Worker containers all Running, no action executes; worker logs `Failed to clean directory "/tmp": operation not permitted` | Each slot needs its own `/tmp` emptyDir mounted over the image's. |
| Worker pods stick at `ImagePullBackOff` / `ErrImagePull` | The pull Secret carries no usable credential, or names a different registry than `images` does. `kubectl -n buildbarn describe pod <pod>` says which. Step 3 — and note that a Secret built from a `credsStore` Docker config looks valid while authenticating nothing. |
| Worker pods crash-loop with `undefined external variable: MLM_LICENSE_TOKEN` | The Secret named by `licenseSecret` is missing from this namespace or lacks that key. Step 4. |
| `Unable to find a license for MATLAB` (error `-1.2`) | The token is not reaching actions: either it is attached to a slot container instead of `worker`, or the stored token has a trailing newline. |
| `Unable to locate a personal folder for $documents/MATLAB` on every action | `HOME` is missing from the action environment; the pool's `actionEnv` is what sets it. |
| A configuration change appears to do nothing | Check the pods actually restarted. Resource requests, replicas and pull secrets are pod-spec fields Kubernetes rolls itself; cache sizes, timeouts and slot counts go through the ConfigMap hash. |
| `Error while uploading artifact with digest '<hash>/<size>'` | Either the blob exceeds one CAS block or the upload hit a deadline. `port-forward deploy/bb-storage 9980:9980` and check `grpc_code` in `/metrics`: `ResourceExhausted` is sizing, `DeadlineExceeded` is a timeout. |
| A remote C/C++ action cannot find `stdio.h`, or reports `absolute path inclusion(s) found in rule` | The compile went to the MATLAB image (check platform order), or the generic image's compiler does not match the client's — pin the image's major with `--repo_env=CC=/usr/bin/gcc-13`. |
| Worker pods stay Pending | Expected for a scaled-to-zero pool. Otherwise `kubectl describe pod` and check the node-pool label and taint toleration. |
| The fleet never changes size | Check, in order: Prometheus is scraping the scheduler; `kubectl -n buildbarn get cm bb-autoscaler-config -o yaml` names the deployments you have; the worker containers declare resource requests. |
| An upgrade is blocked by a PodDisruptionBudget | `helm upgrade … --set podDisruptionBudgets.enabled=false`, upgrade, then restore. |
| `No matching toolchains found for types: @@bazel_tools//tools/cpp:toolchain_type`, with `0 processes` | The Bazel client is on native Windows. Analysis needs a C/C++ toolchain for the Linux execution platform and a Windows host has none, so nothing reaches the farm. Run Bazel from Linux or WSL; see [Before you start](#before-you-start). |
| A test exits 127 and its `test.log` says `/usr/bin/env: 'bash': No such file or directory` | Also a native Windows client — this one does reach the farm, so it looks like a worker image with no shell. Run Bazel from Linux or WSL. |

Deleting the storage pod empties the cache and deleting the scheduler pod drops the
queue; both cost a cold build, not correctness.

## Notes for Azure Kubernetes Service (AKS)

Nothing above is specific to Azure&reg;. These are the AKS spellings for the cluster setup
the chart assumes.

**Worker node pool, labelled and tainted at creation** so it also covers nodes the
autoscaler adds later:

```bash
az aks nodepool add \
  --resource-group <rg> --cluster-name <cluster> --name workers \
  --node-vm-size Standard_D4s_v5 \
  --labels rules-matlab.io/pool=workers \
  --node-taints rules-matlab.io/pool=workers:NoSchedule \
  --enable-cluster-autoscaler --min-count 0 --max-count 8
```

To change the bounds later — `--enable-cluster-autoscaler` fails on a pool that
already has it:

```bash
az aks nodepool update \
  --resource-group <rg> --cluster-name <cluster> --name workers \
  --update-cluster-autoscaler --min-count 0 --max-count 16
```

**Worker pods must consent to eviction on AKS.** The cluster autoscaler runs with
`--skip-nodes-with-local-storage=true` and every worker pod mounts emptyDir volumes, so
without the `cluster-autoscaler.kubernetes.io/safe-to-evict: "true"` annotation the worker
Deployments carry, a node that has ever run a worker never scales back down. Leave
`bb-storage` unannotated.

**Holding nodes between builds.** Raise both clocks — they run concurrently, so the floor is
the longer of the two:

```bash
az aks update \
  --resource-group <rg> --name <cluster> \
  --cluster-autoscaler-profile scale-down-delay-after-add=30m,scale-down-unneeded-time=30m
```

`scale-down-delay-after-add` (default 10m) blocks all scale-down for that long after any node
is added anywhere in the cluster, timed from the *last* add.
`scale-down-unneeded-time` (default 10m) is per-node: the node must sit below
`scale-down-utilization-threshold` (0.5) continuously for that long. The second is the one
that reclaims a node between builds.

Rules for this profile:

* Keys are kebab-case here but come back camelCase from
  `az aks show --query autoScalerProfile`; the camelCase spelling is rejected.
* Several at once are comma-separated, not space-separated.
* It is cluster-wide — no per-node-pool form, so it applies to your system pool too.
* Pass every key you have customized in one call, and read the profile back afterwards.

This holds nodes, not pods. `bb-autoscaler` has no equivalent delay, so keep worker pods warm
with that pool's `autoscaling.minReplicas`.

**ACR without a pull Secret.** Attaching the registry grants the kubelet's managed
identity `AcrPull`, after which `imagePullSecret` may name a Secret you never
create:

```bash
az aks update --resource-group <rg> --name <cluster> --attach-acr <acr-name>
```

This needs `Owner` or `User Access Administrator` on the ACR; without it, use the
pull Secret in step 3.

**Exposing the frontend.** Application Gateway ingress does not proxy gRPC — use a
Service, or an ingress controller that does (NGINX&reg;, Envoy):

```yaml
frontend:
  service:
    type: LoadBalancer
    annotations:
      service.beta.kubernetes.io/azure-load-balancer-internal: "true"
```

**Node sizing.** `Standard_D4s_v5` (4 vCPU, 16 GiB, ~11.5 GiB allocatable) fits
three one-slot MATLAB worker pods. Check allocatable rather than advertised memory
for other SKUs:

```bash
kubectl get nodes -l rules-matlab.io/pool=workers \
  -o custom-columns=NAME:.metadata.name,ALLOCATABLE:.status.allocatable.memory
```

**Ephemeral OS disks.** Worker pods put caches and build directories on node
ephemeral storage, so give the worker pool a SKU with a local temp disk and
`--node-osdisk-type Ephemeral`.

<!-- Copyright 2026 The MathWorks, Inc. -->
