<#
.SYNOPSIS
  Script 08 — Deploy approved immutable CodePilot AI container digests via AWS SSM Run Command.
.DESCRIPTION
  Uploads docker-compose.sandbox.yml, nginx.conf, deploy-release.sh, and the release manifest
  containing immutable @sha256 backend, worker, and frontend image digests to the t3a.micro EC2 host
  via AWS Systems Manager Run Command (zero SSH port 22).
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [string]$StackPrefix = "codepilot-ai-sandbox",
  [Parameter(Mandatory = $true)]
  [string]$BackendImageDigest,
  [Parameter(Mandatory = $true)]
  [string]$WorkerImageDigest,
  [Parameter(Mandatory = $true)]
  [string]$FrontendImageDigest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

foreach ($ref in @($BackendImageDigest, $WorkerImageDigest, $FrontendImageDigest)) {
  if ($ref -notmatch "@sha256:[0-9a-f]{64}$") {
    Write-Error "All image references must use immutable @sha256 digests. Invalid reference: $ref"
    exit 1
  }
}

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

Write-Host "=== CodePilot AI — Script 08: SSM Application Rollout ===" -ForegroundColor Cyan

$instanceId = aws cloudformation describe-stacks @pArgs --stack-name "$StackPrefix-application" --query "Stacks[0].Outputs[?OutputKey=='AppInstanceId'].OutputValue" --output text
$instanceType = aws ec2 describe-instances @pArgs --instance-ids $instanceId --query "Reservations[0].Instances[0].InstanceType" --output text
if ($instanceType -notin @("t3.micro", "t3a.micro")) {
  Write-Error "STOP: Expected approved micro EC2 instance type (t3.micro or t3a.micro), found '$instanceType'."
  exit 1
}
Write-Host "[OK] Target EC2 instance verified: $instanceId ($instanceType)" -ForegroundColor Green

$runtimeDir = (Resolve-Path (Join-Path $PSScriptRoot "..\runtime")).Path
$composeB64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $runtimeDir "docker-compose.sandbox.yml")))
$nginxB64   = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $runtimeDir "nginx.conf")))
$deployB64  = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $runtimeDir "deploy-release.sh")))

$manifestObj = @{
  deployedAt          = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
  backendImageDigest  = $BackendImageDigest
  workerImageDigest   = $WorkerImageDigest
  frontendImageDigest = $FrontendImageDigest
} | ConvertTo-Json -Compress
$manifestB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($manifestObj))

$commands = @(
  "set -euo pipefail",
  "mkdir -p /opt/codepilot-ai/runtime /opt/codepilot-ai/releases",
  "echo '$composeB64' | base64 -d > /opt/codepilot-ai/runtime/docker-compose.sandbox.yml",
  "echo '$nginxB64' | base64 -d > /opt/codepilot-ai/runtime/nginx.conf",
  "echo '$deployB64' | base64 -d > /opt/codepilot-ai/runtime/deploy-release.sh",
  "chmod 0750 /opt/codepilot-ai/runtime/deploy-release.sh",
  "echo '$manifestB64' | base64 -d > /opt/codepilot-ai/releases/candidate.json",
  "AWS_REGION='$Region' /opt/codepilot-ai/runtime/deploy-release.sh /opt/codepilot-ai/releases/candidate.json"
)

$paramsJson = @{ commands = $commands } | ConvertTo-Json -Compress
$cmdId = aws ssm send-command @pArgs `
  --document-name "AWS-RunShellScript" `
  --instance-ids $instanceId `
  --comment "CodePilot AI immutable digest rollout" `
  --parameters $paramsJson `
  --query "Command.CommandId" --output text

Write-Host "SSM Command dispatched: $cmdId. Waiting for completion..." -ForegroundColor Yellow
aws ssm wait command-executed @pArgs --command-id $cmdId --instance-id $instanceId
$inv = aws ssm get-command-invocation @pArgs --command-id $cmdId --instance-id $instanceId --output json | ConvertFrom-Json

Write-Host "`n--- SSM Output ---`n$($inv.StandardOutputContent)"
if ($inv.Status -ne "Success") {
  Write-Host "`n--- SSM Error ---`n$($inv.StandardErrorContent)" -ForegroundColor Red
  Write-Error "SSM deployment failed with status: $($inv.Status)"
  exit 1
}

Write-Host "`n[OK] Application deployed cleanly. Next: run .\09-verify-deployment.ps1" -ForegroundColor Green
exit 0
