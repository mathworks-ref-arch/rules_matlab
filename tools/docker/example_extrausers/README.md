# Example `extrausers` files for the dynamicUser image

The **dynamicUser** image (`../non-interactive.dynamicUser.Dockerfile`) enables the
`libnss-extrausers` NSS module and points `/etc/nsswitch.conf` at `/var/lib/extrausers` for
`passwd` and `group` lookups. Bind-mount files over that path and an arbitrary
`docker run -u <uid>:<gid>` resolves to a real user (name, home, shell) without editing the
container's `/etc`.

| File | Purpose |
|---|---|
| `passwd` | Example NSS `passwd` entry (uid 2000 → user `matlab`, home `/home/matlab`). |
| `group` | Example NSS `group` entry (gid 2000 → group `matlab`). |
| `generate-extrausers.sh` | Writes a fresh pair, by default mirroring the current host user, into `${TMPDIR:-/tmp}/extrausers`. |

The committed `passwd`/`group` files are examples, and the generator does not overwrite
them. Generate a pair per host, to match the invoking user's uid/gid, and bind-mount that.

## Quick start

```bash
# 1. Generate files matching your host user (uid/gid/name) in a scratch directory;
#    the script prints the directory it wrote:
tools/docker/example_extrausers/generate-extrausers.sh

# 2. Run the dynamicUser container as that uid/gid, mounting that dir read-only:
docker run --rm \
  -u "$(id -u):$(id -g)" \
  -v "${TMPDIR:-/tmp}/extrausers:/var/lib/extrausers:ro" \
  matlab-toolchain-dynamicuser:r2026a \
  bash -c 'id; echo HOME=$HOME'
```

The container reports your uid/gid resolved to a real user name, with `HOME=/home/matlab`.

## Overriding the identity

`generate-extrausers.sh` reads these environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `MATLAB_USER` | `id -un` | User name for the `passwd` entry. |
| `MATLAB_UID` | `id -u` | Numeric uid (match your `docker run -u`). |
| `MATLAB_GROUP` | `id -gn` | Primary group name for the `group` entry. |
| `MATLAB_GID` | `id -g` | Numeric gid (match your `docker run -u`). |
| `MATLAB_HOME` | `/home/matlab` | Home directory (the image makes this world-writable). |
| `MATLAB_SHELL` | `/bin/bash` | Login shell. |
| `OUT_DIR` | `${TMPDIR:-/tmp}/extrausers` | Where to write `passwd`/`group`. |

```bash
MATLAB_USER=ci MATLAB_UID=1500 MATLAB_GROUP=ci MATLAB_GID=1500 \
  OUT_DIR=/tmp/eu tools/docker/example_extrausers/generate-extrausers.sh
```

## Notes

- The uid/gid in `passwd`, the gid in `group`, and the `docker run -u <uid>:<gid>` must all
  agree.
- `MATLAB_HOME` must be writable by that uid. The default `/home/matlab` is world-writable
  in the image, so it works for any uid.
- Mount read-only (`:ro`).
- Only `passwd`/`group` are consulted; `shadow` is not needed for password-less batch runs.

<!-- Copyright 2026 The MathWorks, Inc. -->
