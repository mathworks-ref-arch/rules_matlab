# MATLAB toolchain Docker images

Builds the non-interactive MATLAB&reg; Docker&reg; image that backs the Bazel&trade; MATLAB toolchain
(container / local-docker execution). MATLAB is installed with the [MATLAB Package Manager
(mpm)](https://www.mathworks.com/help/install/ug/get-mpm-os-command-line.html) and licensed
at run time with a [MATLAB Batch
Licensing](https://github.com/mathworks-ref-arch/matlab-dockerfile/blob/main/alternates/non-interactive/MATLAB-BATCH.md)
token.

All three variants install the same MATLAB release and product set plus a C/C++ compiler
(`gcc`/`g++`, which `simulink_build` needs for its MEX), run under `tini` + `xvfb-run`, and
differ **only** in how the in-container Linux&reg; user / group identity is handled.

## Which should I use?

- **Default / CI where the host uid varies →** `sharedHome`.
- **Need a fully resolvable identity for an arbitrary uid →** `dynamicUser`.
- **One dedicated agent with a fixed, known uid/gid →** `staticUser`.

## The identity problem

The local-docker launcher runs the container with `docker run -u <host-uid>:<host-gid>`
against a bind-mounted execroot, so outputs are owned by the host user, and MATLAB needs a
**writable `$HOME`** for preferences, the userpath (`Documents/`) and home-installed support
packages. That uid may have **no entry** in the image's `/etc/passwd`, which some tooling
cannot cope with.

| Variant | Dockerfile | Identity strategy | Runtime uid | Needs a `getpwuid` entry? |
|---|---|---|---|---|
| **sharedHome** | `non-interactive.sharedHome.Dockerfile` | One built-in `matlab` user; `$HOME` pinned to a fixed path and made **world-writable**, with MATLAB adjusted so a missing passwd entry is a non-issue | **Arbitrary** (`docker run -u`) | No |
| **dynamicUser** | `non-interactive.dynamicUser.Dockerfile` | Enables **`libnss-extrausers`** and pins a **world-writable** `$HOME`; the host bind-mounts `/var/lib/extrausers` and so controls the passwd/group entries the container sees | **Arbitrary** (`docker run -u`) | Yes — resolved from the bind mount, `/etc` untouched |
| **staticUser** | `non-interactive.staticUser.Dockerfile` | Bakes a **single fixed** user/uid/group/gid into the image at build time via build args | Fixed (the baked identity) | Yes — a real `/etc/passwd` + `/etc/group` entry |

### On remote execution, `HOME` must come from the executor

`ENV HOME=...` in the image covers `docker run` and nothing more. A remote executor builds
each action's environment explicitly, so `HOME` arrives unset and MATLAB prints, once per
action:

```
Warning: Unable to locate a personal folder for $documents/MATLAB.
```

Creating the directory in the image does not fix it. Put `HOME=/home/matlab` in the worker's
action environment, the same channel that carries `MLM_LICENSE_TOKEN`.

### sharedHome

Keeps the stock `matlab` user, sets `ENV HOME=/home/matlab`, pre-creates `Documents/`, and
runs `chmod -R a+rwX $HOME`. One image serves every host user, with no rebuild and no
runtime identity injection.

The running uid has no username, so tooling that needs `getpwuid()` requires another
variant. A world-writable `$HOME` suits a build sandbox, not multi-tenant secrets.

### dynamicUser

Installs `libnss-extrausers` and rewrites `/etc/nsswitch.conf` so `passwd:` and `group:`
also consult `/var/lib/extrausers`. `HOME=/home/matlab`, world-writable. The host owns the
identity and bind-mounts it in:

```bash
docker run -u <host-uid>:<host-gid> \
  -v /path/on/host/extrausers:/var/lib/extrausers:ro \
  <image-tag> ...
```

Without the mount, the uid is unresolved. Ready-made `passwd`/`group` files and a generator
live in [`example_extrausers/`](example_extrausers/); the generator mirrors your current
host user by default, or takes explicit overrides:

```bash
tools/docker/example_extrausers/generate-extrausers.sh
MATLAB_USER=ci MATLAB_UID=1500 MATLAB_GROUP=ci MATLAB_GID=1500 \
  OUT_DIR=/tmp/eu tools/docker/example_extrausers/generate-extrausers.sh

docker run --rm -u "$(id -u):$(id -g)" \
  -v "${TMPDIR:-/tmp}/extrausers:/var/lib/extrausers:ro" \
  matlab-toolchain-dynamicuser:r2026a bash -c 'id; echo HOME=$HOME'
```

See [`example_extrausers/README.md`](example_extrausers/README.md) for the full override
table.

The Bazel launcher can do this for you: with a dynamicUser image, set
`--repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER=1` and it writes a temporary `passwd`/`group`
naming the host user and bind-mounts it over `/var/lib/extrausers` (off by default). See
`docs/toolchains.md`.

### staticUser

Creates exactly one user and group at build time from build args (`MATLAB_USER`,
`MATLAB_UID`, `MATLAB_GROUP`, `MATLAB_GID`). A real, fixed identity with no world-writable
`$HOME`; to match a different host user, rebuild.

The Dockerfile first `userdel`/`groupdel`s whatever occupies the requested uid/gid — the
`matlab-deps` base image ships a user at uid/gid 1000 — so any `MATLAB_UID`/`MATLAB_GID`
(including 1000) works.

## Building

Each variant has a pair of build scripts (Bash + PowerShell&trade;) wrapping `docker build` with
the correct Dockerfile, the shared MATLAB release / product list / install location, and a
distinct default tag.

| Variant | Bash | PowerShell | Default tag |
|---|---|---|---|
| sharedHome | `build-matlab-sharedHome-image.sh` | `build-matlab-sharedHome-image.ps1` | `matlab-toolchain:<release>` |
| dynamicUser | `build-matlab-dynamicUser-image.sh` | `build-matlab-dynamicUser-image.ps1` | `matlab-toolchain-dynamicuser:<release>` |
| staticUser | `build-matlab-staticUser-image.sh` | `build-matlab-staticUser-image.ps1` | `matlab-toolchain-staticuser:<release>` |

```bash
# Defaults (R2026a, full product set)
tools/docker/build-matlab-sharedHome-image.sh
tools/docker/build-matlab-dynamicUser-image.sh
tools/docker/build-matlab-staticUser-image.sh

# staticUser: match a specific host user for bind-mount ownership
MATLAB_USER=jenkins MATLAB_UID=1001 MATLAB_GROUP=jenkins MATLAB_GID=1001 \
  tools/docker/build-matlab-staticUser-image.sh
```

```powershell
tools\docker\build-matlab-sharedHome-image.ps1
tools\docker\build-matlab-dynamicUser-image.ps1
tools\docker\build-matlab-staticUser-image.ps1 -MatlabUser jenkins -MatlabUid 1001 -MatlabGroup jenkins -MatlabGid 1001
```

### Shared build options (all variants)

Set via environment variable (Bash) or parameter (PowerShell); the parameter wins.

| Env var | PowerShell param | Default | Purpose |
|---|---|---|---|
| `MATLAB_RELEASE` | `-MatlabRelease` | `R2026a` | MATLAB release to install (uppercase). |
| `MATLAB_PRODUCT_LIST` | `-MatlabProductList` | full toolbox set | Space-separated mpm product list. |
| `MATLAB_INSTALL_LOCATION` | `-MatlabInstallLocation` | `/opt/matlab/<release>` | Install path inside the image. |
| `IMAGE_TAG` | `-ImageTag` | see table above | Resulting image tag. |

### staticUser-only options

| Env var | PowerShell param | Default | Purpose |
|---|---|---|---|
| `MATLAB_USER` | `-MatlabUser` | `matlab` | Baked-in user name. |
| `MATLAB_UID` | `-MatlabUid` | `1001` | Baked-in user id. |
| `MATLAB_GROUP` | `-MatlabGroup` | `matlab` | Baked-in primary group name. |
| `MATLAB_GID` | `-MatlabGid` | `1001` | Baked-in group id. |

## Licensing (all variants)

The token is **never** baked into the image. Provide it to the container through the
environment (`MLM_LICENSE_TOKEN`) at run time; the local-docker launcher passes it through
without placing it on a command line or in the build graph, which is [safe by
default](../../docs/credentials.md#what-ships-is-safe).

If you forward the token yourself while `--disk_cache`, `--remote_cache`, or
`--remote_executor` is in play, Bazel writes it into that cache verbatim — see [Never
forward the token once a cache is
involved](../../docs/credentials.md#never-forward-the-token-once-a-cache-is-involved).

## Pinning by digest

```bash
docker inspect --format='{{index .RepoDigests 0}}' "<image-tag>"
```

Use the resulting `...@sha256:...` reference in the toolchain / platform configuration (see
`docs/rules.md`).

<!-- Copyright 2026 The MathWorks, Inc. -->
