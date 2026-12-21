# MATLAB toolchains

`rules_matlab` registers MATLAB&reg; as a Bazel&trade; toolchain. Rules request
`@rules_matlab//matlab:toolchain_type`, and Bazel's platform resolution supplies a
registered `matlab_toolchain` — the same mechanism Bazel uses to locate a C++ or Python&reg;
compiler.

## The `matlab` module extension

Configure a toolchain in `MODULE.bazel`:

```starlark
matlab = use_extension("@rules_matlab//matlab:extensions.bzl", "matlab")
matlab.toolchain(
    release = "R2026a",
)
use_repo(matlab, "matlab_toolchains")

register_toolchains("@matlab_toolchains//:all")
```

The container/RBE image is declared on the exec platform (see [Declaring an exec
platform](#declaring-an-exec-platform)), never here.

| Attribute | Description |
|---|---|
| `release` | MATLAB release, e.g. `R2026a`. Required. Any release string is accepted — releases are open-ended. |
| `local_docker_image` | Per-release local-docker dev image (digest-pinned). Committed team default for the launcher's `docker run`; overridden by `--repo_env=MATLAB_LOCAL_DOCKER_IMAGE`, and ignored on the container/RBE path. |

Everything that varies by *machine* is a `--repo_env` flag — see [Machine-local
configuration](#machine-local-configuration).

This tag is a subset of the underlying [`matlab_toolchain` rule](rules.md#matlab_toolchain).
The generated `@matlab_toolchains` hub wires both launchers, and each rule picks the one its
own exec platform can run; with no `launch_cmd`, the launcher runs `matlab-batch` from the
in-image `PATH`. Reach the rest — a single-platform toolchain, extra runtime `tools` — by
instantiating `matlab_toolchain` directly.

Only the **root module** may configure toolchains; a `matlab.toolchain` call in a transitive
dependency is an error.

### Machine-local configuration

Set via `--repo_env`, typically in a gitignored `user.bazelrc`. The license token's value
never enters an action key. The launch command and the local-docker values do: they are
baked into the toolchain and reach every MATLAB action, so a different value is a different
key. The container image overrides do the same through the platform's exec properties.

| `--repo_env` flag | Purpose |
|---|---|
| `MATLAB_LAUNCH_CMD=<path>` | The command the launcher runs (default `matlab-batch`). Use an **absolute** `matlab-batch`/`matlab` for **host execution**, where a build action's stripped `PATH` cannot resolve a bare name. Read at load time and baked into the toolchain, so it reaches every rule — including `simulink_codegen`, whose hermetic action has a fixed environment. See [The launch command](#the-launch-command). |
| `MATLAB_BUILD_ID=<label>` | An optional label for the installation, such as `R2026a_u2`. Nothing reads it; it is added to the environment of every MATLAB build action and baked into each test wrapper, so changing it re-runs them. Use it when an installation is updated in place and the release and launch command stay the same. Letters, digits and `. _ + -` only. Wins over `matlab.toolchain(build_id = …)`. See [Declared, not installed](when-matlab-runs.md#declared-not-installed). |

The local-docker trio — the latter three are meaningful **only** with the first set:

| `--repo_env` flag | Purpose |
|---|---|
| `MATLAB_LOCAL_DOCKER=1` | Opt into **local-docker dev mode**: the launcher shells out to `docker run` instead of running the action in-image. Omit on remote execution. |
| `MATLAB_LOCAL_DOCKER_IMAGE=<digest>` | Per-machine local-docker image (digest-pinned `…@sha256:…` or a local `sha256:…` id). Wins over every release's `local_docker_image`; the one place an un-pushed local image id can live. |
| `MATLAB_LOCAL_DOCKER_ENV_FILE=<path>` | Absolute host path to a Docker&reg; `--env-file` carrying `MLM_LICENSE_TOKEN`. The token *value* never enters the build graph — only this path does. |
| `MATLAB_LOCAL_DOCKER_LICENSE_FILE=<src>` | A license **source** surfaced to the container as `MLM_LICENSE_FILE`: a network license manager `port@host` (passed as-is, no mount) or a host path to a license file (bind-mounted read-only under `/opt/matlab/licenses`). A batch token takes precedence when both are set. |
| `MATLAB_LOCAL_DOCKER_SANDBOX=1` | Leave local-docker MATLAB actions **sandboxable** instead of tagging them `no-sandbox`. Set this wherever the Docker daemon shares a kernel with Bazel (a local `dockerd` on Linux&reg; or in WSL); leave it unset for a daemon over TCP or Docker Desktop outside a shared folder. See [Local-docker and sandboxing](#local-docker-and-sandboxing). |
| `MATLAB_LOCAL_DOCKER_DYNAMIC_USER=1` | Synthesize a temp `passwd`/`group` for the runtime uid/gid and mount it over `/var/lib/extrausers`. `dynamicUser` images only. |

Setting any of these without `MATLAB_LOCAL_DOCKER=1` fails loudly.

The container image:

| `--repo_env` flag | Purpose |
|---|---|
| `MATLAB_CONTAINER_IMAGE=<digest>` | Substitutes the image a `matlab_exec_platform(image = …)` declares, so a shared platform can be pointed at your own registry without editing it. Digest-pinned; a tag is rejected. **Replaces** a declared image and never **adds** one, so a platform that omits `image` stays a non-container platform. Mutually exclusive with `MATLAB_LOCAL_DOCKER`. |
| `GENERIC_CONTAINER_IMAGE=<digest>` | The same, for a `generic_exec_platform(image = …)`. |

- **The digest must match what your workers advertise, byte for byte.** An executor treats
  `container-image` as an opaque string. A mismatch does not warn — the scheduler reports
  that no worker matches the platform.
- **`MATLAB_CONTAINER_IMAGE` with `MATLAB_LOCAL_DOCKER` fails.** A `--config` cannot clear a
  `--repo_env`, so an unconditional `common --config=<a local-docker config>` in a
  `user.bazelrc` applies to a remote build too, where local-docker actions are tagged
  `no-remote-exec` and never dispatch.

#### Licensing a local-docker container

The launcher wires MATLAB's license from one of three sources, in precedence order (the
container needs outbound network for a batch token or a remote license server):

1. **Batch token** — `MLM_LICENSE_TOKEN` in the env-file
   (`MATLAB_LOCAL_DOCKER_ENV_FILE`) or the run/test env. Forwarded by reference
   (`-e MLM_LICENSE_TOKEN`), so the value never lands on the `docker run` command line.
2. **Network license manager** — `MATLAB_LOCAL_DOCKER_LICENSE_FILE=port@host`, or a bare
   `MLM_LICENSE_FILE=port@host` in the env-file / run env. Passed as `MLM_LICENSE_FILE`;
   no mount.
3. **License file** — `MATLAB_LOCAL_DOCKER_LICENSE_FILE=/abs/path/to/license.lic`.
   Bind-mounted read-only at `/opt/matlab/licenses/<basename>`.

**Configure one source.** If both a token and a license file/server reach the action's
environment the token wins and the launcher warns which source it ignored, and an
`MLM_LICENSE_FILE` there wins over `MATLAB_LOCAL_DOCKER_LICENSE_FILE`. Both rules apply only
to values the launcher can see — the ambient environment and `--test_env`/`--run_env`. The
**env-file is read by Docker, not by the launcher**, so pairing it with
`MATLAB_LOCAL_DOCKER_LICENSE_FILE` gives no warning and leaves the `--repo_env` value in
effect.

### Multiple releases

Call `matlab.toolchain(...)` once per release (each release at most once). Every call
produces its own registered, version-gated toolchain:

```starlark
matlab.toolchain(
    release = "R2025a",
)
matlab.toolchain(
    release = "R2026a",
)
use_repo(matlab, "matlab_toolchains")
register_toolchains("@matlab_toolchains//:all")
```

Declare one exec platform per release, each with its own digest-pinned image:

```starlark
# BUILD.bazel
load("@matlab_toolchains//:platforms.bzl", "matlab_exec_platform")

matlab_exec_platform(
    name = "matlab_2025a",
    release = "R2025a",
    image = "docker.io/mathworks/matlab@sha256:<r2025a-digest>",
)
matlab_exec_platform(
    name = "matlab_2026a",
    release = "R2026a",
    image = "docker.io/mathworks/matlab@sha256:<r2026a-digest>",
)
```

#### Per-invocation

Select one platform for the whole build:

```bash
bazel build //... \
  --extra_execution_platforms=//:matlab_2025a --host_platform=//:matlab_2025a
```

#### Per-target

For one build to span releases, pin targets with `exec_compatible_with`, naming the
generated release constraint:

```starlark
matlab_run(
    name = "hello",
    statement = "disp(version)",
    exec_compatible_with = ["@matlab_toolchains//constraints:r2026a"],
)
```

| | One platform available | Several platforms available |
|---|---|---|
| **Unpinned** | Resolves to that one release. | Resolves against the **first** platform in `--extra_execution_platforms` order. |
| **Pinned** | Same release (redundant but harmless). | Always the release you named, regardless of platform order. |

> With a single release, do not pin. Once a build has more than one release platform in
> play, pin **every** MATLAB target. The constraint labels are
> `@matlab_toolchains//constraints:<release>` (lowercase, no spaces, e.g. `r2026a`).

`exec_compatible_with` is a common attribute, so pinning works on every rule in this module.
On `simulink_codegen` it pins the target that runs MATLAB; a target that later compiles the
generated code resolves its own platform.

```starlark
load("@rules_matlab//matlab:defs.bzl", "matlab_run")

matlab_run(
    name = "legacy_check",
    statement = "run_legacy_suite",
    exec_compatible_with = ["@matlab_toolchains//constraints:r2025a"],
)

matlab_run(
    name = "new_check",
    statement = "run_new_suite",
    exec_compatible_with = ["@matlab_toolchains//constraints:r2026a"],
)
```

```bash
bazel build //:legacy_check //:new_check \
  --extra_execution_platforms=//:matlab_2025a,//:matlab_2026a \
  --host_platform=//:matlab_2026a
# → legacy_check on R2025a, new_check on R2026a
```

## Version gating

Releases are **open-ended** — there is no allow-list. The `matlab_version`
`constraint_setting` lives in `@rules_matlab//matlab/constraints`; the per-release
`constraint_value`s are minted in the generated `@matlab_toolchains` repo from the releases
you configure. Each toolchain's `exec_compatible_with` names its release constraint, so it
resolves **only** against an exec platform declaring that release.

A constraint can come only from a platform's `constraint_values`, never from
`exec_properties`. **Running MATLAB actions therefore requires a named exec platform.**

## Declaring an exec platform

Use the helpers the extension generates into the hub repo. `matlab_exec_platform` stamps the
release constraint and, when an image is given, the `container-image` exec property, and
validates `release` against the set you configured:

```starlark
load("@matlab_toolchains//:platforms.bzl", "matlab_exec_platform")

# Container / remote-execution platform.
matlab_exec_platform(
    name = "matlab_container_platform",
    release = "R2026a",
    image = "docker.io/mathworks/matlab@sha256:<digest>",
)

# Local-docker dev platform: no image (the launcher shells to `docker run`).
matlab_exec_platform(
    name = "matlab_local_platform",
    release = "R2026a",
)
```

Select a platform per environment:

```
# Local-docker dev:
common --repo_env=MATLAB_LOCAL_DOCKER=1
common --extra_execution_platforms=//:matlab_local_platform
common --host_platform=//:matlab_local_platform
```

If the platform file is shared across sites, treat its `image` as an example of the required
shape and supply the real one with `--repo_env=MATLAB_CONTAINER_IMAGE`.

### Remote execution needs two exec platforms

MATLAB actions and C/C++ actions need different images: one with MATLAB installed, one with
a C library, its headers and its startup objects. Bazel resolves an execution platform **per
target**, so a `simulink_codegen` target resolves the MATLAB platform and a target compiling
its output resolves the generic one, with nothing extra to configure.
[`simulink_codegen_files`](rules.md#simulink_codegen_files) requires neither toolchain and
resolves the generic platform along with the compile.
A [`simulink_build`](rules.md#simulink_build) target resolves the MATLAB platform, so the C
compiler it needs belongs in the **MATLAB** image; the generic platform does not serve it.

Declare the second platform with `generic_exec_platform`. It takes no `release`, and that
absence is what keeps MATLAB actions off it:

```starlark
load("@matlab_toolchains//:platforms.bzl", "generic_exec_platform")

generic_exec_platform(
    name = "generic_container_platform",
    image = "docker.io/library/ubuntu@sha256:<digest>",
)
```

**Register the generic platform first — the order is load-bearing:**

```
build:remote --extra_execution_platforms=//:generic_container_platform,//:matlab_container_platform
build:remote --host_platform=//:generic_container_platform
# ...and the images those workers run, per site (leave the platforms alone):
common --repo_env=MATLAB_CONTAINER_IMAGE=<registry>/<repo>@sha256:<digest>
common --repo_env=GENERIC_CONTAINER_IMAGE=<registry>/<repo>@sha256:<digest>
```

Bazel takes the **first** compatible platform, and a C/C++ target is compatible with both.
Swap the two entries and every C/C++ action is dispatched to the MATLAB image, surfacing as
a missing `stdio.h`. `--host_platform` is the generic one because it backs the actions that
depend on no MATLAB toolchain.

For the executor side — a worker pool per image, and manifests to run both on Kubernetes&reg; —
see [`tools/k8s-buildbarn/`](../tools/k8s-buildbarn/README.md).

#### What the generic image must contain

It depends on where your compiler comes from.

**An auto-detected host toolchain** (the default when no C++ toolchain is registered) is
generated by probing **the client** and names the compiler, linker and system headers by
**absolute path**, staging nothing into the action. The image must carry a complete toolchain
at those exact paths, including version-numbered directories like `/usr/include/c++/13`. Read
the paths rather than guessing:

```bash
OB=$(bazel info output_base)
cat "$OB/external/rules_cc++cc_configure_extension+local_config_cc/builtin_include_directory_paths"
```

Two requirements fail only at **link** time: the generated link flags may name a specific
linker (`-fuse-ld=gold` needs `/usr/bin/ld.gold`, from binutils rather than gcc), and the
default link libraries include `-lstdc++`, required even for a C-only `cc_binary`.

Mismatched include directories fail as:

```
absolute path inclusion(s) found in rule '//pkg:bin':
  '/usr/lib/gcc/x86_64-linux-gnu/13/include/stddef.h'
```

**When a client's default gcc is a different major version** from the image's — Debian&reg; 13
defaults to gcc 14, the shipped images are Ubuntu&reg; 24.04 at gcc 13 — install the image's version
next to the default (`gcc-13` and `g++-13`; without `g++-13` the C++ include directories
cannot be read) and point detection at it from the remote config:

```
common:remote --repo_env=CC=/usr/bin/gcc-13
```

`CC` is an input of the detection, so changing it regenerates the toolchain with no cache to
clear. The toolchain then names `/usr/bin/gcc-13`, which the Ubuntu images carry too.

The linker is detected on the client as well, and `lld` is preferred over `gold`: a client with
`ld.lld` installed generates `-fuse-ld=lld`, and an image without it fails the link with
`collect2: fatal error: cannot find 'ld'`. Check both choices in the generated toolchain:

```bash
grep -E '"gcc":|fuse-ld' "$OB/external/rules_cc++cc_configure_extension+local_config_cc/BUILD"
```

**A hermetic toolchain** (a pinned clang from `toolchains_llvm`, say) reaches the worker as
action inputs, so the image needs the C library, headers and startup objects it resolves
against, and no compiler of its own. It does need the toolchain **binaries'** own runtime
dependencies: a pinned LLVM&reg;'s `ld.lld` links against `libxml2`, and without it the compile
succeeds and the link fails with

```
ld.lld: error while loading shared libraries: libxml2.so.2: cannot open shared object file
clang: error: unable to execute command: No such file or directory
```

Run `ldd` over the toolchain's `bin/` inside that image to find the full set, and re-check when
you bump the pin. Binaries a build action never invokes can be left unsatisfied.

### What `container-image` means to your executor

Both platform helpers emit `container-image` as an exec property and both require a digest;
a tag is rejected. What an executor does with it differs:

- A **routing** executor treats it as a label for worker pools already running that image.
  The digest must match what your workers advertise. One that matches nothing does not fail
  the build — the action queues.
- A **pulling** executor fetches the named image per action. The digest must be resolvable
  from a registry the workers can reach.

### Remote execution is driven from a Linux client

Remote execution targets Linux workers, so **run the build from a Linux host (WSL counts) or
from CI.** A native Windows&reg; host builds locally instead — `win_host` or `win_docker` — where
every rule works. Two failures otherwise.

**Any C++ target fails during analysis**, before any executor is contacted:

```
ERROR: While resolving toolchains for target //pkg:some_cc_target:
  No matching toolchains found for types:
    @@bazel_tools//tools/cpp:toolchain_type
```

A host toolchain generated on Windows carries `windows`/`x86_64` constraints that no Linux exec
platform can satisfy. It does not reach `simulink_codegen`, which requests no C++ toolchain.

**Tests fail a second way** — a remote test action driven from a Windows client exits 127
with

```
/usr/bin/env: 'bash': No such file or directory
```

The same test passes from a Linux client against the same farm. A remote build with no C++
target and no test does succeed from Windows, so one green build is not clearance.

Before blaming the cluster: a remote config does not undo `repo_env`. An unconditional
`common --config=<a *_docker config>` in `user.bazelrc` leaves the build in local-docker
mode, whose MATLAB actions are tagged `no-remote-exec`, so nothing dispatches. Clear
`MATLAB_LOCAL_DOCKER*` for remote builds.

## Providing MATLAB

Three ways, differing only in *where the action runs* and *where MATLAB comes from*. The
rules, launcher and licensing contract are identical across all three.

| | **Host execution** | **Local-docker** | **Remote execution** |
|---|---|---|---|
| **Scenario** | MATLAB installed natively — no Docker. | Docker but no in-image MATLAB (dev **or** CI); MATLAB runs in a pinned image via `docker run`. | A remote-execution cluster; each action runs inside the image on a worker. |
| **Where MATLAB runs** | Directly on the host. | In a local container, spawned by the launcher. | In the container, on the worker. |
| **Where the image comes from** | — | `--repo_env=MATLAB_LOCAL_DOCKER_IMAGE` or committed `matlab.toolchain(local_docker_image = …)`. | Each exec platform's `container-image`, substitutable with `--repo_env=MATLAB_CONTAINER_IMAGE` / `GENERIC_CONTAINER_IMAGE`. |
| **Where the products come from** | Your install — nothing here provisions it ([Products on a native Windows host](#products-on-a-native-windows-host)). | The image's `MATLAB_PRODUCT_LIST`. | Same as local-docker. |
| **Exec platform** | `//:matlab_local_platform` (Linux/WSL) or `//:matlab_local_windows_platform`. | Same as host. | `//:matlab_container_platform`, plus `//:generic_container_platform` **listed first** ([why](#remote-execution-needs-two-exec-platforms)). |
| **Run the build from** | Linux, WSL, or native Windows. | Linux, WSL, or native Windows — wherever the Docker daemon is. | Linux, WSL, or CI. **Not native Windows** ([why](#remote-execution-is-driven-from-a-linux-client)). |
| **`MATLAB_LOCAL_DOCKER`** | unset | `=1` | unset |
| **Licensing** | An **installed license** (`license.lic` / network manager). For `matlab_run`/tests a token forwards on `--test_env` / `--run_env`, but the hermetic build actions cannot read `--action_env`. | **Token:** `matlab_run`/tests accept a name-only token; the hermetic build actions read it from the `--env-file`. **Or:** a license server / file via `MATLAB_LOCAL_DOCKER_LICENSE_FILE` → `MLM_LICENSE_FILE`. | Injected worker-side by a secret store, where in-image `matlab-batch` reads it directly. |
| **Config lives in** | `user.bazelrc` | `user.bazelrc` | committed `.bazelrc` under `build:remote` |

In every mode a **named, release-bearing exec platform is required** (see [Version
gating](#version-gating)).

In all three modes the token's value stays out of the build graph, every action key and every
cache entry ([how](credentials.md#what-ships-is-safe)). The one thing that changes that is
forwarding the token yourself while a cache or remote executor is in play
([why](credentials.md#never-forward-the-token-once-a-cache-is-involved)).

### Configuring each mode

> **`.bazelrc` vs `user.bazelrc`.** Put per-machine and secret-referencing config in
> **`user.bazelrc`** (gitignored, pulled in via `try-import`): absolute
> `MATLAB_LAUNCH_CMD` paths, the `--repo_env=MATLAB_LOCAL_DOCKER*` flags, and the token
> forward on the host / local-docker developer path. Put settings true for everyone in the
> committed **`.bazelrc`**: the `build:remote` cluster wiring.

> **Named configs.** `examples/user.example.bazelrc` ships the per-machine modes as named
> configs — **`linux_host_sandbox`**, **`linux_docker_sandbox`**, **`win_host`**,
> **`win_docker`** — each with the `common:<name>` prefix, so all four coexist in one file
> and stay inert until selected with `--config=<name>`. Add `common --config=<name>` to make
> one the default. The names encode two properties: **`host` vs `docker`** is where MATLAB
> comes from, and a **`_sandbox` suffix** means Bazel actions are sandboxed.

#### What each config gives you

Both cache columns describe the **MATLAB actions** specifically.

| Config | Where MATLAB runs | Sandboxed | Disk cache | Remote cache |
|---|---|---|---|---|
| `linux_host_sandbox` | Host (native install) | ✅ Yes | ✅ Yes | ✅ Yes |
| `win_host` | Host (native install) | ❌ Unavailable on Windows | ✅ Yes | ✅ Yes |
| `linux_docker_sandbox` | In a sibling container | ✅ Yes, opt-in | ✅ Yes | ✅ Yes |
| `win_docker` | In a sibling container | ❌ Unavailable on Windows | ✅ Yes | ✅ Yes |

- **Sandboxed** means an undeclared input is *missing* rather than silently found on the host.
- **Unavailable on Windows**: no sandbox strategy is registered there. Requesting one fails
  with `'sandboxed' was requested … no strategy with that identifier was registered`.
- **Opt-in** for `linux_docker_sandbox`: local-docker actions are tagged `no-sandbox` by
  default, and `--repo_env=MATLAB_LOCAL_DOCKER_SANDBOX=1` drops the tag. Requires a Docker
  daemon that shares Bazel's kernel — see
  [Local-docker and sandboxing](#local-docker-and-sandboxing).
- **Remote execution is unavailable on every local-docker config**: those actions are tagged
  `no-remote-exec`. Caching is unaffected.
- On an unsandboxed lane, add `--noremote_upload_local_results` to read a shared cache without
  publishing to it — see [Sharing a cache from a lane that does not
  enforce](#sharing-a-cache-from-a-lane-that-does-not-enforce).
- The tags are per-action, so a `*_docker` build still connects to a cache server and serves
  every non-MATLAB action from it.
- **Cache entries are keyed by the image digest**, so an entry produced under one image is
  never served to a build using another. A **cross-machine** hit needs more — see
  [A shared remote cache needs agreeing
  paths](#a-shared-remote-cache-needs-agreeing-paths).

`linux_host_sandbox` and `linux_docker_sandbox` both catch under-declared inputs. The docker
lane needs no MATLAB installed, pins MATLAB by image digest in the action key, and blocks
absolute-path escapes out of the input root. Both `win_*` configs give up sandboxing, which is
what makes a Linux lane the one to reproduce on.

Remote execution is a fifth mode, configured in the committed `.bazelrc`
[as shown above](#providing-matlab). It is **not** sandboxed — Bazel's sandbox is a *local*
strategy, and `--spawn_strategy=sandboxed` does not apply to a remotely dispatched action. A
remote worker supplies a fresh working directory containing exactly the declared inputs, so an
under-declared `srcs`/`data` fails there too. Every action also gets a `mktemp` working
directory with its own `MATLAB_PREFDIR`, `TMPDIR` and `MATLAB_LOG_DIR`, so concurrent MATLABs
on one worker cannot collide on MATLAB's single-instance locks.

#### Cache commands

Run from `examples/`. A disk cache directory is created on first use:

```bash
# Disk cache. Works on all four configs.
bazel build //... --disk_cache=<abs-path>/bzlcache

# Remote cache. Also all four configs, but needs a server (see below).
bazel build //... --remote_cache=grpc://localhost:9093

# Both. Bazel checks the disk cache first, then the remote one.
bazel build //... --disk_cache=<abs-path>/bzlcache --remote_cache=grpc://localhost:9093
```

To stop retyping the flag, add it to `user.bazelrc`:

```
build --disk_cache=<abs-path>/bzlcache
```

On Windows either case of drive letter works (`d:/` or `D:/`), but a Git&trade; Bash path
(`/d/tmp/...`) is rejected — Bazel wants a native path.

For a **remote** cache you need a server. One container is enough:

```bash
docker volume create bazel_rc_data
MSYS_NO_PATHCONV=1 docker run -d \
  --name bazel-remote-cache --restart unless-stopped \
  -v bazel_rc_data:/data \
  -p 9092:8080 -p 9093:9092 \
  buchgr/bazel-remote-cache:latest \
    --dir /data --max_size 20 \
    --http_address 0.0.0.0:8080 --grpc_address 0.0.0.0:9092

curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9092/status   # 200 = alive
```

Bazel talks to **9093** (gRPC&reg;); 9092 is an HTTP status endpoint for humans. `--dir` and
`--max_size` (GiB) are both mandatory. On Git Bash, `MSYS_NO_PATHCONV=1` is required —
without it MSYS rewrites `/data` and `0.0.0.0:8080` into Windows paths and the container
fails to start. Use a **named volume** rather than a bind mount: on Docker Desktop a bind
mount is far slower for the small-file writes a cache is made of.

Tear down with `docker rm -f bazel-remote-cache`; add `docker volume rm bazel_rc_data` to
discard the cached blobs.

#### What a cache hit restores

A `--disk_cache` directory holds the generated files themselves, in two subdirectories:

```
<disk_cache>/
  ac/    the Action Cache — one small manifest per action
  cas/   Content-Addressable Storage — the output BYTES, one file per blob,
         named by its own SHA-256
```

The `ac/` manifest lists each declared output against the digests that make it up — for
`simulink_codegen`, the captured tree, the build facts as JSON, and the same as Starlark.
Every declared output is covered, including zero-byte ones (`e3b0c442…`).

A *remote* cache uses the same action cache and CAS protocol over a different transport and
restores the same outputs byte for byte. Its blobs are usually compressed at rest (bazel-remote
defaults to zstd), so you cannot read generated C off the server's disk, and its trees are
sharded (`ac.v2/`, `cas.v2/`, each fanned into 256 hex subdirectories) with no index file.

**One cache can serve every config.** The `MATLAB_*` environment is part of every action key,
so the same target keys differently under `win_docker` than under `win_host` and they cannot
collide.

Three traps:

- **A repeat build needs no cache flag at all** — Bazel's own action cache in the output base
  answers first. A cache flag only changes what happens after a `bazel clean`, in a fresh
  output base, or on another machine.
- **`Build duration: …` in the log is not proof MATLAB ran.** It appears identically on a
  cache hit. Use `--execution_log_json_file` and read the `runner` field.
- **On Windows, `--execution_log_json_file` needs a native path.** A Git Bash path fails
  before the build starts with `expected an absolute Windows path`; write `D:/tmp/log.json`,
  not `/d/tmp/log.json`.

#### A shared remote cache needs agreeing paths

On a local-docker config, two of the toolchain settings in every MATLAB action's environment
are **absolute host paths**: `MATLAB_LOCAL_DOCKER_ENV_FILE` and
`MATLAB_LOCAL_DOCKER_LICENSE_FILE`. They are part of the action key, so
`D:/repos/rules_matlab/examples/.env.local` and `/mnt/d/repos/rules_matlab/examples/.env.local`
key differently for an action that produces identical output.

| Sharing a cache between | Hits? |
|---|---|
| One developer, across output bases / worktrees / a `bazel clean` | Yes |
| A CI fleet whose agents use the same checkout and env-file paths | Yes |
| Two developers with different checkout paths | No — both read and write, never collide |
| A Windows and a Linux client | No |

To make the keys agree: put the checkout and the env-file at the same path on every machine,
and **push the image** rather than building it locally. A pulled image's local ID is the
registry's config-blob digest and is identical everywhere; only a locally built, never-pushed
image has a machine-unique ID.

For a fleet that cannot agree on paths, use remote execution — the paths there come from the
worker.

#### Sharing a cache from a lane that does not enforce

An unsandboxed action may have read a file nobody declared, and the cache entry it publishes
carries that omission silently. Populate a shared cache only from a lane that enforces declared
inputs.

Lanes that do not enforce: both `win_*` configs, `linux_docker_sandbox` without
`MATLAB_LOCAL_DOCKER_SANDBOX=1`, and any command using the `--strategy=MatlabBuild=local`
escape hatch. On those, read the cache without writing to it:

```
build --remote_cache=grpc://cache.example.com:9092
build --noremote_upload_local_results
```

#### Host execution

MATLAB installed natively, no Docker. Point the launch command at the absolute
`matlab-batch`/`matlab` via **`--repo_env`**, so it reaches `simulink_codegen`'s hermetic
action too:

```
# user.bazelrc — select with: bazel <cmd> //... --config=linux_host_sandbox
common:linux_host_sandbox --extra_execution_platforms=//:matlab_local_platform
common:linux_host_sandbox --host_platform=//:matlab_local_platform
# This install has no standalone matlab-batch, so point at matlab (the launcher
# adds -batch):
common:linux_host_sandbox --repo_env=MATLAB_LAUNCH_CMD=/opt/matlab/R2026a/bin/matlab
# Fail loudly if sandboxing is unavailable:
build:linux_host_sandbox --spawn_strategy=sandboxed
```

On a native Windows host use the `win_host` config instead:
`//:matlab_local_windows_platform` and a `matlab.exe` launch command, with no
`--spawn_strategy` line — see [Native Windows](#native-windows). The install that command
starts must carry the products your targets invoke ([Products on a native Windows
host](#products-on-a-native-windows-host)).

Licensing here is simplest with an **installed license** (a `license.lic` in the MATLAB root,
or a network license manager): MATLAB activates itself and no token is needed, which
sidesteps the hermetic action not reading `--action_env`.

#### Local-docker

Opt in with `MATLAB_LOCAL_DOCKER=1` and supply a digest-pinned image:

```
# user.bazelrc — select with: bazel <cmd> //... --config=linux_docker_sandbox
common:linux_docker_sandbox --repo_env=MATLAB_LOCAL_DOCKER=1
common:linux_docker_sandbox --repo_env=MATLAB_LOCAL_DOCKER_IMAGE=docker.io/mathworks/matlab@sha256:<digest>
# Linux/WSL host: //:matlab_local_platform. Native Windows: the win_docker config
# with //:matlab_local_windows_platform.
common:linux_docker_sandbox --extra_execution_platforms=//:matlab_local_platform
common:linux_docker_sandbox --host_platform=//:matlab_local_platform
# Enforce declared inputs. Safe because the daemon here is a local dockerd sharing
# Bazel's kernel.
common:linux_docker_sandbox --repo_env=MATLAB_LOCAL_DOCKER_SANDBOX=1
# License: an --env-file covers ALL rules, including simulink_codegen. Reference a
# gitignored file by absolute path:
common:linux_docker_sandbox --repo_env=MATLAB_LOCAL_DOCKER_ENV_FILE=/abs/path/to/.env.local
# For matlab_run and the test rules you may also forward a name-only token; this
# does NOT reach the hermetic build actions. Keep it scoped to the LOCAL configs:
# un-prefixed, these would also apply to --config=remote, where a name-only
# --test_env puts the literal token in the remote action's key.
test:linux_docker_sandbox --test_env=MLM_LICENSE_TOKEN
run:linux_docker_sandbox  --run_env=MLM_LICENSE_TOKEN
# Optional (dynamicUser image only): synthesize a real user for the runtime uid.
# common:linux_docker_sandbox --repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER=1
```

Instead of a batch token you can license the container from a **network license manager** or
a **license file**; both flow through `MLM_LICENSE_FILE`:

```
# Network license manager (port@host) — passed to the container as-is, no mount.
# Covers ALL rules, including simulink_codegen.
common --repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE=27000@licenseserver.example.com

# ...or a license FILE on the host — bind-mounted read-only under
# /opt/matlab/licenses/<basename>, with MLM_LICENSE_FILE pointed at it:
common --repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE=/abs/path/to/matlab.lic
```

You may also put a bare `MLM_LICENSE_FILE=port@host` in the `--env-file`, or forward it by
reference on `--test_env`/`--run_env`. Precedence is as
[above](#licensing-a-local-docker-container).

#### Remote execution

Two images — one with MATLAB, one that can compile C/C++ — both declared on exec platforms,
**not** in `user.bazelrc`. Do **not** set `MATLAB_LOCAL_DOCKER`:

```
# .bazelrc (committed). In your own repo the platforms are yours to edit, so declare
# the images in platforms.bzl and skip the two *_CONTAINER_IMAGE flags entirely.
#
# The GENERIC platform must come FIRST; see "Remote execution needs two exec
# platforms" above.
#
# Use `common:` for the platform flags, not `build:`. bazel test, bazel run, and the
# query commands all need the same exec platforms.
common:remote --extra_execution_platforms=//:generic_container_platform,//:matlab_container_platform
common:remote --host_platform=//:generic_container_platform
build:remote --remote_executor=grpc://<your-remote-executor>:8980
# Already the default, spelled out because a fallback runs the action locally and the
# build goes green:
build:remote --remote_local_fallback=false
# The token reaches MATLAB via the executor's SECRET STORE, which injects
# MLM_LICENSE_TOKEN into each action's environment out of band. That licenses build
# actions AND tests, so this config forwards nothing from the client.
```

The per-site half — endpoint, the two image digests, the launch command, and a clear of any
ambient local-docker mode — is the commented `remote` block in
`examples/user.example.bazelrc`; copy it into your `user.bazelrc` and fill it in. A
`common --config=…` line in `user.bazelrc` is unconditional, so comment it out before selecting
`--config=remote`; otherwise Bazel warns that `--extra_execution_platforms` "was expanded to
from both" and the last one wins.

`examples/user.example.bazelrc` also defines `remote_minikube`, for the local Minikube
deployment in `tools/minikube-buildbarn/`. Select one or the other, never both —
`--extra_execution_platforms` accumulates. It differs from `remote` in three ways: **one** exec
platform (the MATLAB one, used as `--host_platform` too, since that runner image carries a
compiler), MATLAB started through a wrapper the deploy script installs in the pod, and
`MATLAB_CONTAINER_IMAGE` set to a local image ID rather than a registry digest, since that
executor never pulls.

Both remote configs need a **Linux client**. The failure is at analysis, and it names the
platform rather than the client:

```
Unable to find a CC toolchain using toolchain resolution.
Target: @@rules_cc+//cc:current_cc_toolchain, Platform: @@//:matlab_container_platform
```

Deploying and port-forwarding the cluster can be driven from any host, including PowerShell&trade;.

> **Which `*_env` flag?** MATLAB runs in whichever *phase* a rule executes.
>
> | Flag | Populates env for | Rules that honor it |
> |---|---|---|
> | `--test_env` | **test** spawns | `matlab_test`, `simulink_test`, `simulink_modeladvisor_test` |
> | `--run_env` | `bazel run` | `matlab_run`, and `matlab_deps` — the two that start MATLAB under `bazel run` |
> | `--action_env` | build **actions** | *(see the hermetic-action exception below)* |
>
> Name-only forwarding (`--test_env=MLM_LICENSE_TOKEN`, no `=value`) is **not** by reference —
> Bazel resolves the value client-side either way. With `--disk_cache`, `--remote_cache`, or
> `--remote_executor` it writes the token into the cache in plaintext, and a client-supplied
> token also *overrides* the one a worker was provisioned with. Forward nothing on those
> configs: [Never forward the token once a cache is
> involved](credentials.md#never-forward-the-token-once-a-cache-is-involved).
>
> **The hermetic-action exception.** `simulink_codegen`, `simulink_build` and `matlab_build`
> run MATLAB in a hermetic build action (`use_default_shell_env = False`), so they do **not**
> read `--action_env` — their environment is a fixed set (`MATLAB_LAUNCH_CMD` + the
> local-docker vars). Get the token to them another way: an installed license (host
> execution), the `--env-file` (`MATLAB_LOCAL_DOCKER_ENV_FILE`) in local-docker, or the
> executor's secret store on remote execution.

### Building a known-good MATLAB image

`rules_matlab` does not ship or redistribute MATLAB. It expects an image with MATLAB
installed at a fixed path and `matlab-batch` on `PATH`. If you do not have one,
`tools/docker/` builds one for both the local-docker and container/RBE paths, installing
MATLAB via [MATLAB Package Manager
(`mpm`)](https://github.com/mathworks-ref-arch/matlab-dockerfile) plus `matlab-batch`, with a
product list covering codegen, Model Advisor / Simulink Check&trade;, Simulink Test&trade;, coverage and
requirements.

> **A `simulink_build` target additionally needs a C compiler in the image.** The images
> `tools/docker/` builds include `gcc`/`g++`. See [`simulink_build`](rules.md#simulink_build).

There are **three image variants**, differing only in how the in-container Linux user/group
identity is handled for an arbitrary runtime uid — `sharedHome` (the default), `dynamicUser`,
and `staticUser` — each with a Bash and a PowerShell build script. See
[`tools/docker/README.md`](../tools/docker/README.md).

```bash
# POSIX / WSL — the default (sharedHome) image, R2026a, full product list:
tools/docker/build-matlab-sharedHome-image.sh

# Pick a release or trim the product list to shrink the image:
MATLAB_RELEASE=R2025b tools/docker/build-matlab-sharedHome-image.sh
MATLAB_PRODUCT_LIST="MATLAB Simulink MATLAB_Coder Simulink_Coder Embedded_Coder" \
  tools/docker/build-matlab-sharedHome-image.sh
```

```powershell
# Native Windows PowerShell:
$env:MATLAB_RELEASE = 'R2026a'; tools\docker\build-matlab-sharedHome-image.ps1
```

**Pin by digest.** Both the exec-platform `image` and `local_docker_image` reject a floating
tag:

```bash
docker inspect --format='{{index .RepoDigests 0}}' matlab-toolchain:r2026a
# → matlab-toolchain@sha256:…  (use this in platforms.bzl / local_docker_image)
```

> **Image size.** A full MATLAB + Simulink&reg; product set produces an image **well over 40 GB**.
> Trim `MATLAB_PRODUCT_LIST` to the toolboxes your targets use, and prefer a shared registry
> so workers pull once.

### Where the local-docker image comes from

In local-docker mode the image is resolved per release from one of two places, in precedence
order:

1. `--repo_env=MATLAB_LOCAL_DOCKER_IMAGE` — a machine-local override in a gitignored
   `user.bazelrc`. The only place an un-pushed local image id (`sha256:…`) can go. A single
   value, applied to every release.
2. `matlab.toolchain(local_docker_image = "…@sha256:…")` — a committed, per-release team
   default (a pushed registry digest).

The container/RBE image is a separate concern: it lives on the exec platform, and
`local_docker_image` is ignored there.

### The launch command

The launcher resolves which executable to run from **`MATLAB_LAUNCH_CMD`** (default
`matlab-batch`). This is also what selects **host execution**: when
`MATLAB_LOCAL_DOCKER_IMAGE` is empty the launcher runs that command directly on the host — no
`docker run` — after isolating MATLAB's pref/tmp/log state under the action's own temp.

| Value | How it is invoked |
|---|---|
| `matlab-batch` / `matlab-batch.exe` / a full path to it | statement passed **positionally**: `matlab-batch "<statement>"` |
| `matlab` / `matlab.exe` / a full path to it | statement passed with `-batch`: `matlab -batch "<statement>"` |

The launcher decides by the command's **base name** (directory and `.exe` stripped), so a
bare name and an absolute path behave identically. A bare name is resolved on `PATH`; a value
containing a path separator is used verbatim.

Set it via **`--repo_env`** so it reaches every rule:

```
# user.bazelrc — read at load time, baked into the toolchain:
common --repo_env=MATLAB_LAUNCH_CMD=/opt/matlab/R2026a/bin/matlab
```

> **Use `--repo_env`.** `simulink_codegen`, `simulink_build` and `matlab_build` run with a
> fixed environment and do not read `--action_env`; they get the command from the toolchain,
> which is built from this variable. (The `matlab_run` and test wrappers additionally
> honor a per-invocation `--run_env`/`--test_env=MATLAB_LAUNCH_CMD`, but `--repo_env` covers
> every rule.)

> **Host execution needs the absolute path.** The POSIX&trade; launcher replaces `PATH` with a fixed
> system `PATH` before resolving the command, and on Windows a build action's `PATH` is
> trimmed to the system directories. Either way a bare `matlab-batch`/`matlab` that resolves
> in your shell need not resolve inside the action.

### Native Windows

Local-docker dev mode runs from a native Windows shell with no WSL: MATLAB runs in the Linux
image via `docker run`, and only the launcher runs on Windows. Each rule picks the launcher
its own exec platform can run, so declaring a Windows exec platform and selecting it is all
that is needed:

```python
# platforms.bzl
matlab_exec_platform(
    name = "matlab_local_windows_platform",
    release = "R2026a",
    constraint_values = ["@platforms//os:windows", "@platforms//cpu:x86_64"],
)
```

```
# user.bazelrc — the win_host / win_docker configs from user.example.bazelrc
common:win_docker --host_platform=//:matlab_local_windows_platform
common:win_docker --extra_execution_platforms=//:matlab_local_windows_platform
```

With the `.ps1` launcher selected, every rule emits a `.cmd` entry point that Windows can
exec (a raw `.ps1`/`.sh` fails with error 193), which invokes the PowerShell launcher via
`powershell -File`. Point `MATLAB_LOCAL_DOCKER_IMAGE` at an image in the daemon your native
`docker` talks to (Docker Desktop is a different daemon than a WSL Docker CE install, so the
same image has a different local id in each) and give `MATLAB_LOCAL_DOCKER_ENV_FILE` a
Windows path. Licensing, digest-pinning and the container/RBE path are identical to Linux.

Every rule works on a native Windows host, given an install that has the products those
rules invoke ([Products on a native Windows
host](#products-on-a-native-windows-host)):

* **`matlab_run` / `matlab_test`** — the `.cmd` resolves the launcher from the runfiles
  **manifest** (on Windows the tree is manifest-only) and runs it.
* **`simulink_codegen` / `simulink_build` / `matlab_build`** — their `.cmd` is an *action*
  wrapper. An action's cwd is the execroot, so it references the launcher by its
  execroot-relative path and bakes execroot-relative input/output paths.
* **`simulink_test` / `simulink_modeladvisor_test`** — their `.cmd` cd's to the runfiles root
  (`RUNFILES_DIR`) and builds a runfiles-root-relative statement. These require a
  **materialized** runfiles tree — add `--enable_runfiles` (or `build --enable_runfiles` in
  `user.bazelrc`). The wrapper prints an actionable error if the flag is missing.

#### Products on a native Windows host

Host execution runs your own install. This is the lane where nothing in this repo provisions
it, so a product a target needs can simply be absent, with no image build that would have
listed it. Which products each target area needs: [examples → Required
toolboxes](../examples/README.md#required-toolboxes).

`mpm` installs into an existing installation. Use the release your `matlab.toolchain` and
exec platform declare:

```powershell
mpm install --release=R2026a `
  --destination="C:\Program Files\MATLAB\R2026a" `
  --products MATLAB Simulink MATLAB_Coder Simulink_Coder Embedded_Coder Stateflow `
             Fixed-Point_Designer AUTOSAR_Blockset Simulink_Check Simulink_Test `
             Simulink_Coverage Requirements_Toolbox MATLAB_Report_Generator `
             Simulink_Report_Generator CI/CD_Automation_for_Simulink_Check
```

That is the set `tools/wsl/install-matlab-wsl.sh` and the
`tools/docker/build-matlab-*-image` scripts install, so a host install offers the rules the
same toolboxes as the images.

To list what an install has, from `examples/` once `user.example.bazelrc` is copied to
`user.bazelrc` ([Setup](../examples/README.md#setup)):

```powershell
bazel run //:MATLAB_version --config=win_host    # `ver` — every installed toolbox
```

A missing product usually fails inside the action with MATLAB's own message naming the
toolbox. `simulink_test` is the exception: the framework names the **file** instead, because
the component that recognizes the extension is the thing that is absent.

```
Error using matlab.unittest.internal.services.fileextension.FileExtensionService/fulfill
"...\controller_tests.mldatx" is not a supported file.
```

That message means **Simulink Test** is not installed — nothing else in a MATLAB
installation registers `.mldatx` as a loadable test suite. `simulink_test` probes for the
product before loading the suite and reports it by name; set
`RULES_MATLAB_SKIP_PRODUCT_PREFLIGHT` to any value to skip that probe.

#### The `/bazel/work` mount contract

MATLAB runs *inside* the container while the rule's paths live on the host, so the launcher
bind-mounts its current working directory at a fixed container workdir **`/bazel/work`**
(`-w /bazel/work`) and every rule passes only cwd-relative paths — no OS-specific path
rewriting anywhere.

**Runfiles invocations mount the runfiles ROOT, not just cwd.** When
`RUNFILES_DIR`/`TEST_SRCDIR` is set **and** cwd is at or under it, the launcher mounts the
runfiles root at `/bazel/work` and sets `-w` to the same logical subdirectory, so every other
repo's runfiles stay inside the container. A build action's cwd is the execroot, never under a
`.runfiles`, so build actions keep the plain cwd mount.

`docker run` inherits no host environment, so the launcher re-points `RUNFILES_DIR` and
`TEST_SRCDIR` to `/bazel/work` and `TEST_TMPDIR` to `/tmp` (that scratch is discarded with the
container). `TEST_WORKSPACE` is a repo *name*, so it forwards by reference. A test's
`TEST_UNDECLARED_OUTPUTS_DIR` is mounted read-write at `/bazel/undeclared_outputs` and
re-pointed there, so what the test writes to it, such as the advisor report, appears in the
target's `test.outputs`. If that path is relative, holds a colon (POSIX), is not a drive path
(Windows) or cannot be created, nothing is mounted and the variable is not set in the container.

On Windows the execroot is a forest of junctions whose targets are absolute host paths that may
span **multiple drives**, and Docker Desktop rewrites those targets to `/mnt/host/<drive>/…`.
The launcher additionally mounts, **read-only**, exactly the directories those junctions point
to — the workspace package dirs plus this build's external repos — each at its rewritten
`/mnt/host/<letter>/…` path; whole drives are never mounted. Outputs are unaffected: codegen
writes under `bazel-out`, a real directory inside the read-write `/bazel/work` mount. This
targets **Docker Desktop**; a WSL Docker-CE-from-Windows setup uses different mount roots and
is not supported.

#### Output ownership (POSIX)

On a real Linux Docker daemon (a Linux dev box, or Docker CE inside WSL) files MATLAB writes
into `bazel-out` come back owned by **you**. The launcher handles this for both rootful and
rootless daemons — no configuration. Docker Desktop for Windows ignores uid on bind mounts,
so the concern does not apply there.

**Rootless daemons.** Per-container networking adds latency to MATLAB's license checkout at
every container start. `--run_env=MATLAB_LOCAL_DOCKER_HOST_NETWORK=1` roughly halves that by
using host networking. The launcher reads this variable *at run time*, so pass it
per-invocation (`--run_env`, or an exported shell var), **not** `--repo_env`. It is off by
default and safe only for a **single** container at a time — parallel actions collide on the
shared display (`Xvfb failed to start`).

**Dynamic-user mode.** The default `sharedHome` image gives an arbitrary runtime uid a
world-writable `$HOME` so MATLAB runs even though the uid has no `/etc/passwd` entry. With
the **dynamicUser** image (`tools/docker/non-interactive.dynamicUser.Dockerfile`, which
enables `libnss-extrausers`), set `--repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER=1` and the
POSIX launcher writes a temporary `passwd`/`group` pair naming the host user and bind-mounts
them read-only over `/var/lib/extrausers`. NSS then resolves that uid to a real user,
satisfying tooling that calls `getpwuid()`. Off by default; the temp files are created per run
and removed on exit. Only effective on the POSIX launcher against a real Linux daemon. See
[`tools/docker/README.md`](../tools/docker/README.md).

#### Local-docker and sandboxing

By default the rules tag local-docker MATLAB actions `no-remote-exec` + `no-sandbox` whenever a
local-docker image is configured. Remote execution is not available in local-docker mode; the
sandbox is, and on most Linux and WSL setups you should turn it on:

```python
# user.bazelrc
common:linux_docker_sandbox --repo_env=MATLAB_LOCAL_DOCKER_SANDBOX=1
```

`--repo_env` only; there is no `matlab.toolchain()` spelling. Setting it without
`MATLAB_LOCAL_DOCKER` is rejected at load time, like the other local-docker variables.

**Set it wherever the daemon shares a kernel and filesystem view with Bazel** — a local
`dockerd` on Linux or inside WSL. A daemon reached over TCP does not qualify, and neither does
Docker Desktop unless the output base lies inside a shared folder. Under a sandbox the cwd the
[`/bazel/work` mount contract](#the-bazelwork-mount-contract) bind-mounts moves to
`<output_base>/sandbox/…`, which such a daemon cannot see.

Where it applies, prefer `linux_docker_sandbox` over the host lane: it enforces declared inputs
the same way, additionally blocks absolute-path escapes out of the input root, and pins MATLAB by
image digest in the action key.

Notes on the tags themselves:

- **The opt-in changes sandboxing only.** `no-remote-exec` applies either way, and neither
  value restricts caching: `--disk_cache` and `--remote_cache` serve these actions regardless.
  On an unsandboxed lane, see [Sharing a cache from a lane that does not
  enforce](#sharing-a-cache-from-a-lane-that-does-not-enforce).
- **Eligibility is not a cross-machine hit.** The action key carries absolute host paths from
  the env-file and license-file settings; see [A shared remote cache needs agreeing
  paths](#a-shared-remote-cache-needs-agreeing-paths).
- **Naming a strategy is a guard, not the mechanism.** With the tag gone Bazel sandboxes these
  actions on its own; adding `--strategy=MatlabBuild=linux-sandbox` (and the same for
  `MatlabCodegen` and `MatlabSimBuild`) turns a lost sandbox from a silent fall back to `local`
  into a loud `cannot be executed with any of the available strategies`.
- **To run unsandboxed for one command**, append
  `--strategy=MatlabBuild=local --strategy=MatlabCodegen=local --strategy=MatlabSimBuild=local`;
  later `--strategy` flags win for the same mnemonic. Prefer that over flipping the
  `--repo_env`, which refetches the toolchain repository.
- **Windows cannot have this at all** — no sandbox strategy is registered there, so
  `win_docker` has no `_sandbox` twin and the flag has nothing to enable. Setting it there is
  accepted and changes nothing.

Do not set `--spawn_strategy=docker` either — local-docker is driven by the launcher, not by
Bazel's docker strategy.

Behind a TLS-intercepting corporate proxy, Bazel's JVM&reg; needs the OS trust store to fetch
modules. That is a **startup** option (`common` would error):

```python
# user.bazelrc
startup --host_jvm_args=-Djavax.net.ssl.trustStoreType=WINDOWS-ROOT
```

Editing a `startup` line restarts the Bazel server, so the next command takes a few extra
seconds.

## Licensing

Five ways. The first two are token-based (consumed by `matlab-batch`); the rest set
`MLM_LICENSE_FILE`, where `matlab-batch` finds no token and falls through to standard MATLAB
licensing. A batch **token takes precedence** over a license file/server.

| # | Technique | How it's configured | Where the credential goes | Modes |
|---|---|---|---|---|
| 1 | **Installed license** (host) | MATLAB activated on the host, or a `license.lic` / network manager in the MATLAB root | nothing to pass | Host execution |
| 2 | **Batch token** | `MLM_LICENSE_TOKEN` via `--env-file` (`MATLAB_LOCAL_DOCKER_ENV_FILE`), `--test_env`/`--run_env` (name-only), or a worker secret store | `-e MLM_LICENSE_TOKEN` (name only — value never on the argv) | All modes |
| 3 | **License server** | `--repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE=port@host` | `-e MLM_LICENSE_FILE=port@host` (no mount) | Local-docker |
| 4 | **License file** | `--repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE=/abs/path/to/license.lic` | bind-mounted read-only at `/opt/matlab/licenses/<basename>` | Local-docker |
| 5 | **`MLM_LICENSE_FILE` in env** | a bare `MLM_LICENSE_FILE=port@host` (or file path) in the `--env-file` / `--test_env` / `--run_env` | `-e MLM_LICENSE_FILE` (by reference); wins over #3/#4 | Local-docker |

The token flows only through the environment as `MLM_LICENSE_TOKEN`. Its value stays out of
the build graph, every action key and every cache entry in all three modes ([what ships is
safe](credentials.md#what-ships-is-safe)); forwarding it yourself while `--disk_cache`,
`--remote_cache`, or `--remote_executor` is in play is the one thing that breaks that, so
[don't](credentials.md#never-forward-the-token-once-a-cache-is-involved).

```bash
export MLM_LICENSE_TOKEN='<email>::allReleases::<token>'
bazel test //... --test_env=MLM_LICENSE_TOKEN      # simulink_test / simulink_modeladvisor_test
bazel run  //:hello --run_env=MLM_LICENSE_TOKEN    # matlab_run / matlab_deps
```

**`simulink_codegen` / `simulink_build` / `matlab_build` are the exception:** they run a
hermetic build action (`use_default_shell_env = False`), which does not read `--action_env`.
Their token must arrive another way — an installed license (host), the `--env-file`
(local-docker), or the executor's secret store (remote execution).

### "Batch licensing token has expired for offline use"

```
Your batch licensing token has expired for offline use and will only work with internet access.
```

A **warning from `matlab-batch`, not a build error** — the run still succeeds when output
follows it. Once the offline-use grace window lapses the token keeps working, but only while
MATLAB can reach MathWorks' license servers to validate online each run. Regenerate the token
to silence it (and update `MLM_LICENSE_TOKEN` / the `--env-file`). On an air-gapped or
network-restricted worker this becomes a hard failure — provision a freshly issued token or a
network license manager there. It is independent of the image digest, the provisioning mode,
and the OS.

<!-- Copyright 2026 The MathWorks, Inc. -->
