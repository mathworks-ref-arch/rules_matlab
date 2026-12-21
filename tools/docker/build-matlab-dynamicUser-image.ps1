# Copyright 2024-2026 The MathWorks, Inc.
#
# Build a non-interactive MATLAB Docker image for the Bazel MATLAB toolchain,
# using the dynamicUser Dockerfile, which enables the extrausers NSS module so the
# container runs under any non-root uid/gid supplied at `docker run` time.
#
# MatlabProductList below is the toolbox set this repo's rules use
# (see docs/rules.md); trim or extend it as needed.
#
# Usage:
#   tools\docker\build-matlab-dynamicUser-image.ps1                          # build with defaults
#   tools\docker\build-matlab-dynamicUser-image.ps1 -MatlabRelease R2026a
#   tools\docker\build-matlab-dynamicUser-image.ps1 -ImageTag my_matlab:dev
#   $env:MATLAB_RELEASE = 'R2026a'; tools\docker\build-matlab-dynamicUser-image.ps1
#
# A parameter beats the matching environment variable, which beats the default.
#
# After the build, pin the image by digest for reproducible/qualifiable runs:
#   docker inspect --format='{{index .RepoDigests 0}}' $ImageTag

[CmdletBinding()]
param(
    # MATLAB release to install. Uppercase, e.g. R2026a.
    [string]$MatlabRelease = $(if ($env:MATLAB_RELEASE) { $env:MATLAB_RELEASE } else { 'R2026a' }),

    # Products to install. mpm uses underscores for spaces and keeps hyphens.
    # Keep this list in sync with the toolbox set the Bazel rules assume.
    [string]$MatlabProductList = $(if ($env:MATLAB_PRODUCT_LIST) { $env:MATLAB_PRODUCT_LIST } else { @(
        'MATLAB'
        'Simulink'
        'MATLAB_Coder'
        'Simulink_Coder'
        'Embedded_Coder'
        'Stateflow'
        'Fixed-Point_Designer'
        'AUTOSAR_Blockset'
        'Simulink_Check'
        'Simulink_Test'
        'Simulink_Coverage'
        'Requirements_Toolbox'
        'MATLAB_Report_Generator'
        'Simulink_Report_Generator'
        'CI/CD_Automation_for_Simulink_Check'
    ) -join ' ' }),

    # Where MATLAB is installed inside the image.
    [string]$MatlabInstallLocation = $(if ($env:MATLAB_INSTALL_LOCATION) { $env:MATLAB_INSTALL_LOCATION } else { "/opt/matlab/$MatlabRelease" }),

    # Tag for the resulting image. Lowercased release by default,
    # e.g. matlab-toolchain-dynamicuser:r2026a.
    [string]$ImageTag = $(if ($env:IMAGE_TAG) { $env:IMAGE_TAG } else { "matlab-toolchain-dynamicuser:$($MatlabRelease.ToLower())" })
)

# Fail fast, like `set -euo pipefail`.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

# ---- Build ------------------------------------------------------------------

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dockerfile = Join-Path $ScriptDir 'non-interactive.dynamicUser.Dockerfile'

Write-Host 'Building MATLAB image (dynamicUser)'
Write-Host "  release : $MatlabRelease"
Write-Host "  install : $MatlabInstallLocation"
Write-Host "  tag     : $ImageTag"
Write-Host '  products:'
foreach ($p in ($MatlabProductList -split '\s+' | Where-Object { $_ })) {
    Write-Host "    - $p"
}

docker build `
    --file $Dockerfile `
    --build-arg "MATLAB_RELEASE=$MatlabRelease" `
    --build-arg "MATLAB_PRODUCT_LIST=$MatlabProductList" `
    --build-arg "MATLAB_INSTALL_LOCATION=$MatlabInstallLocation" `
    --tag $ImageTag `
    $ScriptDir
if ($LASTEXITCODE -ne 0) {
    throw "docker build failed with exit code $LASTEXITCODE"
}

Write-Host ''
Write-Host "Built $ImageTag"
Write-Host 'Pin by digest for reproducible runs:'
Write-Host "  docker inspect --format='{{index .RepoDigests 0}}' `"$ImageTag`""
