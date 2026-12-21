#!/usr/bin/env bash
# Copyright 2026 The MathWorks, Inc.
#
# Minimal POSIX launcher for MATLAB actions.
#
# Hermeticity contract: no reliance on an inherited host PATH beyond locating
# the launch command; MATLAB pref/tmp dirs isolated under the action's own temp
# so parallel actions don't collide. On the container path MATLAB lives at a
# fixed in-image path and the launch command is on PATH.
set -euo pipefail

# --- args -------------------------------------------------------------------
# $1: MATLAB batch statement to run (e.g. 'disp(version)')
# Remaining args are passed through to the launch command.
STATEMENT="${1:-}"
if [[ -z "${STATEMENT}" ]]; then
  echo "matlab_launcher: no batch statement provided" >&2
  exit 2
fi
shift || true

# Hermetic PATH: do not inherit the host PATH for locating tools. Use a fixed,
# minimal system PATH — enough to find `docker` (local-docker dev) and the
# in-image `matlab-batch` (installed at /usr/local/bin), nothing host-specific.
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

LAUNCH_CMD="${MATLAB_LAUNCH_CMD:-matlab-batch}"

# The launch command may be either the `matlab-batch` helper or the full `matlab`
# executable, given as a bare name or a full path, with or without an extension:
#   matlab-batch / matlab-batch.exe / /opt/.../matlab-batch  -> statement is a
#     POSITIONAL argument:            matlab-batch "<statement>"
#   matlab / matlab.exe / /opt/.../bin/matlab                 -> statement needs
#     the -batch flag:                matlab -batch "<statement>"
# Decide which by the command's base name (directory + extension stripped). The
# resulting argv (statement + any pass-through args) is assembled once here and
# reused on every code path (docker and in-image).
launch_base="${LAUNCH_CMD##*/}"   # strip any directory
launch_base="${launch_base%.*}"   # strip any extension (.exe)
if [[ "${launch_base}" == "matlab" ]]; then
  LAUNCH_ARGS=(-batch "${STATEMENT}" "$@")
else
  LAUNCH_ARGS=("${STATEMENT}" "$@")
fi

# --- local-docker dev mode --------------------------------------------------
# When MATLAB_LOCAL_DOCKER_IMAGE is set, this host is not the exec platform (e.g.
# a Windows dev box or any host without in-image MATLAB): run matlab-batch
# *inside* the pinned image via `docker run`. On the container exec platform,
# MATLAB_LOCAL_DOCKER_IMAGE is empty and we invoke matlab-batch directly in-image
# (below).
#
# Licensing: the batch token reaches MATLAB by ONE contract in BOTH modes — the
# MLM_LICENSE_TOKEN environment variable being present in THIS launcher's own
# environment. Neither mode uses `--action_env`: a build action here sets
# use_default_shell_env = False and so does not read that flag at all, and routing
# the value through it would put the secret into the action key and from there
# into every cache entry.
#
# In-image, what places the token in the action's environment is the remote
# executor, configured worker-side and out of band from the build. Here
# (local-docker) MATLAB runs in a child container, so we forward that
# same variable into the container BY REFERENCE with `-e MLM_LICENSE_TOKEN` (name
# only — the value is never placed on the command line, so it stays out of the
# process table). MATLAB_LOCAL_DOCKER_ENV_FILE remains a dev convenience for
# loading the token from a gitignored file; `-e` wins when both are present. The
# token VALUE never enters the Bazel build graph either way.
#
# Tear-down: the fresh `--rm` container is BOTH the isolation boundary and the
# tear-down mechanism — MATLAB pref/tmp/lock state lives inside the container and
# is discarded on exit, so parallel runs never collide and nothing leaks onto the
# host. No host-side workdir is created here (it would be unused — `docker run`
# does not inherit the host env — and would leak past `exec`).
if [[ -n "${MATLAB_LOCAL_DOCKER_IMAGE:-}" ]]; then
  docker_args=(run --rm)
  # Daemon mode drives two decisions below (user mapping + networking), so detect
  # it ONCE here: rootless daemons report a `rootless` entry in SecurityOptions.
  is_rootless=""
  if docker info -f '{{println .SecurityOptions}}' 2>/dev/null | grep -q rootless; then
    is_rootless=1
  fi

  # Output-ownership contract: files MATLAB writes into the bind-mounted execroot
  # must end up owned by the HOST user, or the host can't read or delete its own
  # build outputs on the next run. How to get there depends on the daemon mode.
  # The MATLAB image makes HOME world-writable, so MATLAB resolves its prefs,
  # toolboxes, and home-installed support packages under any uid — which is what
  # lets us run as an arbitrary user without breaking the install.
  #
  #   * Rootful daemon (default on a Linux dev box or WSL): bind-mount ownership is
  #     the host's real uid/gid, so run the container process AS the caller with
  #     `-u "$(id -u):$(id -g)"`. Files land owned by the host user directly.
  #
  #   * Rootless daemon: the daemon already runs inside the caller's user
  #     namespace, where container uid 0 maps back to the host user. Running as
  #     `-u 0:0` therefore yields host-owned files; mapping to `id -u` instead would
  #     push writes outside the mapped subordinate range and fail.
  #
  # (Docker Desktop for Windows ignores uid on its bind mounts entirely, which is
  # why the Windows launcher — matlab_launcher.ps1 — needs none of this; it is the
  # one place the two launchers diverge.)
  host_cwd="$(pwd)"
  # What gets bind-mounted, and where the container starts. Usually cwd itself at
  # /bazel/work; the runfiles block below can widen the mount to the runfiles ROOT
  # while keeping the workdir on the same logical directory.
  mount_src="${host_cwd}"
  work_dir="/bazel/work"
  # The identity the container process runs as — uid/gid plus the matching user
  # and group NAMES — reused by the dynamic-user block below to synthesize a
  # passwd/group entry that names the real host user, not a placeholder.
  run_uid=""
  run_gid=""
  run_uname=""
  run_gname=""
  if [[ -n "${is_rootless}" ]]; then
    run_uid=0
    run_gid=0
    # A rootless container runs as uid/gid 0, which /etc/passwd already resolves to
    # root before extrausers is consulted; name the synthesized entry to match.
    run_uname="root"
    run_gname="root"
    docker_args+=(-u 0:0)
    # Networking (opt-in): a rootless daemon routes container traffic through a
    # user-space stack (slirp4netns) whose per-connection latency lands on MATLAB
    # batch licensing's ONLINE token checkout at every container start.
    # `--network host` bypasses slirp4netns — but it puts every container in the
    # SHARED host network namespace, and Xvfb (the image entrypoint) binds display
    # `:99` via an ABSTRACT unix socket that lives in the netns. With per-container
    # networking (the default) each parallel action gets its own netns and its own
    # `:99`; on the host netns the first `bazel test`/build action to start claims
    # `:99` and every concurrent one dies with "Xvfb failed to start". So host
    # networking is safe ONLY for a single container at a time. Default off
    # (preserves parallel test/build); opt in for single-container `bazel run`
    # speed via MATLAB_LOCAL_DOCKER_HOST_NETWORK=1.
    if [[ "${MATLAB_LOCAL_DOCKER_HOST_NETWORK:-}" == "1" ]]; then
      docker_args+=(--network host)
    fi
  else
    run_uid="$(id -u)"
    run_gid="$(id -g)"
    # The host user's/group's own names (fall back to the numeric id if a name
    # can't be resolved — e.g. an unnamed uid), for the synthesized passwd/group.
    run_uname="$(id -un 2>/dev/null || echo "${run_uid}")"
    run_gname="$(id -gn 2>/dev/null || echo "${run_gid}")"
    docker_args+=(-u "${run_uid}:${run_gid}")
  fi

  # --- dynamic-user (extrausers) mode -----------------------------------------
  # Opt-in (OFF by default). When MATLAB_LOCAL_DOCKER_DYNAMIC_USER=1 AND the image
  # is a dynamicUser build (it ships libnss-extrausers with /etc/nsswitch.conf
  # pointing passwd/group at /var/lib/extrausers), synthesize a temporary
  # passwd/group pair naming the exact uid/gid this container runs as, and
  # bind-mount them over /var/lib/extrausers:ro. NSS then resolves that arbitrary
  # uid to a REAL user (name, primary group, home, shell) inside the container —
  # satisfying any getpwuid()-sensitive tooling — without the image carrying a
  # world-writable HOME or a baked-in identity.
  #
  # See tools/docker/README.md for the three image identity strategies
  # (sharedHome / dynamicUser / staticUser) and when to reach for this option;
  # the files written here mirror tools/docker/example_extrausers/. The temp dir
  # is created per run and removed on exit (the container only ever reads it :ro).
  if [[ "${MATLAB_LOCAL_DOCKER_DYNAMIC_USER:-}" == "1" ]]; then
    eu_dir="$(mktemp -d /tmp/mleu.XXXXXXXX 2>/dev/null || mktemp -d)"
    trap 'rm -rf "${eu_dir}" 2>/dev/null || true' EXIT
    # Name the entries after the real host user/group so the in-container identity
    # matches the host (and getpwuid()/getgrgid() report the expected names). HOME
    # stays /home/matlab regardless: the dynamicUser image pins and
    # world-writable-izes that path, so it is writable for any uid.
    eu_home="/home/matlab"
    printf '%s:x:%s:%s:MATLAB user:%s:/bin/bash\n' \
      "${run_uname}" "${run_uid}" "${run_gid}" "${eu_home}" > "${eu_dir}/passwd"
    printf '%s:x:%s:\n' "${run_gname}" "${run_gid}" > "${eu_dir}/group"
    docker_args+=(-v "${eu_dir}:/var/lib/extrausers:ro")
  fi

  if [[ -n "${MATLAB_LOCAL_DOCKER_ENV_FILE:-}" ]]; then
    docker_args+=(--env-file "${MATLAB_LOCAL_DOCKER_ENV_FILE}")
  fi
  # Forward the batch token by reference if present in the action env.
  if [[ -n "${MLM_LICENSE_TOKEN:-}" ]]; then
    docker_args+=(-e MLM_LICENSE_TOKEN)
  fi

  # Alternative licensing (no batch token): MLM_LICENSE_FILE names either a
  # network license manager (`port@host`) or a license file. matlab-batch has no
  # token to consume in this case and falls through to standard MATLAB licensing,
  # which reads MLM_LICENSE_FILE. Two sources, in precedence order — a value
  # already in the env wins over the toolchain's:
  #   1. MLM_LICENSE_FILE in the action env (e.g. from --env-file / --test_env) —
  #      forwarded BY REFERENCE, mirroring the token (value stays off the argv).
  #   2. MATLAB_LOCAL_DOCKER_LICENSE_FILE from the toolchain (the
  #      --repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE dev setting). A bare
  #      `port@host` is set as-is; a host PATH is bind-mounted read-only under
  #      /opt/matlab/licenses (MATLAB only reads it) and MLM_LICENSE_FILE points at
  #      the in-container path. Distinguished by a leading `port@` / `@host` shape:
  #      a value containing `@` and no `/` is a server, otherwise a file path.
  if [[ -n "${MLM_LICENSE_FILE:-}" ]]; then
    docker_args+=(-e MLM_LICENSE_FILE)
  elif [[ -n "${MATLAB_LOCAL_DOCKER_LICENSE_FILE:-}" ]]; then
    lic="${MATLAB_LOCAL_DOCKER_LICENSE_FILE}"
    if [[ "${lic}" == *"@"* && "${lic}" != */* ]]; then
      # Network license manager (port@host / @host): pass through, no mount.
      docker_args+=(-e "MLM_LICENSE_FILE=${lic}")
    else
      # License file on the host: mount it read-only under the license dir MATLAB
      # already scans, and point MLM_LICENSE_FILE at the in-container path.
      lic_base="$(basename "${lic}")"
      docker_args+=(-v "${lic}:/opt/matlab/licenses/${lic_base}:ro"
                    -e "MLM_LICENSE_FILE=/opt/matlab/licenses/${lic_base}")
    fi
  fi

  # Both a token and a file/server present: MATLAB tries the token first, so the
  # file/server is dead config. Warn (don't fail) so the effective source is clear.
  if [[ -n "${MLM_LICENSE_TOKEN:-}" ]] &&
     { [[ -n "${MLM_LICENSE_FILE:-}" ]] || [[ -n "${MATLAB_LOCAL_DOCKER_LICENSE_FILE:-}" ]]; }; then
    echo "matlab_launcher: both MLM_LICENSE_TOKEN and a license file/server are set;" \
         "the token takes precedence and the license file/server is ignored." >&2
  fi
  # Mount contract (/bazel/work): bind-mount the launcher's current working
  # directory into the container at a FIXED workdir and cd there. This is what
  # lets rules that bake file paths into the statement work in-container: every
  # rule passes only cwd-relative paths (codegen: execroot-relative, action cwd =
  # execroot; tests: runfiles-root-relative, wrapper cwd = runfiles root), and
  # the mount makes that same tree visible at /bazel/work with the same relative
  # layout — no path rewriting. NOTE: incompatible with Bazel sandboxing (a
  # sandboxed cwd is a symlink tree invisible to the sibling Docker daemon). The
  # build-action rules force their action to run locally when a local-docker image
  # is set (see matlab/rules/internal/action.bzl), so this doesn't bite there; the
  # run/test wrappers already run unsandboxed under `bazel run`/`test`.
  #
  # ONE EXCEPTION, and it is the reason for mount_src: "wrapper cwd = runfiles
  # root" holds for simulink_test/simulink_modeladvisor_test (rules/test.bzl cd's there
  # explicitly) but NOT for matlab_run/matlab_test (rules/run.bzl deliberately does
  # not cd — it resolves the launcher through the runfiles manifest instead). Bazel
  # starts those in `<name>.runfiles/<MAIN repo>`, one level BELOW the root, so
  # mounting cwd alone puts every OTHER repo's runfiles OUTSIDE the container: `..`
  # from cwd is /bazel, which holds nothing but `work`. A statement handed an
  # explicit cwd-relative path never notices, but one that DISCOVERS its data by
  # walking the runfiles tree finds an empty tree: a .m file staged under a SIBLING
  # repo's runfiles directory is not under the mount at all, so it never loads.
  #
  # So on a runfiles invocation, mount the runfiles ROOT at /bazel/work and start
  # the container in the same logical directory beneath it. This widens the mount to
  # the target's OWN runfiles and nothing else, and every cwd-relative path resolves
  # exactly as it does under the plain cwd mount. RUNFILES_DIR/TEST_SRCDIR are set
  # by `bazel run`/`test` and never by a build action (whose cwd is the execroot,
  # not under any .runfiles), so requiring cwd to be at-or-under the root keeps
  # build actions on the plain cwd mount.
  rf_root="${RUNFILES_DIR:-${TEST_SRCDIR:-}}"
  if [[ -n "${rf_root}" && -d "${rf_root}" ]]; then
    # Normalize the same way `pwd` above did (logical, not -P) so the prefix test
    # is a plain string compare. A mismatch just falls through to mounting cwd.
    rf_root="$(cd "${rf_root}" && pwd)"
    if [[ "${host_cwd}" == "${rf_root}" || "${host_cwd}" == "${rf_root}"/* ]]; then
      mount_src="${rf_root}"
      work_dir="/bazel/work${host_cwd#"${rf_root}"}"
      # `docker run` inherits no host env, and the wrapper's own RUNFILES_DIR/
      # TEST_SRCDIR/TEST_TMPDIR are HOST paths that do not exist in the container —
      # forwarding them by reference would hand MATLAB a path that is worse than
      # absent. Re-point them at the mount instead, so that in-container
      # `getenv('TEST_SRCDIR')` names the mounted runfiles root rather than coming
      # back empty. TEST_WORKSPACE is a repo NAME, not a path, so it forwards by
      # reference.
      docker_args+=(-e RUNFILES_DIR=/bazel/work -e TEST_SRCDIR=/bazel/work)
      if [[ -n "${TEST_WORKSPACE:-}" ]]; then
        docker_args+=(-e TEST_WORKSPACE)
      fi
      # Scratch stays INSIDE the container (discarded with it, like MATLAB's own
      # pref/tmp state) rather than mounting the host's test tmpdir: nothing reads
      # it back, and not mounting it is one less host path in the container.
      if [[ -n "${TEST_TMPDIR:-}" ]]; then
        docker_args+=(-e TEST_TMPDIR=/tmp)
      fi
      # Unlike scratch, Bazel's undeclared-outputs dir is read back (the advisor report),
      # so mount it at a fixed path and re-point the variable. Created here, as this user:
      # the daemon would create a missing source dir as root. Skipped when relative, when
      # holding a colon (`-v` cannot express it), or when it cannot be created.
      uo_dir="${TEST_UNDECLARED_OUTPUTS_DIR:-}"
      if [[ "${uo_dir}" == /* && "${uo_dir}" != *:* ]] && mkdir -p "${uo_dir}" 2>/dev/null; then
        docker_args+=(-v "${uo_dir}:/bazel/undeclared_outputs"
                      -e TEST_UNDECLARED_OUTPUTS_DIR=/bazel/undeclared_outputs)
      fi
    fi
  fi
  docker_args+=(-v "${mount_src}:/bazel/work" -w "${work_dir}")

  # Symlink forest: the mounted tree (mount_src — cwd, or the runfiles root) is a
  # tree of SYMLINKS whose targets live OUTSIDE it, and the shape differs by path:
  #   * execroot (simulink_codegen / matlab_build actions) — the main repo's package
  #     dirs are top-level DIRECTORY symlinks into the workspace source, and each
  #     external repo under `external/` is a directory symlink into Bazel's
  #     output_base (or, for a local_path_override, on to the real source).
  #   * runfiles (matlab_run / *_test wrappers) — `<repo>/` and its subdirs are
  #     REAL directories; the escaping links are deep LEAF files (e.g.
  #     rules_matlab+/matlab/private/matlab_runner/run_simulink_test.m -> an
  #     absolute output_base path).
  # Mounting only the root leaves either kind dangling in the container ("Previously
  # accessible file ... run_simulink_test.m is now inaccessible" / "Name is
  # nonexistent ... matlab_runner"), so the runner .m never loads.
  #
  # So walk the WHOLE tree for symlinks — on the runfiles path the escaping links
  # are deep leaf files, not top-level entries, so a depth-limited walk cannot see
  # them — and for each whose resolved target escapes cwd, bind-mount that real path
  # READ-ONLY directly OVER the symlink's own position under /bazel/work.
  # `readlink -f` collapses the ENTIRE chain (execroot -> output_base -> source, so
  # a local_path_override's extra hop is handled); the container then sees real
  # content exactly where the tree expects it and the dangling symlink is shadowed
  # by the mount. (Mounting the target at its own absolute path instead does NOT
  # work: the in-container symlink still points at the absent output_base hop.)
  # `find -type l` does not descend INTO symlinked directories, so an execroot
  # directory symlink is still mounted exactly once — its children ride along inside
  # that one mount rather than each getting a redundant nested mount. Targets that
  # resolve back WITHIN the tree are already visible through the main mount and are
  # skipped. RO because sources are inputs; outputs go to the real, writable
  # bazel-out under /bazel/work. This is the Linux analogue of the cross-drive
  # junction handling in matlab_launcher.ps1 — the one place the two launchers
  # diverge, since only the host's FS differs.
  while IFS= read -r entry; do
    target="$(readlink -f "${entry}" 2>/dev/null || true)"
    [[ -n "${target}" && -e "${target}" ]] || continue
    # Skip links that resolve back inside the mounted tree (already visible).
    case "${target}" in
      "${mount_src}"/*|"${mount_src}") continue ;;
    esac
    rel="${entry#"${mount_src}"/}"
    # The `-v host:container[:opts]` short syntax is colon-delimited and has no
    # escape, so a path containing a colon is unrepresentable — Docker aborts with
    # "invalid spec: ... too many colons". The only paths that hit this are NTFS
    # alternate-data-stream artifacts copied from Windows (e.g.
    # `.env.local:Zone.Identifier`, the download mark-of-the-web), never real build
    # inputs. Skip them rather than fail the whole action; they are junk MATLAB
    # would never read anyway.
    case "${target}:${rel}" in
      *:*:*) continue ;;
    esac
    docker_args+=(-v "${target}:/bazel/work/${rel}:ro")
  done < <(find "${mount_src}" -type l 2>/dev/null)

  docker_args+=("${MATLAB_LOCAL_DOCKER_IMAGE}" "${LAUNCH_CMD}" "${LAUNCH_ARGS[@]}")
  # `exec` normally, so the container replaces this shell. But when the dynamic-user
  # block created a temp extrausers dir we must NOT exec — that would skip the EXIT
  # trap and leak the dir. In that case run docker as a child and propagate its
  # code; the trap then removes the temp dir (the container has already read it).
  if [[ -n "${eu_dir:-}" ]]; then
    docker "${docker_args[@]}"
    exit $?
  fi
  exec docker "${docker_args[@]}"
fi

# --- in-image path ----------------------------------------------------------
# MATLAB runs directly on this host/worker, so isolate its pref/tmp/log state in
# a per-action dir (so parallel actions don't collide on locks — "MATLAB already
# running") and remove it on exit. We do NOT `exec` here — that would replace the
# shell and skip the cleanup trap.
#
# The temp root MUST be SHORT. At startup MATLAB opens a Unix-domain socket under
# $TMPDIR (the CEF web-window channel); sockaddr_un.sun_path caps at ~108 bytes,
# so a deep $TMPDIR makes MATLAB abort before running anything ("MATLAB cannot
# start because the TEMPDIR name is too long"). Under `bazel test` the sandbox's
# TEST_TMPDIR is itself deep enough that nesting the per-action dir under it puts
# the socket path past the limit, so root the per-action state in a SHORT base
# (/tmp) via mktemp, NOT under TEST_TMPDIR. mktemp also gives the parallel-safe
# uniqueness a fixed name would not; the EXIT trap removes it on normal exit and
# `bazel run`, and the OS tmp reaper collects it on a hard SIGKILL. (/tmp is writable inside Bazel's linux-sandbox and is per-sandbox, so
# this neither leaks across sandboxed actions nor pollutes the workspace.)
WORKDIR="$(mktemp -d /tmp/mlrun.XXXXXXXX 2>/dev/null || mktemp -d)"
mkdir -p "${WORKDIR}/prefs" "${WORKDIR}/tmp" "${WORKDIR}/log"
export MATLAB_PREFDIR="${WORKDIR}/prefs"
export TMPDIR="${WORKDIR}/tmp"
export MATLAB_LOG_DIR="${WORKDIR}/log"
# When MATLAB dies during startup there is normally NOTHING to read: it writes its
# crash dump under MATLAB_LOG_DIR, which is inside the WORKDIR this trap removes, so
# the action fails with only the shell's "Aborted" line. MATLAB_LAUNCHER_DEBUG=1
# echoes that directory to stderr first, and Bazel prints a failing action's stderr.
#
# WHERE IT CAN BE TURNED ON: the `bazel run`/`bazel test` wrappers only, via
# `--run_env=MATLAB_LAUNCHER_DEBUG=1` / `--test_env=…` (or an exported var), because
# those run in the client's environment. NOT the two build rules whose crashes it
# would be most useful for: `simulink_codegen` and `matlab_build` run with
# `use_default_shell_env = False` and a closed six-key `env` dict
# (`matlab/rules/internal/action.bzl`), so `--action_env` reaches neither, and there is
# no route to this diagnostic from a build action today.
#
# 0 IS NORMAL OPERATION, and the default is set here rather than left to whatever the
# environment happens to hold. Only the exact string 1 turns the dump on; 0, empty and
# unset are all off, so a stray value cannot enable it by accident.
#
# OFF BY DEFAULT ON PURPOSE, and not just to keep logs quiet: a MATLAB crash dump can
# include the process environment, and on the batch-token lanes that environment holds
# MLM_LICENSE_TOKEN. Dumping it unconditionally would write a live credential into
# every CI log that ever saw a MATLAB crash. Turn it on locally, on a lane whose
# licensing is a file or an installed license, and read the output yourself.
#
# Note that turning it on CHANGES THE ACTION KEY (it has to reach the action through
# --action_env, and env is part of the key by construction), so a debug run does not
# take a cache hit from a normal one and cannot pollute one either.
MATLAB_LAUNCHER_DEBUG="${MATLAB_LAUNCHER_DEBUG:-0}"
_launcher_diag_and_cleanup() {
  local rc=$?
  if [[ "${rc}" -ne 0 && "${MATLAB_LAUNCHER_DEBUG}" == "1" ]]; then
    {
      echo "=== matlab_launcher: MATLAB exited ${rc} (134 = SIGABRT)"
      echo "=== MATLAB_LAUNCHER_DEBUG=1 — the dump below MAY CONTAIN THE PROCESS"
      echo "=== ENVIRONMENT, including any licensing token. Do not paste it verbatim."
      echo "--- WORKDIR=${WORKDIR}"
      while IFS= read -r f; do
        echo "--- ${f}"
        head -c 20000 "${f}"
        echo
      done < <(find "${WORKDIR}" -type f 2>/dev/null)
      # MATLAB sometimes drops the dump in the cwd instead of MATLAB_LOG_DIR.
      for f in matlab_crash_dump*; do
        [[ -f "${f}" ]] || continue
        echo "--- ./${f}"
        head -c 20000 "${f}"
        echo
      done
    } >&2
  fi
  rm -rf "${WORKDIR}" 2>/dev/null || true
}
trap _launcher_diag_and_cleanup EXIT

# MATLAB_LAUNCH_CMD may be an absolute path (in-image) or a bare name resolved on
# the controlled PATH above. Resolve it explicitly and fail loudly if absent,
# rather than emitting an opaque 127 under `set -e`.
if [[ "${LAUNCH_CMD}" == */* ]]; then
  if [[ ! -x "${LAUNCH_CMD}" ]]; then
    echo "matlab_launcher: launch command not executable: ${LAUNCH_CMD}" >&2
    exit 1
  fi
  LAUNCH_RESOLVED="${LAUNCH_CMD}"
else
  LAUNCH_RESOLVED="$(command -v "${LAUNCH_CMD}" || true)"
  if [[ -z "${LAUNCH_RESOLVED}" ]]; then
    echo "matlab_launcher: launch command '${LAUNCH_CMD}' not found on the \
launcher PATH (${PATH}). On the in-image path MATLAB must be in the image at a \
fixed location; otherwise point MATLAB_LAUNCH_CMD at the absolute matlab-batch \
or matlab executable." >&2
    exit 1
  fi
fi

# Batch-token licensing arrives via MLM_LICENSE_TOKEN in the action/test env;
# the launcher never handles the token value itself. LAUNCH_ARGS already carries
# the -batch flag when the command is the `matlab` executable (vs matlab-batch).
"${LAUNCH_RESOLVED}" "${LAUNCH_ARGS[@]}"
