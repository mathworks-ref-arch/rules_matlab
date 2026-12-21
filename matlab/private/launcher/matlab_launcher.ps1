# Copyright 2026 The MathWorks, Inc.
#
# Minimal Windows launcher for MATLAB actions (PowerShell).
#
# The Windows counterpart to matlab_launcher.sh, covering BOTH of its modes:
#   * host execution — MATLAB is installed on THIS Windows host and the launch
#     command is run directly (no docker). This is the .sh "in-image" branch:
#     MATLAB runs on the machine the action runs on. A native-Windows install with
#     matlab-batch.exe (or matlab.exe) on PATH lands here
#     (MATLAB_LOCAL_DOCKER_IMAGE unset).
#   * local-docker — MATLAB runs inside the pinned Linux image via `docker run`
#     (MATLAB_LOCAL_DOCKER_IMAGE set). A Windows host is never the Linux container
#     exec platform itself, so this is how a Windows dev box drives the container.
# Keeping the two launchers in lock-step (both modes, the docker contract — args,
# token-by-reference, --rm teardown — and host pref/tmp/log isolation) is
# deliberate; see matlab_launcher.sh for the full rationale that also covers this
# file.
$ErrorActionPreference = 'Stop'

# --- args -------------------------------------------------------------------
# $args[0]: MATLAB batch statement to run (e.g. 'disp(version)').
# Remaining args are passed through to the launch command verbatim.
if ($args.Count -lt 1 -or [string]::IsNullOrEmpty($args[0])) {
    [Console]::Error.WriteLine('matlab_launcher: no batch statement provided')
    exit 2
}
$statement = $args[0]
$passthrough = @()
if ($args.Count -gt 1) { $passthrough = $args[1..($args.Count - 1)] }

# The launch command may be either the `matlab-batch` helper or the full `matlab`
# executable, given as a bare name or a full path, with or without a `.exe`:
#   matlab-batch / matlab-batch.exe / C:\...\matlab-batch.exe -> statement is a
#     POSITIONAL argument:            matlab-batch "<statement>"
#   matlab / matlab.exe / C:\...\bin\matlab.exe               -> statement needs
#     the -batch flag:                matlab -batch "<statement>"
# Decide which by the command's base name (directory + extension stripped). The
# resulting argv (statement + any pass-through args) is assembled once here and
# reused on every code path (host execution and docker).
$launchCmd = if ($env:MATLAB_LAUNCH_CMD) { $env:MATLAB_LAUNCH_CMD } else { 'matlab-batch' }
$launchBase = [System.IO.Path]::GetFileNameWithoutExtension($launchCmd)
if ($launchBase -eq 'matlab') {
    $launchArgs = @('-batch', $statement) + $passthrough
} else {
    $launchArgs = @($statement) + $passthrough
}

# --- host-execution mode (MATLAB_LOCAL_DOCKER_IMAGE unset) ------------------
# MATLAB is installed on THIS Windows host: run the launch command directly, no
# docker. This is the exact Windows counterpart of the POSIX launcher's in-image branch
# (matlab_launcher.sh) — "in-image" and "host" are the same idea (MATLAB runs on
# the machine the action runs on); on Windows that machine is the dev host.
#
# The action's cwd is the execroot (codegen) or the wrapper's cwd is the runfiles
# root (tests), and the rules bake execroot-/runfiles-relative paths — which
# resolve natively against real Windows dirs here, with NO mount and NO path
# rewriting. That is why the docker path's /bazel/work mount + cross-drive
# junction handling are absent from this branch: on the host there is no
# host<->container boundary to bridge.
#
# Isolate MATLAB pref/tmp/log state under the action's own temp (never a fixed
# location) so parallel actions don't collide on locks ("MATLAB already running")
# and nothing leaks onto the host. Prefer TEST_TMPDIR (set for tests), else TEMP.
# Licensing is identical to every other path: the batch token arrives via the
# MLM_LICENSE_TOKEN env var already in this process's environment; the launcher
# never handles the value itself.
if ([string]::IsNullOrEmpty($env:MATLAB_LOCAL_DOCKER_IMAGE)) {
    $tempRoot = if ($env:TEST_TMPDIR) { $env:TEST_TMPDIR }
                elseif ($env:TEMP) { $env:TEMP }
                elseif ($env:TMP) { $env:TMP }
                else { $env:USERPROFILE }
    $workDir = Join-Path $tempRoot ("matlab_launcher." + $PID)
    $prefsDir = Join-Path $workDir 'prefs'
    $tmpDir   = Join-Path $workDir 'tmp'
    $logDir   = Join-Path $workDir 'log'
    New-Item -ItemType Directory -Force -Path $prefsDir, $tmpDir, $logDir | Out-Null
    $env:MATLAB_PREFDIR = $prefsDir
    $env:TMP = $tmpDir
    $env:TEMP = $tmpDir
    $env:MATLAB_LOG_DIR = $logDir

    # Resolve the launch command explicitly and fail loudly if absent — an opaque
    # 127 is worse than a clear message. It may be an absolute path
    # (MATLAB_LAUNCH_CMD set) or a bare name resolved on PATH. NOTE: a Bazel
    # *action* (simulink_codegen) runs under --incompatible_strict_action_env, which
    # strips PATH down to the system dirs, so a bare `matlab-batch`/`matlab.exe`
    # that works in your shell may NOT resolve here. If so, point MATLAB_LAUNCH_CMD
    # at the absolute matlab-batch.exe (or matlab.exe): pass
    # --action_env=MATLAB_LAUNCH_CMD=<path> for builds and
    # --test_env=MATLAB_LAUNCH_CMD=<path> for tests (or set it in a gitignored
    # user.bazelrc).
    if ($launchCmd -match '[\\/]') {
        if (-not (Test-Path -LiteralPath $launchCmd)) {
            [Console]::Error.WriteLine(
                'matlab_launcher: launch command not found at MATLAB_LAUNCH_CMD=' + $launchCmd)
            Remove-Item -Recurse -Force -LiteralPath $workDir -ErrorAction SilentlyContinue
            exit 1
        }
        $launchResolved = $launchCmd
    } else {
        $found = Get-Command $launchCmd -ErrorAction SilentlyContinue
        if (-not $found) {
            [Console]::Error.WriteLine(
                'matlab_launcher: launch command (' + $launchCmd + ') not found on ' +
                'PATH. A Bazel action runs with a stripped PATH; point ' +
                'MATLAB_LAUNCH_CMD at the absolute matlab-batch.exe (or matlab.exe) ' +
                'via --action_env=MATLAB_LAUNCH_CMD=<path> (builds) / ' +
                '--test_env=MATLAB_LAUNCH_CMD=<path> (tests).')
            Remove-Item -Recurse -Force -LiteralPath $workDir -ErrorAction SilentlyContinue
            exit 1
        }
        $launchResolved = $found.Source
    }

    try {
        # Invoke the launch command directly and propagate the exit code.
        # $launchArgs already carries the -batch flag when the command is the
        # `matlab` executable (vs matlab-batch, which takes the statement
        # positionally).
        & $launchResolved @launchArgs
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $workDir -ErrorAction SilentlyContinue
    }
    exit $code
}

# --- local-docker mode (MATLAB_LOCAL_DOCKER_IMAGE set) ----------------------
# MATLAB runs inside the pinned Linux image via `docker run`. Used by a Windows
# dev box that has no local MATLAB install (it drives the container instead).
#
# Resolve the `docker` CLI explicitly. This launcher runs in two contexts: under
# `bazel run`/`bazel test` (the client PATH has docker) AND as a Bazel *action*
# executable (simulink_codegen), whose PATH is stripped by
# --incompatible_strict_action_env — so a bare `docker` fails there
# ("not recognized"). Prefer PATH; else fall back to Docker Desktop's default CLI
# location. This is the Windows analogue of the fixed hermetic PATH the POSIX
# launcher exports. (WSL-CE-from-Windows is not targeted; see the mount note.)
$dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
if ($dockerCmd) {
    $dockerExe = $dockerCmd.Source
} else {
    # $env:ProgramFiles is also stripped from a Bazel action's env, so fall back
    # to the conventional install root when it is absent.
    $programFiles = if ($env:ProgramFiles) { $env:ProgramFiles } else { 'C:\Program Files' }
    $dockerExe = Join-Path $programFiles 'Docker\Docker\resources\bin\docker.exe'
    if (-not (Test-Path $dockerExe)) {
        [Console]::Error.WriteLine(
            'matlab_launcher: `docker` not found on PATH nor at the Docker Desktop ' +
            'default location (' + $dockerExe + '). Install Docker Desktop or put ' +
            'docker on PATH.')
        exit 1
    }
}

# Licensing mirrors the POSIX launcher exactly: the batch token reaches MATLAB
# through the MLM_LICENSE_TOKEN environment variable, forwarded into the
# container BY REFERENCE with `-e MLM_LICENSE_TOKEN` (name only — the value
# never appears on the command line, so it stays out of the process table). The
# token VALUE never enters the Bazel build graph. MATLAB_LOCAL_DOCKER_ENV_FILE
# stays a dev convenience for loading the token from a gitignored file; `-e` wins
# when both are present.
#
# Teardown: the fresh `--rm` container is both the isolation boundary and the
# cleanup mechanism — MATLAB pref/tmp/lock state lives inside it and is
# discarded on exit, so parallel runs never collide and nothing leaks onto the
# host.
$dockerArgs = @('run', '--rm')
if (-not [string]::IsNullOrEmpty($env:MATLAB_LOCAL_DOCKER_ENV_FILE)) {
    $dockerArgs += @('--env-file', $env:MATLAB_LOCAL_DOCKER_ENV_FILE)
}
# Forward the batch token by reference if present in the action env.
if (-not [string]::IsNullOrEmpty($env:MLM_LICENSE_TOKEN)) {
    $dockerArgs += @('-e', 'MLM_LICENSE_TOKEN')
}

# Alternative licensing (no batch token): MLM_LICENSE_FILE names either a network
# license manager (`port@host`) or a license file. matlab-batch has no token to
# consume then and falls through to standard MATLAB licensing, which reads
# MLM_LICENSE_FILE. Kept in lock-step with matlab_launcher.sh. Two sources, in
# precedence order — a value already in the env wins over the toolchain's:
#   1. MLM_LICENSE_FILE in the env (e.g. --env-file / --test_env) — forwarded BY
#      REFERENCE, mirroring the token (the value stays off the argv).
#   2. MATLAB_LOCAL_DOCKER_LICENSE_FILE from the toolchain
#      (--repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE). A `port@host` is passed
#      as-is; a host PATH is bind-mounted read-only under /opt/matlab/licenses
#      (the dir MATLAB scans) with MLM_LICENSE_FILE pointing at the in-container
#      path. A value with `@` and no path separator (`/` or `\`) is a server;
#      otherwise a file path.
if (-not [string]::IsNullOrEmpty($env:MLM_LICENSE_FILE)) {
    $dockerArgs += @('-e', 'MLM_LICENSE_FILE')
} elseif (-not [string]::IsNullOrEmpty($env:MATLAB_LOCAL_DOCKER_LICENSE_FILE)) {
    $lic = $env:MATLAB_LOCAL_DOCKER_LICENSE_FILE
    if ($lic.Contains('@') -and $lic -notmatch '[/\\]') {
        # Network license manager (port@host): pass through, no mount.
        $dockerArgs += @('-e', "MLM_LICENSE_FILE=$lic")
    } else {
        # License file on the host: mount read-only under the license dir MATLAB
        # scans and point MLM_LICENSE_FILE at the in-container path. The -v value
        # is a SINGLE array element — the embedded `D:` colon is not a separator.
        $licBase = Split-Path -Leaf $lic
        $dockerArgs += @('-v', "${lic}:/opt/matlab/licenses/${licBase}:ro",
                         '-e', "MLM_LICENSE_FILE=/opt/matlab/licenses/${licBase}")
    }
}

# Both a token and a file/server present: MATLAB tries the token first, so the
# file/server is dead config. Warn (don't fail) so the effective source is clear.
if ((-not [string]::IsNullOrEmpty($env:MLM_LICENSE_TOKEN)) -and
    ((-not [string]::IsNullOrEmpty($env:MLM_LICENSE_FILE)) -or
     (-not [string]::IsNullOrEmpty($env:MATLAB_LOCAL_DOCKER_LICENSE_FILE)))) {
    [Console]::Error.WriteLine(
        'matlab_launcher: both MLM_LICENSE_TOKEN and a license file/server are ' +
        'set; the token takes precedence and the license file/server is ignored.')
}
# Mount contract (/bazel/work): bind-mount the launcher's current working
# directory into the container at a FIXED workdir and cd there. This is what lets
# rules that bake file paths into the statement work in-container: every rule
# passes only cwd-relative paths (codegen: execroot-relative, action cwd =
# execroot; tests: runfiles-root-relative, wrapper cwd = runfiles root), and the
# mount makes that same tree visible at /bazel/work with the same relative layout
# — no OS-specific path rewriting anywhere. Kept in lock-step with
# matlab_launcher.sh (whose Linux execroot has no cross-drive symlinks, so it
# needs only this one mount). Mount the NATIVE Get-Location path: this targets
# Docker Desktop (the documented default), not WSL-CE-from-Windows. The -v value
# is a SINGLE array element — the embedded `D:` colon is not an arg separator.
$hostCwd = ((Get-Location).Path).TrimEnd('\')
# What gets bind-mounted, and where the container starts. Usually cwd itself at
# /bazel/work; the runfiles block below can widen the mount to the runfiles ROOT
# while keeping the workdir on the same logical directory.
$mountSrc = $hostCwd
$workDir = '/bazel/work'

# ONE EXCEPTION, in lock-step with matlab_launcher.sh: "wrapper cwd = runfiles
# root" holds for simulink_test/simulink_modeladvisor_test (rules/test.bzl cd's there) but
# NOT for matlab_run/matlab_test (rules/run.bzl resolves the launcher from the
# runfiles MANIFEST instead and deliberately does not cd). Bazel starts those in
# `<name>.runfiles\<MAIN repo>`, one level BELOW the root, so mounting cwd alone
# puts every OTHER repo's runfiles OUTSIDE the container — a statement handed an
# explicit cwd-relative path never notices, but one that DISCOVERS its data by
# walking the runfiles tree finds an empty tree, so a .m file staged under a
# SIBLING repo's runfiles directory never loads. So on a runfiles invocation mount
# the runfiles ROOT and start the container in the same logical subdirectory
# beneath it. RUNFILES_DIR/TEST_SRCDIR are set by `bazel run`/`test` and never by a
# build action (whose cwd is the execroot, not under any .runfiles), so requiring
# cwd to be at-or-under the root keeps build actions on the plain cwd mount.
$rfRoot = if ($env:RUNFILES_DIR) { $env:RUNFILES_DIR } else { $env:TEST_SRCDIR }
if ($rfRoot -and (Test-Path -LiteralPath $rfRoot -PathType Container)) {
    # Bazel may hand these over with forward slashes; normalize to native
    # separators so the prefix test is a plain case-insensitive string compare.
    $rfFull = ([System.IO.Path]::GetFullPath($rfRoot)).TrimEnd('\')
    $cwdLow = $hostCwd.ToLower()
    $rfLow = $rfFull.ToLower()
    if ($cwdLow -eq $rfLow -or $cwdLow.StartsWith($rfLow + '\')) {
        $mountSrc = $rfFull
        $workDir = '/bazel/work' + ($hostCwd.Substring($rfFull.Length) -replace '\\', '/')
        # `docker run` inherits no host environment, and these variables hold HOST
        # paths that do not exist in the container — forwarding them by reference
        # would hand MATLAB a path worse than absent. Re-point them at the mount.
        # TEST_WORKSPACE is a repo NAME, not a path, so it forwards by reference.
        # Scratch stays inside the container (discarded with it, like MATLAB's own
        # pref/tmp state) rather than mounting the host's test tmpdir.
        $dockerArgs += @('-e', 'RUNFILES_DIR=/bazel/work', '-e', 'TEST_SRCDIR=/bazel/work')
        if ($env:TEST_WORKSPACE) { $dockerArgs += @('-e', 'TEST_WORKSPACE') }
        if ($env:TEST_TMPDIR) { $dockerArgs += @('-e', 'TEST_TMPDIR=/tmp') }
        # Unlike scratch, Bazel's undeclared-outputs dir is read back (the advisor report),
        # so mount it at a fixed path and re-point the variable. Skipped unless it is a
        # drive path that can be created.
        $uoDir = $env:TEST_UNDECLARED_OUTPUTS_DIR
        try {
            if ($uoDir -match '^[A-Za-z]:[/\\]') {
                $uoDir = ([System.IO.Path]::GetFullPath($uoDir)).TrimEnd('\')
                [void][System.IO.Directory]::CreateDirectory($uoDir)
                $dockerArgs += @('-v', "${uoDir}:/bazel/undeclared_outputs",
                                 '-e', 'TEST_UNDECLARED_OUTPUTS_DIR=/bazel/undeclared_outputs')
            }
        } catch { }
    }
}
$dockerArgs += @('-v', "${mountSrc}:/bazel/work", '-w', $workDir)

# Cross-drive symlink forest (Windows only): a Bazel execroot on Windows is a
# tree of junctions/symlinks whose targets are ABSOLUTE host paths. The main
# repo's source packages appear as top-level junctions (-> the workspace dir,
# often on a DIFFERENT drive than the output base, e.g. cwd/output-base on C: but
# sources on D:), and each external repo is a junction under `external\` (-> the
# output base's `external\<repo>`). Docker Desktop rewrites those targets to
# `/mnt/host/<drive>/...`, so mounting only the root leaves them dangling and the
# container can't read the inputs. (Runfiles trees on Windows are real file COPIES,
# not links, so this loop finds nothing to do on the runfiles path above — it is the
# execroot that carries the forest.)
#
# So mount just the DIRECTORIES those junctions actually point to, READ-ONLY, at
# Docker Desktop's canonical `/mnt/host/<letter>/...` — NOT the whole drive. This
# narrows container-visible host state from an entire partition down to exactly
# the workspace package dirs plus this build's external repos. Outputs are
# unaffected: codegen writes execroot-relative paths under `bazel-out`, a REAL dir
# served by the read-WRITE /bazel/work mount above. (This is the one place the two
# launchers diverge, because only Windows has the cross-drive forest; no path
# rewriting is introduced beyond Docker Desktop's own /mnt/host rewrite.)
#
# The execroot holds these cross-drive junctions at exactly two layers: the top
# level (main-repo source packages) and `external\` (external repos). Enumerate
# both, collect each distinct junction TARGET directory, and mount it RO at its
# rewritten path. Deduplicated case-insensitively (Windows paths).
$roMounts = @{}
function Add-RoMount([string]$winPath) {
    if ([string]::IsNullOrEmpty($winPath)) { return }
    $p = $winPath.TrimEnd('\')
    if ($p -notmatch '^([A-Za-z]):(.*)$') { return }
    $key = $p.ToLower()
    if ($roMounts.ContainsKey($key)) { return }
    $letter = $Matches[1].ToLower()
    $rest = $Matches[2] -replace '\\', '/'
    $roMounts[$key] = @{ Host = $p; Container = "/mnt/host/${letter}${rest}" }
}
$linkRoots = @($mountSrc, (Join-Path $mountSrc 'external'))
foreach ($root in $linkRoots) {
    foreach ($child in Get-ChildItem -Force -LiteralPath $root -ErrorAction SilentlyContinue) {
        if (-not $child.LinkType) { continue }
        foreach ($target in @($child.Target)) { Add-RoMount $target }
    }
}
foreach ($m in $roMounts.Values) {
    $dockerArgs += @('-v', "$($m.Host):$($m.Container):ro")
}

$dockerArgs += @($env:MATLAB_LOCAL_DOCKER_IMAGE, $launchCmd)
$dockerArgs += $launchArgs

& $dockerExe @dockerArgs
exit $LASTEXITCODE
