# Copyright 2026 The MathWorks, Inc.

"""Platforms for the example consumer.

The module ships a TOOLCHAIN, not a platform — delivering the exec platform is
the consumer's job. This shows every shape a consumer needs:

  * a container platform carrying the digest-pinned MATLAB image + the MATLAB
    release constraint, for remote execution / container-backed local execution;
  * a GENERIC container platform carrying a digest-pinned build image and NO
    MATLAB release constraint, which is where compiling and linking happen;
  * a local-docker platform carrying only the release constraint (no image), for
    a developer whose launcher shells out to `docker run` on the host.

A TARGET platform is a different thing and is declared directly in BUILD.bazel
(`embedded_target_platform`): these four answer "where does the action run", that
one answers "what is the generated code for".

Keep RELEASE in sync with //:MODULE.bazel's matlab.toolchain(...).
"""

load("@matlab_toolchains//:platforms.bzl", "generic_exec_platform", "matlab_exec_platform")

# The one release all three MATLAB platforms declare.
RELEASE = "R2026a"

def example_platforms():
    # Container / in-image platform: the worker runs the action inside the image,
    # and the platform declares the release the version-gated toolchain needs.
    #
    # The digest below is a PLACEHOLDER showing the required shape (fully qualified,
    # digest-pinned). A container-backed executor matches `container-image` as an exact
    # string, so supply the image your workers advertise per site rather than editing
    # this line:
    #
    #     common --repo_env=MATLAB_CONTAINER_IMAGE=<registry>/<repo>@sha256:<digest>
    #
    # That replaces a declared image and cannot add one, so it leaves the two platforms
    # below alone.
    #
    # A local executor that never pulls — the Minikube deployment under
    # tools/minikube-buildbarn/ — takes a local image ID (`sha256:<id>`) here instead.
    # Pass the same value to the deploy script's `-MatlabImage` / `--matlab-image`.
    matlab_exec_platform(
        name = "matlab_container_platform",
        release = RELEASE,
        image = "docker.io/library/matlab-toolchain@sha256:0000000000000000000000000000000000000000000000000000000000000000",
        visibility = ["//visibility:public"],
    )

    # Generic build platform: where everything that is NOT a MATLAB action runs —
    # compiling the generated code, and any other ordinary build step. A MATLAB image is
    # not a C/C++ build environment, so that work needs its own exec platform. Bazel
    # resolves per target: a `simulink_codegen` target lands on the MATLAB platform, a
    # target that compiles its output lands here (`//codegen/counter:counter` and
    # `:counter_app` under `--config=remote`).
    #
    # This platform carries NO matlab_version constraint, which is what makes it
    # ineligible for MATLAB actions: the toolchain is version-gated.
    #
    # REGISTER IT FIRST in --extra_execution_platforms (see .bazelrc's `remote` config).
    # Bazel takes the first compatible platform, and a cc target is compatible with both
    # this and the MATLAB one; put the MATLAB platform first and every C/C++ action lands
    # on the MATLAB image with nothing to indicate it.
    #
    # The digest is a PLACEHOLDER. Supply yours per site rather than editing this line:
    #
    #     common --repo_env=GENERIC_CONTAINER_IMAGE=<registry>/<repo>@sha256:<digest>
    generic_exec_platform(
        name = "generic_container_platform",
        image = "docker.io/library/ubuntu@sha256:0000000000000000000000000000000000000000000000000000000000000000",
        visibility = ["//visibility:public"],
    )

    # Local-docker dev platform (Linux host / WSL): no container-image (the
    # launcher shells to `docker run` on the host), but it still declares the
    # release so the version-gated toolchain resolves instead of failing on a
    # plain host.
    matlab_exec_platform(
        name = "matlab_local_platform",
        release = RELEASE,
        visibility = ["//visibility:public"],
    )

    # Local-docker dev platform (native Windows host): same, plus the Windows OS
    # constraint so matlab_run emits a `.cmd` wrapper `bazel run` can exec (a
    # raw .sh fails with error 193). MATLAB still runs in the Linux image via
    # `docker run`; only the launcher runs on Windows.
    matlab_exec_platform(
        name = "matlab_local_windows_platform",
        release = RELEASE,
        constraint_values = [
            "@platforms//os:windows",
            "@platforms//cpu:x86_64",
        ],
        visibility = ["//visibility:public"],
    )
