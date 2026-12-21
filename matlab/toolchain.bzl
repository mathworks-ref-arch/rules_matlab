# Copyright 2026 The MathWorks, Inc.

"""The matlab_toolchain rule and MatlabToolchainInfo provider.

A real Bazel toolchain. Rules pull it with
`ctx.toolchains["//matlab:toolchain_type"].matlabinfo`.

MATLAB is provided as a digest-pinned container image. On the container/RBE path the
worker runs each action inside the image, `matlab-batch` is already on the in-image PATH,
and THE CONTAINER IMAGE LIVES ON THE EXEC PLATFORM, never on the toolchain. In
local-docker dev mode the launcher shells out to `docker run <local_docker_image>` on the
host, and the `matlab` module extension populates `local_docker_image` +
`local_docker_env_file` here. Rules never learn which mode produced the toolchain.

Naming: `local_docker_image` is ALWAYS the local-docker dev image, and mirrors the
`--repo_env=MATLAB_LOCAL_DOCKER_IMAGE` that overrides it. The container/RBE image is an
exec-platform property (`matlab_exec_platform(image = …)`), so an unqualified "image" is
unambiguous.
"""

load("//matlab:releases.bzl", "validate_content_addressed")

MatlabToolchainInfo = provider(
    doc = "Describes a resolved MATLAB installation and how to launch it.",
    fields = {
        "release": "string: e.g. \"R2026a\".",
        "launcher_windows": "struct or None: the launcher for a native-Windows exec " +
                            "platform (`matlab_launcher.ps1`), with `file` (the launcher " +
                            "File), `files_to_run` (its FilesToRunProvider) and " +
                            "`default_runfiles`. None when the toolchain has none.",
        "launcher_posix": "struct or None: the launcher for every other exec platform " +
                          "(the POSIX `matlab_launcher` sh_binary). Same fields as " +
                          "`launcher_windows`. None when the toolchain has none.",
        "tools": "struct: the extra exec-platform files staged for every launch, with " +
                 "`files` (their Files, in order, which `MATLAB_TOOLS` lists), " +
                 "`files_to_run` (a list of FilesToRunProvider, for an action's `tools`) " +
                 "and `runfiles` (for a `bazel run`/`test` wrapper).",
        "launch_cmd": "string: the launch command — matlab-batch or the " +
                      "matlab executable, a bare name or a full path. Empty => the " +
                      "launcher's own default, `matlab-batch` on its PATH. Flows into " +
                      "the launcher's MATLAB_LAUNCH_CMD env var.",
        "build_id": "string: an optional label for the MATLAB installation, for " +
                    "example a version stamp such as \"R2026a_u2\". Nothing reads it. " +
                    "It is added to the environment of every MATLAB build action " +
                    "(MATLAB_BUILD_ID), so changing it re-runs them. Empty (the " +
                    "default) => not added, and the action keys are unchanged.",
        "local_docker_image": "string: local-docker dev image (digest-pinned, " +
                              "or a local sha256 image ID). Non-empty ONLY in local-docker " +
                              "dev mode, where it drives the launcher's `docker run`; empty " +
                              "on the container/RBE path, where the container image lives on " +
                              "the exec platform.",
        "local_docker_env_file": "string: host path to a Docker --env-file " +
                                 "carrying MLM_LICENSE_TOKEN. When set, rules run MATLAB via " +
                                 "`docker run` on the host (local-docker dev mode); when " +
                                 "empty, MATLAB runs in-image (remote execution / container " +
                                 "exec platform).",
        "local_docker_license_file": "string: a license SOURCE for local-docker " +
                                     "dev mode, flowing to the container as MLM_LICENSE_FILE. Either " +
                                     "a network license manager `port@host` (set as-is, no mount) " +
                                     "or a host path to a license file (bind-mounted read-only under " +
                                     "/opt/matlab/licenses). Empty by default; a batch token " +
                                     "(MLM_LICENSE_TOKEN) takes precedence when both are present.",
        "local_docker_dynamic_user": "string: \"1\" => in local-docker dev mode " +
                                     "the launcher synthesizes a temp passwd/group for the runtime " +
                                     "uid/gid and bind-mounts it over /var/lib/extrausers " +
                                     "(dynamicUser image only). Empty => off. Flows into the " +
                                     "launcher's MATLAB_LOCAL_DOCKER_DYNAMIC_USER env var.",
        "local_docker_sandbox": "string: \"1\" => local-docker actions are left " +
                                "SANDBOXABLE (no `no-sandbox` execution requirement), so Bazel " +
                                "sandboxes them like any other action. Empty (the default) => " +
                                "tagged `no-sandbox`, since the Docker daemon has to bind-mount " +
                                "the action's cwd, which a sandbox moves under " +
                                "<output_base>/sandbox/... . Opt in only where the daemon can see " +
                                "that path: a local dockerd on the same kernel. Unlike the sibling " +
                                "fields this one is read at ANALYSIS time and never passed to the " +
                                "launcher.",
    },
)

def _matlab_toolchain_impl(ctx):
    # Validated here as well as in the module extension and platform helper, all three
    # through the one validator, so a direct instantiation of this public rule cannot slip
    # a floating tag past. An empty local_docker_image is the container path, where the
    # image lives on the exec platform.
    local_docker_image = ctx.attr.local_docker_image
    if local_docker_image:
        validate_content_addressed(local_docker_image, "matlab_toolchain(local_docker_image)")

    # Either launcher may be omitted, but not both. The toolchain does not choose between
    # them: `resolve_launcher` in //matlab/rules/internal:launcher.bzl picks by the
    # consumer's exec platform, and explains why a `select()` here cannot.
    if not ctx.attr.launcher_windows and not ctx.attr.launcher_posix:
        fail("matlab_toolchain: set launcher_posix, launcher_windows, or both.")

    matlabinfo = MatlabToolchainInfo(
        release = ctx.attr.release,
        launcher_windows = _launcher(ctx.attr.launcher_windows),
        launcher_posix = _launcher(ctx.attr.launcher_posix),
        tools = struct(
            files = ctx.files.tools,
            files_to_run = [t[DefaultInfo].files_to_run for t in ctx.attr.tools],
            runfiles = ctx.runfiles(files = ctx.files.tools).merge_all(
                [t[DefaultInfo].default_runfiles for t in ctx.attr.tools],
            ),
        ),
        launch_cmd = ctx.attr.launch_cmd,
        build_id = ctx.attr.build_id,
        local_docker_image = local_docker_image,
        local_docker_env_file = ctx.attr.local_docker_env_file,
        local_docker_license_file = ctx.attr.local_docker_license_file,
        local_docker_dynamic_user = ctx.attr.local_docker_dynamic_user,
        local_docker_sandbox = ctx.attr.local_docker_sandbox,
    )
    return [platform_common.ToolchainInfo(matlabinfo = matlabinfo)]

def _launcher(target):
    """What a rule needs to run `target`, or None when it is unset."""
    if not target:
        return None
    default = target[DefaultInfo]
    return struct(
        file = default.files_to_run.executable,
        files_to_run = default.files_to_run,
        default_runfiles = default.default_runfiles,
    )

matlab_toolchain = rule(
    implementation = _matlab_toolchain_impl,
    attrs = {
        "release": attr.string(mandatory = True, doc = "MATLAB release, e.g. R2026a."),
        "launch_cmd": attr.string(
            doc = "The launch command — the matlab-batch helper OR the matlab " +
                  "executable, a bare name or a full path. Empty (the default) " +
                  "leaves it to the launcher, which runs `matlab-batch` from its " +
                  "PATH. The launcher adds -batch when the base name is `matlab`. " +
                  "Flows into the launcher's MATLAB_LAUNCH_CMD.",
        ),
        "build_id": attr.string(
            doc = "Optional label for the installation, e.g. a version stamp. " +
                  "Nothing reads it; it is added to the environment of every " +
                  "MATLAB build action, so changing it re-runs them. Use it when " +
                  "the installation changes but the release and launch command " +
                  "do not (an in-place update). Empty => not added.",
        ),
        "local_docker_image": attr.string(
            doc = "Local-docker dev image for the launcher's `docker run` " +
                  "(digest-pinned, or a local sha256 image ID). Mirrors " +
                  "--repo_env=MATLAB_LOCAL_DOCKER_IMAGE. Empty on the " +
                  "container/RBE path, where the container image is on the exec " +
                  "platform.",
        ),
        "local_docker_env_file": attr.string(
            doc = "Host path to a Docker --env-file with MLM_LICENSE_TOKEN. " +
                  "Set => local-docker dev mode; empty => in-image.",
        ),
        "local_docker_dynamic_user": attr.string(
            doc = "\"1\" => in local-docker dev mode the launcher synthesizes a " +
                  "temp passwd/group for the runtime uid/gid and bind-mounts it " +
                  "over /var/lib/extrausers (dynamicUser image only). Mirrors " +
                  "--repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER. Empty => off.",
        ),
        "local_docker_sandbox": attr.string(
            doc = "\"1\" => do NOT tag local-docker MATLAB actions `no-sandbox`, " +
                  "letting Bazel sandbox them. Mirrors " +
                  "--repo_env=MATLAB_LOCAL_DOCKER_SANDBOX. Empty (default) => " +
                  "tagged `no-sandbox`, since a sandbox puts the action's cwd " +
                  "somewhere the Docker daemon may not be able to bind-mount. " +
                  "Safe to enable with a local dockerd on the same kernel " +
                  "(Linux, WSL). Affects sandboxing only: local-docker actions " +
                  "carry `no-remote-exec` either way, and neither value " +
                  "restricts remote caching.",
        ),
        "local_docker_license_file": attr.string(
            doc = "Local-docker license source, surfaced to the container as " +
                  "MLM_LICENSE_FILE. Either a network license manager `port@host` " +
                  "(passed as-is) or a host path to a license file (bind-mounted " +
                  "read-only under /opt/matlab/licenses). Mirrors " +
                  "--repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE. A batch token wins " +
                  "when both it and this are set.",
        ),
        "launcher_windows": attr.label(
            executable = True,
            cfg = "exec",
            allow_files = True,
            doc = "Launcher wrapper invoking matlab-batch on a native-Windows exec " +
                  "platform (the matlab_launcher.ps1 script). Set this, " +
                  "`launcher_posix`, or both; the consuming rule picks the one its " +
                  "own exec platform can run, and fails analysis if it is unset.",
        ),
        "launcher_posix": attr.label(
            executable = True,
            cfg = "exec",
            allow_files = True,
            doc = "Launcher wrapper invoking matlab-batch on any other exec " +
                  "platform (the POSIX sh_binary). Set this, `launcher_windows`, " +
                  "or both; the consuming rule picks the one its own exec platform " +
                  "can run, and fails analysis if it is unset.",
        ),
        "tools": attr.label_list(
            cfg = "exec",
            allow_files = True,
            doc = "Extra files MATLAB needs at run time, e.g. runtime libraries, " +
                  "built for the exec platform and staged for every launch: as " +
                  "inputs of each MATLAB action and in each `bazel run`/`test` " +
                  "wrapper's runfiles. The launcher gets their paths in " +
                  "MATLAB_TOOLS; the stock launchers do not read it. To " +
                  "vary them by OS, put the `select()` inside a listed target; one " +
                  "on this attribute resolves against the target platform.",
        ),
    },
    doc = "Registers a MATLAB installation as a Bazel toolchain.",
)
