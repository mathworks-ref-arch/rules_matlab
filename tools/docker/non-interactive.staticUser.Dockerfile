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

# Specify the default (non-root) user that owns the MATLAB session, together with
# its numeric uid, its primary group name, and that group's gid. Override these
# to align the in-container user with a host user so files written to a bind
# mount are owned by the expected uid/gid, e.g.:
#   docker build --build-arg MATLAB_USER=jenkins --build-arg MATLAB_UID=1001 \
#                --build-arg MATLAB_GROUP=jenkins --build-arg MATLAB_GID=1001 .
ARG MATLAB_USER=matlab
ARG MATLAB_UID=1000
ARG MATLAB_GROUP=matlab
ARG MATLAB_GID=1000

# When you start the build stage, this Dockerfile by default uses the Ubuntu-based matlab-deps image.
# To check the available matlab-deps images, see: https://hub.docker.com/r/mathworks/matlab-deps
FROM mathworks/matlab-deps:${MATLAB_RELEASE}

# Declare build arguments to use at the current build stage.
ARG MATLAB_RELEASE
ARG MATLAB_PRODUCT_LIST
ARG MATLAB_INSTALL_LOCATION
ARG MATLAB_USER
ARG MATLAB_UID
ARG MATLAB_GROUP
ARG MATLAB_GID

# Install mpm dependencies along with those required to run matlab-batch within the container.
RUN export DEBIAN_FRONTEND=noninteractive \
    && apt-get update \
    && apt-get install --no-install-recommends --yes \
    wget \
    ca-certificates \
    xvfb \
    tini \
    && apt-get clean \
    && apt-get autoremove \
    && rm -rf /var/lib/apt/lists/*

# Create the group and user with the requested names and numeric ids, then grant
# passwordless sudo. Explicit uid/gid let the in-container identity match a host
# user for bind-mount ownership.
#
# Remove whatever already holds the requested uid/gid first: matlab-deps ships a
# default user/group at uid/gid 1000, and groupadd/useradd fail on a collision
# (exit code 4, "id already in use").
RUN if getent passwd ${MATLAB_UID} >/dev/null; then \
        userdel -r "$(getent passwd ${MATLAB_UID} | cut -d: -f1)" 2>/dev/null || true; \
    fi \
    && if getent group ${MATLAB_GID} >/dev/null; then \
        groupdel "$(getent group ${MATLAB_GID} | cut -d: -f1)" 2>/dev/null || true; \
    fi \
    && groupadd --gid ${MATLAB_GID} ${MATLAB_GROUP} \
    && useradd --uid ${MATLAB_UID} --gid ${MATLAB_GID} --shell /bin/bash \
    --create-home --no-log-init ${MATLAB_USER} \
    && echo "${MATLAB_USER} ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/${MATLAB_USER} \
    && chmod 0440 /etc/sudoers.d/${MATLAB_USER}

# Set user and work directory.
USER ${MATLAB_USER}
WORKDIR /home/${MATLAB_USER}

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

RUN mkdir -p "$HOME/Documents"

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