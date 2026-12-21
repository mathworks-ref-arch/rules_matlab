# Copyright 2024-2026 The MathWorks, Inc.
#
# The GENERIC build image: the execution environment for C/C++ actions — everything that is
# not MATLAB. Counterpart to the MATLAB image built by tools/docker/; see tools/k8s-buildbarn/README.md.
#
# An ordinary Ubuntu C/C++ development environment — gcc, binutils, libc and libstdc++
# headers — and nothing else. It is both the sysroot (a MATLAB image has no
# /usr/include/stdio.h) and the compiler, found by absolute path: with no C++ toolchain
# registered, Bazel uses the one rules_cc auto-detects, which emits absolute tool paths
# (/usr/bin/gcc) and absolute builtin include directories. The compiler is not an action
# input, so no part of it is staged into the CAS.
#
# THE MATCHING REQUIREMENT. Detection runs on the CLIENT and the paths it records are used
# verbatim inside the action here, so this image and every Bazel client that dispatches to it
# must carry the same compiler at the same paths, down to the MAJOR version (the builtin
# include directories are version-numbered). Bazel cannot check it. A mismatch surfaces from
# inside a remote action as
#
#   pkg/main.c:9:10: fatal error: 'stdio.h' file not found
#
# or as this, which names the RULE rather than the toolchain:
#
#   absolute path inclusion(s) found in rule '//your:target':
#     '/usr/lib/gcc/x86_64-linux-gnu/13/include/stddef.h'
#
# The base image is what keeps them matched: ubuntu:24.04 here, Ubuntu 24.04 on the client
# (WSL counts), both giving gcc 13.x, /usr/lib/gcc/x86_64-linux-gnu/13 and
# /usr/include/c++/13. The self-check below asserts it, so a base-image refresh that moves
# the default compiler to gcc 14 fails THIS build rather than a remote action later.
#
# If your clients run a different distribution, change the base image to match them and
# update GCC_MAJOR. To see what a client actually recorded:
#
#   OB=$(bazel info output_base)
#   cat "$OB/external/rules_cc++cc_configure_extension+local_config_cc/builtin_include_directory_paths"
#
# Build and push it digest-pinned; every consumer references this image by digest:
#
#   docker build -f tools/k8s-buildbarn/cc-runner.Dockerfile -t <registry>/cc-runner:latest tools/k8s-buildbarn
#   docker push <registry>/cc-runner:latest
#   docker inspect --format='{{index .RepoDigests 0}}' <registry>/cc-runner:latest
FROM ubuntu:24.04

# The compiler major version the auto-detected toolchain will name in its paths. Ubuntu
# 24.04's default, and the single place to change when the base moves.
ARG GCC_MAJOR=13

# gcc              — /usr/bin/gcc, and via its dependencies /usr/bin/cpp, /usr/bin/gcov,
#                    /usr/lib/gcc/x86_64-linux-gnu/${GCC_MAJOR}/include, and binutils (ar,
#                    ld, ld.gold, nm, objcopy, objdump, strip, dwp, c++filt — every
#                    remaining entry in the generated tool paths). ld.gold is required: the
#                    auto-detected toolchain passes -fuse-ld=gold on every link.
# g++              — /usr/include/c++/${GCC_MAJOR} and libstdc++-${GCC_MAJOR}-dev. Required
#                    even for a C-only cc_binary: the generated link libraries are
#                    `-lstdc++ -lm` whatever the sources are.
# libc6-dev        — /usr/include/stdio.h and friends, crt1.o, libc.so: the sysroot. A
#                    dependency of gcc, named explicitly because it is the half of this
#                    image the MATLAB platform is missing.
#
# Do not add make, cmake, git, python or curl. Bazel drives the compiler directly, and a
# build system inside the image lets an action depend on something the build graph does not
# describe.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      gcc \
      g++ \
      libc6-dev \
 && rm -rf /var/lib/apt/lists/*

# SELF-CHECK, in two halves: that the compiler and include directories are the ones the
# client will name (the directory list is what rules_cc's auto-detection emits on Ubuntu,
# minus its macOS SDK entry), and that they work together through the LINK with
# -fuse-ld=gold, the linker Bazel invokes.
RUN set -eux; \
    have="$(gcc -dumpversion)"; \
    test "${have}" = "${GCC_MAJOR}" \
      || { echo "gcc major ${have}, expected ${GCC_MAJOR}: this image does not match a client on Ubuntu 24.04" >&2; exit 1; }; \
    for t in gcc g++ cpp gcov ar ld ld.gold nm objcopy objdump strip dwp c++filt; do \
      test -x "/usr/bin/${t}" || { echo "MISSING TOOL: /usr/bin/${t}" >&2; exit 1; }; \
    done; \
    for d in "/usr/lib/gcc/x86_64-linux-gnu/${GCC_MAJOR}/include" \
             /usr/local/include \
             /usr/include/x86_64-linux-gnu \
             /usr/include \
             "/usr/include/c++/${GCC_MAJOR}" \
             "/usr/include/x86_64-linux-gnu/c++/${GCC_MAJOR}" \
             "/usr/include/c++/${GCC_MAJOR}/backward"; do \
      test -d "${d}" || { echo "MISSING DIR: ${d}" >&2; exit 1; }; \
    done; \
    cd /tmp; \
    printf '#include <stdio.h>\nint main(void){puts("c ok");return 0;}\n' > c.c; \
    printf '#include <string>\n#include <iostream>\nint main(){std::cout<<std::string("cxx ok")<<"\\n";}\n' > cxx.cc; \
    gcc -fuse-ld=gold c.c   -o c.out   -lstdc++ -lm; \
    g++ -fuse-ld=gold cxx.cc -o cxx.out; \
    ./c.out; \
    ./cxx.out; \
    rm -f c.c cxx.cc c.out cxx.out

# uid 1001, matching the MATLAB image's `matlab` user: /worker is a shared emptyDir across
# every runner container in a pod, so root would leave root-owned trees in a directory the
# other slots' uid-1001 runners also use.
#
# The toolchain stays root-owned and world-readable. No passwd entry is created; bb_runner
# looks up no name and $HOME is unset, neither of which a compile action reads.
USER 1001:1001

# No ENTRYPOINT or CMD: the worker pod overrides `command` with the injected /bb/bb_runner
# (see k8s-helm/templates/worker.yaml).
