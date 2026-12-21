# Copyright 2026 The MathWorks, Inc.

param(
    [ValidateSet("deploy", "teardown", "render", "port-forward", "status")]
    [string]$Action = "deploy",
    [string]$Namespace = "buildbarn",
    [string]$MatlabImage,
    [string]$RunnerImage = "matlab-toolchain-compiler:r2026a",
    [string]$LicenseEnvFile = (Join-Path $PSScriptRoot "..\..\examples\.env.local"),
    [string]$FrontendAddress = "8980:8980",
    [int]$WorkerReplicas = 2,
    [string]$BbStorageImage = "ghcr.io/buildbarn/bb-storage:20260609T094425Z-10acc76",
    [string]$BbSchedulerImage = "ghcr.io/buildbarn/bb-scheduler:20260527T162223Z-c48dcda",
    [string]$BbWorkerImage = "ghcr.io/buildbarn/bb-worker:20260527T162223Z-c48dcda",
    [string]$BbRunnerInstallerImage = "ghcr.io/buildbarn/bb-runner-installer:20260527T162223Z-c48dcda",
    [switch]$LoadMatlabImage,
    [switch]$KeepRenderedManifests
)

$ErrorActionPreference = "Stop"

function Require-Command {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' was not found on PATH."
    }
}

function Get-RepoRoot {
    return [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\.."))
}

function Get-K8sTemplateDir {
    return Join-Path (Get-RepoRoot) "tools\minikube-buildbarn\minikube-k8s"
}

function Read-LicenseFile {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "License env file not found: $Path"
    }

    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^\s*MLM_LICENSE_TOKEN=(.*)$') {
            return $Matches[1].Trim()
        }
    }

    throw "License env file does not contain MLM_LICENSE_TOKEN: $Path"
}

function New-RenderDir {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("buildbarn-minikube-" + [System.Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $dir | Out-Null
    return $dir
}

function Render-Template {
    param(
        [string]$SourcePath,
        [string]$DestinationPath,
        [hashtable]$Replacements
    )

    $content = Get-Content -LiteralPath $SourcePath -Raw
    foreach ($entry in $Replacements.GetEnumerator()) {
        $content = $content.Replace($entry.Key, $entry.Value)
    }
    Set-Content -LiteralPath $DestinationPath -Value $content -NoNewline
}

function Render-Manifests {
    param(
        [string]$OutputDir,
        [string]$ResolvedMatlabImage
    )

    $templateDir = Get-K8sTemplateDir
    $replacements = @{
        "__NAMESPACE__" = $Namespace
        "__MATLAB_PLATFORM_IMAGE__" = $ResolvedMatlabImage
        "__WORKER_REPLICAS__" = $WorkerReplicas.ToString()
        "__RUNNER_IMAGE__" = $RunnerImage
        "__BB_STORAGE_IMAGE__" = $BbStorageImage
        "__BB_SCHEDULER_IMAGE__" = $BbSchedulerImage
        "__BB_WORKER_IMAGE__" = $BbWorkerImage
        "__BB_RUNNER_INSTALLER_IMAGE__" = $BbRunnerInstallerImage
    }

    foreach ($name in @("namespace.yaml", "storage.yaml", "scheduler.yaml", "frontend.yaml", "runner-wrapper.yaml", "worker.yaml")) {
        Render-Template `
            -SourcePath (Join-Path $templateDir $name) `
            -DestinationPath (Join-Path $OutputDir $name) `
            -Replacements $replacements
    }
}

# The `container-image` value the workers ADVERTISE. The scheduler matches it
# against what Bazel requests as an opaque string, byte for byte, and nothing
# pulls it — so it must equal the image on //:matlab_container_platform on the
# Bazel side. Supply it here and via --repo_env=MATLAB_CONTAINER_IMAGE there.
function Get-MatlabImage {
    if ($MatlabImage) {
        return $MatlabImage
    }

    if ($env:MATLAB_CONTAINER_IMAGE) {
        return $env:MATLAB_CONTAINER_IMAGE
    }

    throw @'
No MATLAB image to advertise. Pass -MatlabImage <ref> or set MATLAB_CONTAINER_IMAGE.

Use the same value Bazel requests, which for this deployment is the local image
ID of the loaded MATLAB image:

  docker image inspect --format '{{.Id}}' matlab-toolchain:r2026a

and in examples/user.bazelrc:

  common:remote_minikube --repo_env=MATLAB_CONTAINER_IMAGE=sha256:<id>

A mismatch does not fail: the action queues forever and the scheduler reports
"No workers exist for ... platform".
'@
}

function Apply-LicenseSecret {
    $token = Read-LicenseFile -Path $LicenseEnvFile
    $secretYaml = kubectl create secret generic matlab-license `
        --namespace $Namespace `
        --from-literal="MLM_LICENSE_TOKEN=$token" `
        --dry-run=client `
        -o yaml
    $secretYaml | kubectl apply -f - | Out-Host
}

function Apply-Manifests {
    param([string]$RenderedDir)
    foreach ($name in @("storage.yaml", "scheduler.yaml", "frontend.yaml", "runner-wrapper.yaml", "worker.yaml")) {
        kubectl apply -f (Join-Path $RenderedDir $name) | Out-Host
    }
}

function Wait-ForRollout {
    kubectl rollout status "deployment/bb-storage" --namespace $Namespace --timeout=180s | Out-Host
    kubectl rollout status "deployment/bb-scheduler" --namespace $Namespace --timeout=180s | Out-Host
    kubectl rollout status "deployment/bb-frontend" --namespace $Namespace --timeout=180s | Out-Host
    kubectl rollout status "deployment/matlab-worker" --namespace $Namespace --timeout=300s | Out-Host
}

switch ($Action) {
    "status" {
        Require-Command -Name "kubectl"
        kubectl get pods --namespace $Namespace -o wide
        break
    }
    "port-forward" {
        Require-Command -Name "kubectl"
        kubectl port-forward --namespace $Namespace "svc/bb-frontend" $FrontendAddress
        break
    }
    "teardown" {
        Require-Command -Name "kubectl"
        kubectl delete namespace $Namespace --ignore-not-found | Out-Host
        break
    }
    default {
        $resolvedMatlabImage = Get-MatlabImage
        if ($resolvedMatlabImage -match "sha256:0{64}") {
            throw "The MATLAB image is still the placeholder digest. Set a real image before deploying."
        }

        if ($LoadMatlabImage) {
            Require-Command -Name "minikube"
            minikube image load $RunnerImage | Out-Host
        }

        $renderedDir = New-RenderDir
        Render-Manifests -OutputDir $renderedDir -ResolvedMatlabImage $resolvedMatlabImage

        if ($Action -eq "render") {
            Write-Host "Rendered manifests to $renderedDir"
            break
        }

        Require-Command -Name "kubectl"
        kubectl apply -f (Join-Path $renderedDir "namespace.yaml") | Out-Host
        Apply-LicenseSecret
        Apply-Manifests -RenderedDir $renderedDir
        Wait-ForRollout
        Write-Host "Buildbarn is deployed in namespace '$Namespace'."
        Write-Host "Start the frontend tunnel with:"
        Write-Host "  powershell -ExecutionPolicy Bypass -File $PSCommandPath -Action port-forward"

        if (-not $KeepRenderedManifests) {
            Remove-Item -LiteralPath $renderedDir -Recurse -Force
        }
    }
}
