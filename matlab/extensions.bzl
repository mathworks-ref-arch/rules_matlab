# Copyright 2026 The MathWorks, Inc.

"""The `matlab` module extension.

Exposes the `matlab.toolchain(...)` tag and generates the hub repo
`@matlab_toolchains`. Releases are open-ended: the hub is generated from exactly
the releases the consumer configures, and declares

  * `//constraints:<release>` — a `matlab_version` `constraint_value` per
    configured release (the SETTING lives in @rules_matlab//matlab/constraints);
  * `//:matlab_toolchain_impl_<release>` + `//:matlab_toolchain_<release>` — a
    `matlab_toolchain` and its version-gated `toolchain()` registration per
    release; and
  * `//:platforms.bzl` — `matlab_exec_platform(...)`, wired to those constraints
    and validated against the configured release set, plus
    `generic_exec_platform(...)` for the non-MATLAB image that compiles and links
    generated code.

Call `matlab.toolchain(...)` once per release. `register_toolchains(
"@matlab_toolchains//:all")` registers them all and Bazel picks one per target via
the version gate, so a multi-release build (some targets on R2025a, others on
R2026a) resolves automatically.

Each generated toolchain is VERSION-GATED: its `exec_compatible_with` names
`@matlab_toolchains//constraints:<release>`, so a named exec platform carrying the
matching `matlab_version` value is required to run MATLAB actions (a constraint
cannot come from `exec_properties`), and a generic platform can never run them.

The module ships TOOLCHAINS, not an exec platform. Build the platform — and with it
the `container-image` binding that selects the MATLAB image on remote execution —
using the generated helper:

    load("@matlab_toolchains//:platforms.bzl", "matlab_exec_platform")

`--repo_env=MATLAB_CONTAINER_IMAGE` substitutes the image per site without that
declaration being edited. It replaces a declared image and never adds one, so a
platform that omits `image` stays a non-container platform.
`--repo_env=GENERIC_CONTAINER_IMAGE` does the same for `generic_exec_platform`.
"""

load("//matlab:releases.bzl", "normalize_release", "validate_content_addressed")

def _matlab_toolchains_repo_impl(repository_ctx):
    specs = json.decode(repository_ctx.attr.toolchains_json)
    local_docker = repository_ctx.attr.local_docker == "1"
    local_docker_image_override = repository_ctx.attr.local_docker_image
    local_docker_dynamic_user = repository_ctx.attr.local_docker_dynamic_user
    local_docker_sandbox = repository_ctx.attr.local_docker_sandbox
    launch_cmd_override = repository_ctx.attr.launch_cmd
    build_id_override = repository_ctx.attr.build_id

    # Two images, two mechanisms.
    #
    # The CONTAINER image lives on the EXEC PLATFORM (matlab_exec_platform(image =
    # ...)), never on the toolchain: the executor reads it as a platform exec
    # property, which a toolchain provider cannot supply, and the launcher then runs
    # matlab-batch in-image without touching `docker`. It is threaded through here as
    # container_image only so --repo_env=MATLAB_CONTAINER_IMAGE can substitute it per
    # site — a .bzl macro cannot read the environment, only a module extension can.
    # See _PLATFORMS_BZL_TEMPLATE.
    #
    # The LOCAL-DOCKER image must reach the LAUNCHER, which in local-docker dev mode
    # (--repo_env=MATLAB_LOCAL_DOCKER=1) shells out to `docker run <image> --env-file
    # <env_file>` on the bare host and cannot read an exec property. Two sources per
    # release, in precedence order:
    #   1. --repo_env=MATLAB_LOCAL_DOCKER_IMAGE — machine-local override (gitignored
    #      user.bazelrc); the only place an un-pushed local image ID can live.
    #   2. matlab.toolchain(local_docker_image = …) — the committed per-release
    #      default for the repository (a pushed registry digest).
    # Ignored on the container path, where the launcher runs in-image.

    tc_entries = []
    constraint_entries = []
    platform_map_entries = []

    for spec in specs:
        release = spec["release"]
        local_docker_env_file = spec["local_docker_env_file"]
        local_docker_license_file = spec["local_docker_license_file"]
        local_docker_image = spec["local_docker_image"]
        suffix = normalize_release(release)

        # Resolve the local-docker image: repo-env override wins over the
        # per-release local_docker_image attr. Only matters in local-docker mode.
        tc_image = ""
        if local_docker:
            tc_image = local_docker_image_override or local_docker_image
            if not tc_image:
                fail("MATLAB_LOCAL_DOCKER=1 but no local-docker image for " +
                     "release '{}'. Set matlab.toolchain(local_docker_image = ...) ".format(release) +
                     "for it, or --repo_env=MATLAB_LOCAL_DOCKER_IMAGE=<digest-pinned reference>.")
            source = "MATLAB_LOCAL_DOCKER_IMAGE" if local_docker_image_override else "matlab.toolchain(local_docker_image)"
            validate_content_addressed(tc_image, source)

        tc_env_file = local_docker_env_file if local_docker else ""

        # Dynamic-user mode is a local-docker-only launcher behavior; empty on the
        # container/RBE path, where the worker runs the action in-image.
        tc_dynamic_user = local_docker_dynamic_user if local_docker else ""

        # Whether local-docker actions stay sandboxable. Also local-docker-only, but
        # for the opposite reason: off that path action.bzl applies no `no-sandbox`
        # tag in the first place, so there is nothing for this to suppress.
        tc_sandbox = local_docker_sandbox if local_docker else ""

        # Alternative license source (network license manager or a license file),
        # surfaced to the container as MLM_LICENSE_FILE. Like the env-file it is a
        # machine-local dev concern, so local-docker mode only.
        tc_license_file = local_docker_license_file if local_docker else ""

        # The launch command. --repo_env=MATLAB_LAUNCH_CMD (e.g. an absolute
        # matlab-batch.exe / matlab.exe for host execution) wins; otherwise empty, and
        # the launcher runs `matlab-batch` from the in-image PATH. Unlike the docker
        # vars this applies on EVERY path: host execution needs an absolute launch
        # command because a Bazel action's PATH is stripped
        # (--incompatible_strict_action_env), and the codegen action's hermetic env
        # (use_default_shell_env = False) gets it only through the toolchain.
        launch_cmd = launch_cmd_override

        # The optional build id: --repo_env=MATLAB_BUILD_ID wins over the committed
        # matlab.toolchain(build_id). Nothing reads it; it only reaches the action env,
        # so changing it changes the action key (see action.bzl).
        build_id = build_id_override or spec["build_id"]

        constraint_entries.append(_CONSTRAINT_ENTRY_TEMPLATE.format(suffix = suffix))
        tc_entries.append(_TOOLCHAIN_ENTRY_TEMPLATE.format(
            suffix = suffix,
            release = release,
            tc_launch_cmd = launch_cmd,
            tc_build_id = build_id,
            tc_image = tc_image,
            tc_env_file = tc_env_file,
            tc_license_file = tc_license_file,
            tc_dynamic_user = tc_dynamic_user,
            tc_sandbox = tc_sandbox,
        ))
        platform_map_entries.append(
            '    "{suffix}": Label("//constraints:{suffix}"),'.format(suffix = suffix),
        )

    repository_ctx.file("WORKSPACE", "")
    repository_ctx.file("BUILD.bazel", _HUB_HEADER + "".join(tc_entries))
    repository_ctx.file(
        "constraints/BUILD.bazel",
        _CONSTRAINTS_HEADER + "".join(constraint_entries),
    )
    repository_ctx.file(
        "platforms.bzl",
        _PLATFORMS_BZL_TEMPLATE.format(
            release_constraints = "\n".join(platform_map_entries),
            container_image = repository_ctx.attr.container_image,
            generic_image = repository_ctx.attr.generic_image,
        ),
    )

_HUB_HEADER = """\
# Generated by the `matlab` module extension (@rules_matlab//matlab:extensions.bzl).
# Do not edit.
#
# One matlab_toolchain + toolchain() pair per configured release. No target is named
# `all`, so `register_toolchains("@matlab_toolchains//:all")` registers every release
# without the target name shadowing the `:all` wildcard.
#
# The container image the worker runs the action inside, AND the matlab_version
# constraint each toolchain is gated on, both come from the consumer's exec platform
# (build one with the generated @matlab_toolchains//:platforms.bzl helper). The
# toolchain's local_docker_image/local_docker_env_file are populated ONLY in
# local-docker dev mode, where they drive the launcher's `docker run` branch
# (local_docker_image from --repo_env=MATLAB_LOCAL_DOCKER_IMAGE or the per-release
# matlab.toolchain(local_docker_image = ...), the env var winning); empty otherwise,
# where the worker runs the action in-image and a secret store supplies
# MLM_LICENSE_TOKEN.
load("@rules_matlab//matlab:toolchain.bzl", "matlab_toolchain")

package(default_visibility = ["//visibility:public"])
"""

_TOOLCHAIN_ENTRY_TEMPLATE = """
matlab_toolchain(
    name = "matlab_toolchain_impl_{suffix}",
    release = "{release}",
    launch_cmd = "{tc_launch_cmd}",
    build_id = "{tc_build_id}",
    local_docker_image = "{tc_image}",
    local_docker_env_file = "{tc_env_file}",
    local_docker_license_file = "{tc_license_file}",
    local_docker_dynamic_user = "{tc_dynamic_user}",
    local_docker_sandbox = "{tc_sandbox}",
    # BOTH launchers, unconditionally: the PowerShell script for a Windows exec
    # platform and the POSIX sh_binary for any other. Each consuming rule decides
    # which one runs, from a probe in its own exec configuration.
    #
    # Deliberately NOT a select(). A select() is evaluated in the configuration of the
    # target that contains it — this one — and `cfg = "exec"` on the attribute
    # transitions the resolved DEPENDENCY without moving the select, so it would
    # answer for the TARGET platform: a native-Windows host building for a non-Windows
    # target platform would get the POSIX launcher, and every MATLAB action would die
    # before MATLAB starts (exit 127).
    launcher_windows = "@rules_matlab//matlab/private/launcher:matlab_launcher_ps1",
    launcher_posix = "@rules_matlab//matlab/private/launcher:matlab_launcher",
)

# Version-gated ONLY: exec_compatible_with names the matlab_version constraint, so
# this toolchain resolves ONLY against an exec platform that declares the same
# release (e.g. one built by matlab_exec_platform(release=...)). In a multi-release
# build this is how Bazel picks.
#
# The OS is deliberately NOT constrained. The exec platform's OS says where the
# ACTION runs: Linux on the container/RBE and Linux local-docker paths; the Windows
# host in native-Windows local-docker mode, where the launcher shells out to `docker
# run` and MATLAB itself still runs in the Linux image. Pinning os:linux here would
# wrongly exclude that Windows host. The matlab_version constraint remains the real
# gate — a generic host platform without it still cannot resolve a MATLAB toolchain.
toolchain(
    name = "matlab_toolchain_{suffix}",
    exec_compatible_with = [
        "//constraints:{suffix}",
    ],
    toolchain = ":matlab_toolchain_impl_{suffix}",
    toolchain_type = "@rules_matlab//matlab:toolchain_type",
)
"""

_CONSTRAINTS_HEADER = """\
# Generated by the `matlab` module extension. Do not edit.
#
# One matlab_version constraint_value per configured release. The SETTING lives in
# @rules_matlab//matlab/constraints (a stable anchor); the VALUES are minted here
# from exactly the releases the consumer configured, so releases are open-ended.
package(default_visibility = ["//visibility:public"])
"""

_CONSTRAINT_ENTRY_TEMPLATE = """
constraint_value(
    name = "{suffix}",
    constraint_setting = "@rules_matlab//matlab/constraints:matlab_version",
)
"""

# Generated exec-platform helper. Lives in the hub repo because it references the
# hub-local `//constraints:<release>` values — a .bzl inside rules_matlab cannot name
# @matlab_toolchains. Validates `release` against the CONFIGURED set.
_PLATFORMS_BZL_TEMPLATE = '''\
"""Exec-platform helpers for rules_matlab (generated — do not edit).

    load("@matlab_toolchains//:platforms.bzl", "matlab_exec_platform", "generic_exec_platform")

`matlab_exec_platform` declares an execution platform that can run a version-gated
MATLAB toolchain: it stamps the `matlab_version` constraint for `release` (so the
toolchain resolves here) and, when an `image` is given, the `container-image` exec
property (so a container-backed worker runs the action inside it).

`generic_exec_platform` declares the counterpart for everything that is NOT MATLAB
— chiefly compiling and linking the generated C/C++. It carries NO `matlab_version`
constraint, which is what keeps MATLAB actions off it.
"""

load("@rules_matlab//matlab:releases.bzl", "normalize_release", "validate_content_addressed")

# Minted from the releases configured via matlab.toolchain(...). A release absent
# here has no toolchain, so a platform naming it could never resolve one — fail
# loudly instead.
_RELEASE_CONSTRAINTS = {{
{release_constraints}
}}

# Per-site substitute for the `image` argument, from
# --repo_env=MATLAB_CONTAINER_IMAGE; empty string when unset. Baked in at extension
# eval time because a .bzl macro cannot read the environment, which is how a site
# value reaches a committed platform declaration without editing it.
#
# Substituting it DOES change the action key — container-image is an exec property,
# and exec properties are part of the action. A different image must miss the cache
# rather than serve code built by a different MATLAB. Nothing secret is involved: an
# image reference is not a credential.
_CONTAINER_IMAGE_OVERRIDE = "{container_image}"

# The same mechanism for the generic (non-MATLAB) platform, from
# --repo_env=GENERIC_CONTAINER_IMAGE. A SEPARATE variable, because the two images are
# unrelated: one must have MATLAB, the other a C compiler and headers.
_GENERIC_IMAGE_OVERRIDE = "{generic_image}"

def matlab_exec_platform(name, release, image = None, constraint_values = None, exec_properties = None, visibility = None):
    """Declare an exec platform for a configured MATLAB release.

    Args:
      name: platform target name.
      release: MATLAB release this platform provides (e.g. "R2026a"). Must be a
        release configured via matlab.toolchain(...), or the macro fails loudly.
      image: fully-qualified, digest-pinned image reference (…@sha256:… or a local
        sha256:… id). When set, the platform carries the `container-image` exec
        property so a container-backed worker runs the action inside it. This is the
        ONLY place the container image is declared — the toolchain does not carry it.
        Omit for a local-docker or in-image platform.
        `--repo_env=MATLAB_CONTAINER_IMAGE` REPLACES this value per site; it cannot
        introduce one where this is omitted.
      constraint_values: base constraints; defaults to Linux/x86_64. The release
        constraint is always appended.
      exec_properties: extra exec properties merged over the container defaults.
      visibility: target visibility.
    """
    norm = normalize_release(release)
    if norm not in _RELEASE_CONSTRAINTS:
        fail("matlab_exec_platform: release '{{}}' is not configured. ".format(release) +
             "Configured releases: {{}}. Add a matlab.toolchain(release = ...) ".format(
                 sorted(_RELEASE_CONSTRAINTS.keys()),
             ) + "for it in MODULE.bazel.")
    version_constraint = _RELEASE_CONSTRAINTS[norm]

    base = list(constraint_values) if constraint_values else ["@platforms//os:linux", "@platforms//cpu:x86_64"]
    if version_constraint not in base:
        base = base + [version_constraint]

    props = {{}}
    if image:
        # The override REPLACES a declared image; it never ADDS one to a platform that
        # omitted it. `image = None` means "this is not a container platform", which
        # the local-docker platforms rely on — stamping a Linux `container-image` and
        # `OSFamily` onto a platform whose action runs on the host is wrong, and a
        # single env var would do it to every platform in the build at once.
        image_source = "matlab_exec_platform(image)"
        if _CONTAINER_IMAGE_OVERRIDE:
            image = _CONTAINER_IMAGE_OVERRIDE
            image_source = "--repo_env=MATLAB_CONTAINER_IMAGE"
        # Named source, so a malformed value blames whichever place supplied it.
        validate_content_addressed(image, image_source)
        props["container-image"] = "docker://" + image
        props["OSFamily"] = "Linux"
    if exec_properties:
        props.update(exec_properties)

    native.platform(
        name = name,
        constraint_values = base,
        exec_properties = props,
        visibility = visibility or ["//visibility:public"],
    )

def generic_exec_platform(name, image = None, constraint_values = None, exec_properties = None, visibility = None):
    """Declare a non-MATLAB exec platform, for compiling and linking generated code.

    Bazel resolves an execution platform PER TARGET, so a `simulink_codegen` target
    lands on a MATLAB platform while a target that compiles its output lands here —
    in an image with a C compiler and headers rather than MATLAB.

    Register this platform BEFORE the MATLAB one:

        common:remote --extra_execution_platforms=//:generic_platform,//:matlab_platform

    Order is load-bearing. A `cc_library` is compatible with both platforms — nothing
    about it demands MATLAB — so Bazel takes the first one that matches. Reverse the
    order and every C/C++ action lands on the MATLAB image, silently, with no error to
    point at. The reverse mistake cannot happen: a MATLAB target requires the
    `matlab_version` constraint, which this platform does not carry.

    Args:
      name: platform target name.
      image: fully-qualified, digest-pinned image reference. When set, the platform
        carries the `container-image` exec property, so a container-backed worker
        runs the action inside it. `--repo_env=GENERIC_CONTAINER_IMAGE` REPLACES
        this value per site; like the MATLAB one it cannot introduce an image where
        this is omitted. Omit it for a platform whose actions run on the host.
      constraint_values: base constraints; defaults to Linux/x86_64. No
        `matlab_version` constraint is added — that absence is the point.
      exec_properties: extra exec properties merged over the container defaults.
      visibility: target visibility.
    """
    props = {{}}
    if image:
        image_source = "generic_exec_platform(image)"
        if _GENERIC_IMAGE_OVERRIDE:
            image = _GENERIC_IMAGE_OVERRIDE
            image_source = "--repo_env=GENERIC_CONTAINER_IMAGE"
        validate_content_addressed(image, image_source)
        props["container-image"] = "docker://" + image
        props["OSFamily"] = "Linux"
    if exec_properties:
        props.update(exec_properties)

    native.platform(
        name = name,
        constraint_values = list(constraint_values) if constraint_values else ["@platforms//os:linux", "@platforms//cpu:x86_64"],
        exec_properties = props,
        visibility = visibility or ["//visibility:public"],
    )
'''

_matlab_toolchains_repo = repository_rule(
    implementation = _matlab_toolchains_repo_impl,
    attrs = {
        "toolchains_json": attr.string(
            doc = "JSON list of per-release toolchain specs (release, " +
                  "local_docker_image, local_docker_env_file, " +
                  "local_docker_license_file).",
        ),
        "local_docker": attr.string(doc = "\"1\" => local-docker dev mode; else in-image."),
        "container_image": attr.string(
            doc = "Per-site substitute (from --repo_env=MATLAB_CONTAINER_IMAGE) for " +
                  "the image a matlab_exec_platform declares. Baked into the " +
                  "generated platforms.bzl, since a macro cannot read the " +
                  "environment. Replaces a declared image; never adds one to a " +
                  "platform that omitted it. Empty => use what the platform declares.",
        ),
        "generic_image": attr.string(
            doc = "The same, from --repo_env=GENERIC_CONTAINER_IMAGE, for the image a " +
                  "generic_exec_platform declares — the non-MATLAB image that " +
                  "compiles and links generated code.",
        ),
        "local_docker_image": attr.string(
            doc = "Machine-local override (from --repo_env=MATLAB_LOCAL_DOCKER_IMAGE) " +
                  "for the launcher's `docker run` image in local-docker dev mode. " +
                  "When set it wins over every release's local_docker_image.",
        ),
        "local_docker_dynamic_user": attr.string(
            doc = "\"1\" (from --repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER) => in " +
                  "local-docker dev mode the launcher synthesizes a temp " +
                  "passwd/group for the runtime uid/gid and mounts it over " +
                  "/var/lib/extrausers (dynamicUser image only). Empty => off.",
        ),
        "local_docker_sandbox": attr.string(
            doc = "\"1\" (from --repo_env=MATLAB_LOCAL_DOCKER_SANDBOX) => leave " +
                  "local-docker MATLAB actions sandboxable instead of tagging them " +
                  "`no-sandbox`. Empty => tagged (the safe default). Enable only " +
                  "where the Docker daemon shares a kernel with Bazel; it is never " +
                  "inferred from the image. Sandboxing only — `no-remote-exec` " +
                  "applies either way and remote caching is never restricted.",
        ),
        "build_id": attr.string(
            doc = "Optional label for the installation (from " +
                  "--repo_env=MATLAB_BUILD_ID), which wins over the per-release " +
                  "matlab.toolchain(build_id). Empty => the tag's value.",
        ),
        "launch_cmd": attr.string(
            doc = "Machine-local launch command (from --repo_env=MATLAB_LAUNCH_CMD), " +
                  "e.g. an absolute matlab-batch.exe / matlab.exe for host " +
                  "execution. Empty => the launcher's default, `matlab-batch` on " +
                  "the in-image PATH.",
        ),
    },
)

_toolchain_tag = tag_class(
    attrs = {
        "release": attr.string(mandatory = True, doc = "MATLAB release, e.g. R2026a."),
        "build_id": attr.string(
            doc = "Optional label for this installation, e.g. a version stamp such " +
                  "as \"R2026a_u2\". Nothing reads it: it is added to the " +
                  "environment of every MATLAB build action, so changing it re-runs " +
                  "them. Use it when the installation changes but the release and " +
                  "launch command do not, such as an in-place update. Committed, " +
                  "repository-wide; overridden by --repo_env=MATLAB_BUILD_ID. " +
                  "Letters, digits and . _ + - only. Empty => not added, and the " +
                  "action keys are unchanged.",
        ),
        "local_docker_image": attr.string(
            doc = "Per-release local-docker dev image (digest-pinned: …@sha256:… " +
                  "or a local sha256:… id). Committed, repository-wide default for " +
                  "the launcher's `docker run` in local-docker dev mode. " +
                  "Overridden by --repo_env=MATLAB_LOCAL_DOCKER_IMAGE, and IGNORED " +
                  "on the container/RBE path (there the platform's image is used).",
        ),
        # There is deliberately NO `local_docker_env_file` tag attr: the Docker
        # --env-file is a HOST path (dev-only, machine-specific) and must not be
        # committed to MODULE.bazel. It comes solely from
        # --repo_env=MATLAB_LOCAL_DOCKER_ENV_FILE in a gitignored user.bazelrc.
    },
)

_BUILD_ID_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._+-"

def _validate_build_id(value, source):
    # The id is written into a generated BUILD file and an action env, so keep it to
    # characters that need no quoting.
    for ch in value.elems():
        if ch not in _BUILD_ID_CHARS:
            fail("{}: '{}' has a character that is not allowed ('{}'). ".format(source, value, ch) +
                 "Use letters, digits and . _ + - only, for example R2026a_u2.")

def _matlab_extension_impl(module_ctx):
    # Provisioning mode. The default is a container exec platform; local-docker dev
    # mode is opt-in and only meaningful on a dev host without in-image MATLAB. Every
    # var here is --repo_env, which keeps it out of MODULE.bazel, not out of the action
    # key: the launch command and the local-docker image, env-file, license-file and
    # dynamic-user values are baked into the toolchain and so reach every MATLAB
    # action, and a container image override is an exec property. Only the license
    # token's value stays out of the key.
    local_docker = module_ctx.getenv("MATLAB_LOCAL_DOCKER") or ""

    # The launcher's `docker run` image in local-docker mode (it cannot read a
    # platform's exec property, so the image must come from here). Machine-local, so
    # --repo_env only — the only place an un-pushed local image id can live.
    local_docker_image = module_ctx.getenv("MATLAB_LOCAL_DOCKER_IMAGE") or ""

    # Host path to a Docker --env-file. The license token's *value* never enters the
    # build graph, only this path, and the path is a machine-local dev concern — so
    # --repo_env only (a gitignored user.bazelrc), never a committed MODULE.bazel
    # attr. Leave it unset to let a secret store inject MLM_LICENSE_TOKEN into the
    # worker.
    local_docker_env_file = module_ctx.getenv("MATLAB_LOCAL_DOCKER_ENV_FILE") or ""

    # Alternative license source for local-docker mode: a network license manager
    # (port@host) or a host path to a license file, surfaced to the container as
    # MLM_LICENSE_FILE (the launcher mounts a file, or passes port@host as-is). No
    # secret VALUE is involved, but it is still host-specific, so --repo_env only.
    local_docker_license_file = module_ctx.getenv("MATLAB_LOCAL_DOCKER_LICENSE_FILE") or ""

    # Dynamic-user (extrausers) mode: with a dynamicUser image the launcher writes a
    # temp passwd/group naming the runtime uid/gid and bind-mounts it over
    # /var/lib/extrausers. Local-docker only, and it must be baked into the toolchain
    # here — --repo_env is read at extension-eval time and does NOT reach the
    # launcher's runtime env, so a value set there would be lost.
    local_docker_dynamic_user = module_ctx.getenv("MATLAB_LOCAL_DOCKER_DYNAMIC_USER") or ""

    # Sandboxing opt-in for local-docker actions, which otherwise carry a
    # `no-sandbox` execution requirement. Set it only where the Docker daemon shares
    # a kernel and filesystem with Bazel (a local dockerd on Linux or inside WSL),
    # since a sandbox relocates the cwd the launcher bind-mounts to
    # <output_base>/sandbox/...; not for a daemon over TCP, and not for Docker
    # Desktop unless the output base sits in a shared folder.
    #
    # Unlike the vars above, this one never reaches the launcher: action.bzl reads it
    # at analysis time to decide whether to emit the tag.
    local_docker_sandbox = module_ctx.getenv("MATLAB_LOCAL_DOCKER_SANDBOX") or ""

    # Per-site substitute for the image a matlab_exec_platform declares, forwarded to
    # the generated platforms.bzl. Read here because the extension is the only place
    # that CAN read the environment. Mutually exclusive with MATLAB_LOCAL_DOCKER (see
    # the guard below) — the container path's counterpart to that mode's
    # MATLAB_LOCAL_DOCKER_IMAGE, not a companion of it.
    container_image = module_ctx.getenv("MATLAB_CONTAINER_IMAGE") or ""

    # The same for the GENERIC image — the one that compiles and links the generated
    # C/C++, and has no MATLAB in it. Independent of the above: a site may run the
    # stock MATLAB image while supplying its own build image, or the reverse. Inert in
    # local-docker mode, where the C/C++ toolchain comes from the host.
    generic_image = module_ctx.getenv("GENERIC_CONTAINER_IMAGE") or ""

    # The launch command, machine-local (an absolute matlab-batch.exe / matlab.exe
    # for host execution, where a Bazel action's stripped PATH can't resolve a bare
    # name). NOT gated on MATLAB_LOCAL_DOCKER: it applies on every path (host,
    # local-docker, and — rarely — container).
    launch_cmd = module_ctx.getenv("MATLAB_LAUNCH_CMD") or ""

    # The build id override, machine-local (a gitignored user.bazelrc). Applies to every
    # configured release and wins over matlab.toolchain(build_id). Like the launch
    # command it is baked into the toolchain, so it reaches the action key.
    build_id = module_ctx.getenv("MATLAB_BUILD_ID") or ""
    _validate_build_id(build_id, "--repo_env=MATLAB_BUILD_ID")

    # Guard: these vars are meaningful ONLY in local-docker mode. Setting one without
    # MATLAB_LOCAL_DOCKER is a config error, not a no-op — on the container/RBE path
    # the image lives on the exec platform and a secret store injects
    # MLM_LICENSE_TOKEN, so a stray value signals a forgotten MATLAB_LOCAL_DOCKER=1.
    # Fail loudly so the slip surfaces at once.
    if not local_docker:
        if local_docker_image:
            fail("--repo_env=MATLAB_LOCAL_DOCKER_IMAGE is set but " +
                 "MATLAB_LOCAL_DOCKER is not. The image is only used in " +
                 "local-docker dev mode; on the container/RBE path it is declared " +
                 "on the exec platform instead. Set " +
                 "--repo_env=MATLAB_LOCAL_DOCKER=1 for local dev, or unset " +
                 "MATLAB_LOCAL_DOCKER_IMAGE.")
        if local_docker_env_file:
            fail("--repo_env=MATLAB_LOCAL_DOCKER_ENV_FILE is set but " +
                 "MATLAB_LOCAL_DOCKER is not. The env-file is for local-docker " +
                 "dev mode only; otherwise the secret store injects " +
                 "MLM_LICENSE_TOKEN into the worker. Set " +
                 "--repo_env=MATLAB_LOCAL_DOCKER=1 for local dev, or unset " +
                 "MATLAB_LOCAL_DOCKER_ENV_FILE.")
        if local_docker_license_file:
            fail("--repo_env=MATLAB_LOCAL_DOCKER_LICENSE_FILE is set but " +
                 "MATLAB_LOCAL_DOCKER is not. The license source is for " +
                 "local-docker dev mode only; on the container/RBE path MATLAB is " +
                 "licensed in-image (a license server on the exec platform, or a " +
                 "secret-store MLM_LICENSE_TOKEN). Set " +
                 "--repo_env=MATLAB_LOCAL_DOCKER=1 for local dev, or unset " +
                 "MATLAB_LOCAL_DOCKER_LICENSE_FILE.")
        if local_docker_dynamic_user:
            fail("--repo_env=MATLAB_LOCAL_DOCKER_DYNAMIC_USER is set but " +
                 "MATLAB_LOCAL_DOCKER is not. Dynamic-user mode only affects the " +
                 "launcher's `docker run` in local-docker dev mode; on the " +
                 "container/RBE path the worker runs the action in-image. Set " +
                 "--repo_env=MATLAB_LOCAL_DOCKER=1 for local dev, or unset " +
                 "MATLAB_LOCAL_DOCKER_DYNAMIC_USER.")
        if local_docker_sandbox:
            fail("--repo_env=MATLAB_LOCAL_DOCKER_SANDBOX is set but " +
                 "MATLAB_LOCAL_DOCKER is not. It only suppresses the `no-sandbox` " +
                 "execution requirement that local-docker mode adds; off that path " +
                 "it is never added, so actions are already sandboxable. " +
                 "Set --repo_env=MATLAB_LOCAL_DOCKER=1 for local dev, or unset " +
                 "MATLAB_LOCAL_DOCKER_SANDBOX.")

    # The inverse guard. Local-docker mode and a container image are ALTERNATIVES, not
    # layers, so with both set one is silently doing nothing. The common way to hit it
    # is an unconditional `common --config=<a local-docker config>` in a gitignored
    # user.bazelrc, which applies to every invocation from that checkout — including
    # one that also selects a remote config, since --config cannot undo a repo_env.
    if local_docker and container_image:
        fail("--repo_env=MATLAB_CONTAINER_IMAGE and MATLAB_LOCAL_DOCKER are both " +
             "set. These are alternatives, not layers: local-docker mode runs " +
             "MATLAB by shelling out to a local `docker run` (image from " +
             "MATLAB_LOCAL_DOCKER_IMAGE), whereas a container image on the exec " +
             "platform means a worker runs the action inside that image with no " +
             "local Docker daemon involved. Local-docker actions are also tagged " +
             "no-remote-exec, so they would never dispatch to a remote executor. Pick " +
             "one: for remote or container-backed execution, clear " +
             "MATLAB_LOCAL_DOCKER (note an unconditional `common --config=` line " +
             "in a gitignored user.bazelrc sets it on every invocation, and a " +
             "--config cannot undo a repo_env); for local dev, unset " +
             "MATLAB_CONTAINER_IMAGE.")

    # One spec per `matlab.toolchain(...)` tag; each becomes its own registered,
    # version-gated toolchain plus constraint_value, so a consumer can wire multiple
    # releases and Bazel resolves the right one per target.
    #
    # Only the ROOT module may configure toolchains: choosing the MATLAB installation
    # is the consumer's decision, and letting a transitive dependency register one
    # would silently steer the whole build. A dependency that needs MATLAB declares
    # the toolchain_type dependency in its rules; it does not provision MATLAB.
    specs = []
    seen = {}
    for mod in module_ctx.modules:
        if not mod.is_root:
            if mod.tags.toolchain:
                fail("matlab.toolchain may only be configured by the root " +
                     "module, but module '{}' also configures it. ".format(mod.name) +
                     "Remove the matlab.toolchain call from that dependency.")
            continue
        for tc in mod.tags.toolchain:
            norm = normalize_release(tc.release)
            if norm in seen:
                fail("matlab.toolchain: release '{}' is configured more than ".format(tc.release) +
                     "once. Declare each release at most once.")
            seen[norm] = True
            _validate_build_id(tc.build_id, "matlab.toolchain(build_id)")
            specs.append({
                "release": tc.release,
                "build_id": tc.build_id,
                "local_docker_image": tc.local_docker_image,
                "local_docker_env_file": local_docker_env_file,
                "local_docker_license_file": local_docker_license_file,
            })

    _matlab_toolchains_repo(
        name = "matlab_toolchains",
        toolchains_json = json.encode(specs),
        local_docker = local_docker,
        local_docker_image = local_docker_image,
        local_docker_dynamic_user = local_docker_dynamic_user,
        local_docker_sandbox = local_docker_sandbox,
        container_image = container_image,
        generic_image = generic_image,
        launch_cmd = launch_cmd,
        build_id = build_id,
    )

matlab = module_extension(
    implementation = _matlab_extension_impl,
    tag_classes = {"toolchain": _toolchain_tag},
)
