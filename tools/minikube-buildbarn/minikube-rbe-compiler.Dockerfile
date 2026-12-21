# Copyright 2026 The MathWorks, Inc.

FROM matlab-toolchain:r2026a

USER root

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        binutils \
        build-essential \
    && rm -rf /var/lib/apt/lists/*

USER matlab
