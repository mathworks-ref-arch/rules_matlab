# Copyright 2026 The MathWorks, Inc.

"""Shared hermetic-action helper for the MATLAB build-action rules.

`run_matlab_action` is the launcher -> MATLAB action seam that `simulink_codegen` and
`matlab_build` share: the toolchain env dict, the `ps1`-vs-POSIX executable/`.cmd`
selection (reusing `windows.bzl`), the input `depset`, and the
`ctx.actions.run(..., use_default_shell_env = False, toolchain =
"//matlab:toolchain_type")` call. One place, so the explicit-environment contract and
the Windows error-193 handling exist exactly once.

This is the ACTION seam (a cached `bazel build` step), distinct from the wrapper SCRIPT
that `matlab_run` / `matlab_test` emit for `bazel run` / `bazel test`.
"""

load("//matlab/rules/internal:launcher.bzl", "resolve_launcher", "tools_action_env")
load("//matlab/rules/internal:windows.bzl", "cmd_escape", "powershell_invoke_line")

def run_matlab_action(
        ctx,
        *,
        toolchain,
        statement,
        direct_inputs,
        outputs,
        mnemonic,
        progress_message):
    """Declare one hermetic MATLAB action that runs `statement` (argv[1]).

    Args:
      ctx: the rule context. The rule must carry `launcher.bzl`'s `EXEC_OS_ATTR`,
        which is what picks the launcher.
      toolchain: the resolved `MatlabToolchainInfo` (`release`, its launchers,
        `tools`, `launch_cmd`, `local_docker_image`, `local_docker_env_file`).
      statement: the fully-expanded MATLAB statement string to run.
      direct_inputs: list[File] staged as direct action inputs (srcs, runner,
        model, ...). The launcher and the toolchain's `tools` are added as tools.
      outputs: list[File] the action declares (regular files and/or a tree
        artifact from `declare_directory`).
      mnemonic: action mnemonic, e.g. "MatlabCodegen" / "MatlabBuild".
      progress_message: the action's progress message.
    """

    # Chosen by the platform that will RUN this action, not by the target platform.
    launcher = resolve_launcher(ctx, toolchain)

    # Toolchain-provided provisioning: empty on the container/RBE path (the image lives
    # on the exec platform), set for local-docker dev mode. The launch command flows in
    # on every path.
    #
    # MLM_LICENSE_TOKEN IS NEVER BAKED IN. A hermetic action reaches its license via an
    # installed license (host), the --env-file / license-file (local-docker), or a
    # worker-side secret store (RBE) — never via --action_env, which
    # `use_default_shell_env = False` below does not read anyway.
    # MATLAB_LOCAL_DOCKER_LICENSE_FILE carries a non-secret license SOURCE (a port@host
    # server, or a host path the launcher bind-mounts), so unlike the token it can be
    # baked in.
    #
    # MATLAB_RELEASE is here for the ACTION KEY, not for the launcher — nothing
    # downstream reads it. `launch_cmd` is often the bare name `matlab`, which is
    # byte-identical across releases, so without this a toolchain re-pointed from R2026a
    # to R2026b would change no key input and Bazel would serve generated code from the
    # OLD release. `env` is part of the key by construction, so the release cannot be in
    # the environment and out of the key.
    env = {
        "MATLAB_RELEASE": toolchain.release,
        "MATLAB_LAUNCH_CMD": toolchain.launch_cmd,
        "MATLAB_LOCAL_DOCKER_IMAGE": toolchain.local_docker_image,
        "MATLAB_LOCAL_DOCKER_ENV_FILE": toolchain.local_docker_env_file,
        "MATLAB_LOCAL_DOCKER_LICENSE_FILE": toolchain.local_docker_license_file,
        "MATLAB_LOCAL_DOCKER_DYNAMIC_USER": toolchain.local_docker_dynamic_user,
    }
    env.update(tools_action_env(launcher))

    # MATLAB_BUILD_ID is the same kind of key input, and again nothing reads it: an
    # optional label that moves the key when the installation changes but the release
    # and launch command do not. Left out when empty, so existing keys do not move.
    if toolchain.build_id:
        env["MATLAB_BUILD_ID"] = toolchain.build_id

    # Execution requirements, and ONLY in local-docker dev mode, where the launcher
    # shells out to a SIBLING `docker run` and bind-mounts the action's cwd into the
    # container at /bazel/work. On the container/RBE and host paths (both leave
    # local_docker_image empty) MATLAB runs in-process with no sibling mount, so nothing
    # is added and sandboxing and remote execution stay enabled.
    #
    # `no-sandbox` IS THE DEFAULT AND `local_docker_sandbox = "1"`
    # (--repo_env=MATLAB_LOCAL_DOCKER_SANDBOX=1) IS THE OPT-IN. Under a sandbox the cwd
    # moves to <output_base>/sandbox/..., which the daemon can serve only if it shares a
    # kernel and filesystem view with Bazel: a local dockerd on Linux or inside WSL does,
    # a daemon over TCP does not, and neither does Docker Desktop unless the output base
    # lies in a shared folder. Starlark cannot tell which case it is in, so the default
    # is the answer that is correct everywhere. What makes the opt-in safe is the loop in
    # the launcher that gives each escaping symlink its own
    # `-v target:/bazel/work/rel:ro`; without it a sandbox here fails with
    # `Previously accessible file /bazel/work/... is now inaccessible`.
    #
    # HAVING AN IMAGE DOES NOT IMPLY BEING SANDBOXABLE, so the two conditions cannot be
    # collapsed: `local_docker_image` describes THE BUILD, `local_docker_sandbox`
    # describes YOUR DAEMON. Only the reverse implication holds, and extensions.bzl
    # enforces it — the sandbox var without MATLAB_LOCAL_DOCKER fails at load time.
    #
    # `no-remote-exec` HOLDS UNCONDITIONALLY on this path, sandbox or not: no worker can
    # reach your local Docker daemon. It is the narrow tag, NOT the `no-remote` shorthand,
    # which would also mean `no-remote-cache`.
    #
    # REMOTE CACHING IS NEVER RESTRICTED HERE, and must NOT be gated on the sandbox:
    # Starlark cannot see whether a sandbox will actually run, since `--spawn_strategy` and
    # `--strategy` are invisible at analysis time — `--strategy=MatlabBuild=local` yields an
    # unenforced action carrying no tag either way. A client that does not enforce sets
    # `--noremote_upload_local_results` instead.
    #
    # A --disk_cache serves every path regardless (Bazel classifies a disk cache as
    # local), and non-MATLAB actions in the same build are untagged throughout.
    #
    # THE PROPERTIES ARE SPELLED OUT rather than using `local: "1"`, which additionally
    # implies `no-cache` and would make every MATLAB action re-run instead of taking a
    # cache hit. The image is digest-pinned and part of `env` above, so it is already in
    # the action key — a cache entry is reusable only by a build whose image digest
    # matches. A CROSS-MACHINE hit needs more: `env` also carries absolute host paths
    # (MATLAB_LOCAL_DOCKER_ENV_FILE / _LICENSE_FILE), so two developers share entries only
    # on a fleet that agrees on those paths.
    execution_requirements = None
    if toolchain.local_docker_image:
        execution_requirements = {"no-remote-exec": "1"}
        if toolchain.local_docker_sandbox != "1":
            execution_requirements["no-sandbox"] = "1"

    # On a native-Windows exec platform the launcher is `matlab_launcher.ps1`, which
    # Windows cannot exec as an action executable (error 193), so a tiny `.cmd` invokes it
    # via `powershell -File`. An action's cwd is the execroot and the launcher is a staged
    # input, so the `.cmd` uses its exec path directly (Windows accepts `/` separators).
    # The name is keyed off both the target and the mnemonic, so two rules — or one target
    # making two helper calls — never collide.
    if launcher.is_windows:
        wrapper = ctx.actions.declare_file(ctx.label.name + "_" + mnemonic + ".cmd")
        ctx.actions.write(
            output = wrapper,
            is_executable = True,
            content = "\r\n".join([
                "@echo off",
                "setlocal",
                powershell_invoke_line(launcher.file.path, cmd_escape(statement)),
                "exit /b %ERRORLEVEL%",
                "",
            ]),
        )
        executable = wrapper

        # The `.cmd` is the executable now, so the launcher is staged as a tool.
        tools = [launcher.files_to_run] + launcher.tools
        arguments = []
    else:
        # The FilesToRunProvider rather than the File, so the launcher's runfiles come too.
        executable = launcher.files_to_run
        tools = launcher.tools
        arguments = [statement]

    ctx.actions.run(
        executable = executable,
        arguments = arguments,
        inputs = direct_inputs,
        outputs = outputs,
        tools = tools,
        env = env,
        mnemonic = mnemonic,
        progress_message = progress_message,
        execution_requirements = execution_requirements,
        use_default_shell_env = False,  # explicit env only; no inherited host PATH
        toolchain = "//matlab:toolchain_type",
    )
