# Copyright 2024-2026 The MathWorks, Inc.
# This Dockerfile allows you to build a Docker® image with MATLAB® installed using the MATLAB Package
# Manager and licensed using MATLAB Batch Licensing. Use the optional build arguments to customize the
# version of MATLAB, list of products to install, and the location at which to install MATLAB.

# Here is an example docker build command with the optional build arguments.
# docker build --build-arg MATLAB_RELEASE=R2026a
#              --build-arg MATLAB_PRODUCT_LIST="MATLAB Deep_Learning_Toolbox Symbolic_Math_Toolbox"
#              --build-arg MATLAB_INSTALL_LOCATION="/opt/matlab/R2026a"
#              -t my_matlab_image_name .

# To specify which MATLAB release to install in the container, edit the value of the MATLAB_RELEASE argument.
# Use uppercase to specify the release, for example: ARG MATLAB_RELEASE=R2021b
ARG MATLAB_RELEASE=R2026a

# Specify the list of products to install into MATLAB.
ARG MATLAB_PRODUCT_LIST="MATLAB"

# Specify MATLAB Install Location.
ARG MATLAB_INSTALL_LOCATION="/opt/matlab/${MATLAB_RELEASE}"

# When you start the build stage, this Dockerfile by default uses the Ubuntu-based matlab-deps image.
# To check the available matlab-deps images, see: https://hub.docker.com/r/mathworks/matlab-deps
FROM mathworks/matlab-deps:${MATLAB_RELEASE}

# Declare build arguments to use at the current build stage.
ARG MATLAB_RELEASE
ARG MATLAB_PRODUCT_LIST
ARG MATLAB_INSTALL_LOCATION

# Install mpm dependencies along with those required to run matlab-batch within the container.
RUN export DEBIAN_FRONTEND=noninteractive \
    && apt-get update \
    && apt-get install --no-install-recommends --yes \
    wget \
    libnss-extrausers \
    ca-certificates \
    xvfb \
    tini \
    && apt-get clean \
    && apt-get autoremove \
    && rm -rf /var/lib/apt/lists/*

# Enable the extrausers NSS module (from libnss-extrausers) for passwd and group
# lookups, by appending "extrausers" to those lines in /etc/nsswitch.conf:
#     passwd:         files            ->   passwd:         files extrausers
#     group:          files            ->   group:          files extrausers
# Entries in /var/lib/extrausers/passwd and /var/lib/extrausers/group then resolve,
# so the container can run under an arbitrary non-root uid/gid with no write access
# to /etc. Idempotent: lines already listing "extrausers" are left unchanged.
RUN sed -ri '/^(passwd|group):/ { /\bextrausers\b/! s/\bfiles\b/files extrausers/ }' /etc/nsswitch.conf

# Add "matlab" user and grant sudo permission.
RUN adduser --shell /bin/bash --disabled-password --gecos "" matlab \
    && echo "matlab ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/matlab \
    && chmod 0440 /etc/sudoers.d/matlab

# Set user and work directory.
USER matlab
WORKDIR /home/matlab

# Run mpm to install MATLAB in the target location and delete the mpm installation afterwards.
# If mpm fails to install successfully, then print the logfile in the terminal, otherwise clean up.
# Pass in $HOME variable to install support packages into the user's HOME folder.
# mpm rejects --support-package-destination before R2025a, so it is dropped for older releases.
RUN wget -q https://www.mathworks.com/mpm/glnxa64/mpm \
    && chmod +x mpm \
    && SPKG_ARG="--support-package-destination=${MATLAB_INSTALL_LOCATION}/SupportPackages" \
    && if [ "$(echo ${MATLAB_RELEASE} | tr -dc 0-9 | cut -c1-4)" -lt 2025 ]; then SPKG_ARG=""; fi \
    && sudo HOME=${HOME} ./mpm install \
    --release=${MATLAB_RELEASE} \
    --destination=${MATLAB_INSTALL_LOCATION} \
    ${SPKG_ARG} \
    --products ${MATLAB_PRODUCT_LIST} \
    || (echo "MPM Installation Failure. See below for more information:" && cat /tmp/mathworks_root.log && false) \
    && sudo rm -rf mpm /tmp/mathworks_root.log \
    && sudo ln -s ${MATLAB_INSTALL_LOCATION}/bin/matlab /usr/local/bin/matlab

# Install matlab-batch to enable the use of MATLAB batch licensing tokens.
RUN wget -q 'https://raw.githubusercontent.com/mathworks-ref-arch/matlab-dockerfile/main/alternates/non-interactive/install/install-matlab-batch.sh' \
    && sudo bash ./install-matlab-batch.sh \
    && rm ./install-matlab-batch.sh

# The following environment variables allow MathWorks to understand how this MathWorks
# product (MATLAB Non-Interactive Dockerfile) is being used. This information helps us make MATLAB even better.
# Your content, and information about the content within your files, is not shared with MathWorks.
# To opt out of this service, delete the environment variables defined in the following line.
# To learn more, see the Help Make MATLAB Even Better section in the accompanying README:
# https://github.com/mathworks-ref-arch/matlab-dockerfile#help-make-matlab-even-better
ENV MW_DDUX_FORCE_ENABLE=true MW_CONTEXT_TAGS=MATLAB:BATCHLICENSING:DOCKERFILE:V1

# Run correctly under an ARBITRARY uid, not just the built-in `matlab` user. HOME is
# pinned to a fixed path independent of the runtime uid, and its whole tree is made
# world-writable so MATLAB can resolve prefs and the userpath (Documents/) whoever
# the container runs as. The Bazel local-docker launcher runs
# `docker run -u <host-uid>` (rootful) or `-u 0:0` (rootless) to keep build outputs
# on the bind mount owned by the host user, which needs HOME writable for that uid.
# Documents/ is pre-created to suppress MATLAB's "Unable to locate a personal
# folder" warning.
ENV HOME=/home/matlab
RUN sudo mkdir -p "$HOME/Documents"
RUN sudo chmod -R a+rwX "$HOME"

# A C/C++ compiler: simulink_build compiles each model's simulation-target MEX inside
# MATLAB. libc6-dev is listed because gcc only recommends it. A layer of its own after
# the MATLAB install, so adding it does not invalidate that layer.
RUN sudo apt-get update \
    && sudo env DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends --yes \
    gcc \
    g++ \
    libc6-dev \
    && sudo apt-get clean \
    && sudo rm -rf /var/lib/apt/lists/*

ENTRYPOINT ["tini", "--", "xvfb-run"]
CMD ["/bin/bash"]