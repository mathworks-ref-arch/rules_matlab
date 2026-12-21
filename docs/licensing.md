# MATLAB licensing

> Passing the token without exposing it is a separate page: [**Passing MATLAB&reg; credentials
> safely**](credentials.md) — [what ships is safe](credentials.md#what-ships-is-safe), and [the
> one configuration to avoid](credentials.md#never-forward-the-token-once-a-cache-is-involved).

MathWorks maintains the general CI licensing guidance in
[**devops-integration-guide**](https://github.com/mathworks/devops-integration-guide):

| For | Read |
|---|---|
| What a batch licensing token is, how to request one, and what it does not cover | [licensing.md](https://github.com/mathworks/devops-integration-guide/blob/main/licensing.md) |
| Which license mechanisms work in a container or an ephemeral VM, and which are locked to a host ID | [licensing.md → License Types for Containers and Ephemeral Environments](https://github.com/mathworks/devops-integration-guide/blob/main/licensing.md#license-types-for-containers-and-ephemeral-environments) |
| Storing the token as a CI secret and injecting it into a container | [containerization.md](https://github.com/mathworks/devops-integration-guide/blob/main/containerization.md) |
| Checking which products an image contains, and what a missing one looks like | [containerization.md → Install Products](https://github.com/mathworks/devops-integration-guide/blob/main/containerization.md#install-products) |
| Installing products into a CI environment or an image | [installation.md](https://github.com/mathworks/devops-integration-guide/blob/main/installation.md) |
| License types, entitlements, and which products your automation servers may run | your license administrator |

The host-ID question applies to local-docker and remote execution, where the container or worker
identity is not stable between runs; a batch token is the default path for both. For the exact
`--repo_env` / `--env-file` / `*_env` wiring of each mechanism, see [toolchains.md →
Licensing](toolchains.md#licensing).

Whether a given change causes a licensed MATLAB launch **at all** has a build-graph answer — see
[when-matlab-runs.md](when-matlab-runs.md).

## Products your targets invoke must be in the image

Code generation and compilation products are licensed separately from MATLAB itself; entitlement
to run them on an automation server is your license administrator's call. Whichever of them your
`simulink_codegen` / `simulink_build` / `matlab_build` targets invoke must be **present in the
image that runs the action**, for the release running it.

When you build a container, list them in `MATLAB_PRODUCT_LIST` — see [toolchains.md → Building a
known-good MATLAB image](toolchains.md#building-a-known-good-matlab-image). A product missing
from the image fails inside the action, not at image build time.

On host execution there is no image, and nothing here provisions the install — see
[toolchains.md → Products on a native Windows&reg;
host](toolchains.md#products-on-a-native-windows-host).

<!-- Copyright 2026 The MathWorks, Inc. -->
