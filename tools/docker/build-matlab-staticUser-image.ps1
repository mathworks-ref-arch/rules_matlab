# Copyright 2024-2026 The MathWorks, Inc.
#
# Build a non-interactive MATLAB Docker image for the Bazel MATLAB toolchain,
# using the staticUser Dockerfile, which bakes in one fixed non-root user at build
# time. Set MatlabUser/Uid/Group/Gid to a host user so bind-mount outputs are
# owned by the expected uid/gid.
#
# MatlabProductList below is the toolbox set this repo's rules use
# (see docs/rules.md); trim or extend it as needed.
#
# Usage:
#   tools\docker\build-matlab-staticUser-image.ps1                          # build with defaults
#   tools\docker\build-matlab-staticUser-image.ps1 -MatlabRelease R2026a
#   tools\docker\build-matlab-staticUser-image.ps1 -ImageTag my_matlab:dev
#   tools\docker\build-matlab-staticUser-image.ps1 -MatlabUser jenkins -MatlabUid 1001 -MatlabGroup jenkins -MatlabGid 1001
#   $env:MATLAB_RELEASE = 'R2026a'; tools\docker\build-matlab-staticUser-image.ps1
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

    # Baked-in non-root user: name, uid, primary group name, and gid. Override to
    # match a host user for bind-mount ownership.
    [string]$MatlabUser  = $(if ($env:MATLAB_USER)  { $env:MATLAB_USER }  else { 'matlab' }),
    [string]$MatlabUid   = $(if ($env:MATLAB_UID)   { $env:MATLAB_UID }   else { '1001' }),
    [string]$MatlabGroup = $(if ($env:MATLAB_GROUP) { $env:MATLAB_GROUP } else { 'matlab' }),
    [string]$MatlabGid   = $(if ($env:MATLAB_GID)   { $env:MATLAB_GID }   else { '1001' }),

    # Tag for the resulting image. Lowercased release by default,
    # e.g. matlab-toolchain-staticuser:r2026a.
    [string]$ImageTag = $(if ($env:IMAGE_TAG) { $env:IMAGE_TAG } else { "matlab-toolchain-staticuser:$($MatlabRelease.ToLower())" })
)

# Fail fast, like `set -euo pipefail`.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

# ---- Build ------------------------------------------------------------------

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dockerfile = Join-Path $ScriptDir 'non-interactive.staticUser.Dockerfile'

Write-Host 'Building MATLAB image (staticUser)'
Write-Host "  release : $MatlabRelease"
Write-Host "  install : $MatlabInstallLocation"
Write-Host "  user    : $MatlabUser (uid $MatlabUid)"
Write-Host "  group   : $MatlabGroup (gid $MatlabGid)"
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
    --build-arg "MATLAB_USER=$MatlabUser" `
    --build-arg "MATLAB_UID=$MatlabUid" `
    --build-arg "MATLAB_GROUP=$MatlabGroup" `
    --build-arg "MATLAB_GID=$MatlabGid" `
    --tag $ImageTag `
    $ScriptDir
if ($LASTEXITCODE -ne 0) {
    throw "docker build failed with exit code $LASTEXITCODE"
}

Write-Host ''
Write-Host "Built $ImageTag"
Write-Host 'Pin by digest for reproducible runs:'
Write-Host "  docker inspect --format='{{index .RepoDigests 0}}' `"$ImageTag`""
