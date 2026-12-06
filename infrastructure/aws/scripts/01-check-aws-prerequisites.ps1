<#
.SYNOPSIS
  Script 01 — Verify local prerequisites for CodePilot AI AWS Sandbox deployment.
.DESCRIPTION
  Checks PowerShell version, AWS CLI v2, Git, GitHub CLI + authentication, Docker,
  and required standalone backend/frontend project directories. Strictly read-only.
#>
[CmdletBinding()]
param(
  [string]$BackendDir = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..")).Path,
  [string]$FrontendDir = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..\..\codepilot-ai-frontend") -ErrorAction SilentlyContinue)
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$failures = 0

function Check-Tool([string]$Name, [scriptblock]$Check) {
  try {
    $out = & $Check 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Exit code $LASTEXITCODE" }
    Write-Host "[OK]   $Name : $($out | Select-Object -First 1)" -ForegroundColor Green
  } catch {
    Write-Host "[FAIL] $Name : $_" -ForegroundColor Red
    $script:failures++
  }
}

Write-Host "=== CodePilot AI — Script 01: Prerequisite Verification ===" -ForegroundColor Cyan
Write-Host "[OK]   PowerShell : $($PSVersionTable.PSVersion)" -ForegroundColor Green

Check-Tool "AWS CLI" { aws --version }
Check-Tool "Git" { git --version }
Check-Tool "GitHub CLI" { gh --version }
Check-Tool "GitHub Auth" { gh auth status }
Check-Tool "Node.js" { node -v }
Check-Tool "Docker CLI" { docker --version }

if (Test-Path (Join-Path $BackendDir "infrastructure\aws\templates\network.yaml")) {
  Write-Host "[OK]   Backend directory  : $BackendDir" -ForegroundColor Green
} else {
  Write-Host "[FAIL] Backend directory missing CloudFormation templates: $BackendDir" -ForegroundColor Red
  $failures++
}

if ($FrontendDir -and (Test-Path (Join-Path $FrontendDir "package.json"))) {
  Write-Host "[OK]   Frontend directory : $FrontendDir" -ForegroundColor Green
} else {
  Write-Host "[WARN] Frontend sibling directory not found automatically; pass -FrontendDir if located elsewhere." -ForegroundColor Yellow
}

if ($failures -gt 0) {
  Write-Error "Prerequisite verification failed with $failures blocking issue(s)."
  exit 1
}

Write-Host "`nAll prerequisites verified. Next step: run .\02-verify-aws-authentication.ps1" -ForegroundColor Cyan
exit 0
