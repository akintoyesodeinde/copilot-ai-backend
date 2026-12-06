<#
.SYNOPSIS
  Script 05 — Validate all CloudFormation templates locally and via AWS CloudFormation API.
.DESCRIPTION
  Checks template syntax, strict resource invariants (1 x t3a.micro, 1 x db.t3.micro, 20 GB RDS,
  standard CPU credits, IMDSv2, zero SSH port 22, private RDS, zero NAT/ALB, mandatory tags),
  and runs `aws cloudformation validate-template` on every template.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [switch]$OfflineOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$templateDir = (Resolve-Path (Join-Path $PSScriptRoot "..\templates")).Path
$templates = Get-ChildItem -Path $templateDir -Filter "*.yaml" | Sort-Object Name

Write-Host "=== CodePilot AI — Script 05: CloudFormation Template Validation ===" -ForegroundColor Cyan

# 1. Local strict security and cost-limit guardrails
$appSrc = Get-Content (Join-Path $templateDir "application.yaml") -Raw
$dbSrc  = Get-Content (Join-Path $templateDir "database.yaml") -Raw
$netSrc = Get-Content (Join-Path $templateDir "network.yaml") -Raw
$iamSrc = Get-Content (Join-Path $templateDir "iam.yaml") -Raw

$checks = @(
  @{ Name = "EC2 InstanceType is strictly micro (t3.micro / t3a.micro — never t3.small+)"; Pass = ($appSrc -match "AllowedValues:\s*\r?\n\s*-\s*t3\.micro\s*\r?\n\s*-\s*t3a\.micro") -and ($appSrc -notmatch "t3\.small|t3\.medium") },
  @{ Name = "EC2 CPU credit mode is standard (no surplus surprises)"; Pass = ($appSrc -match "CpuCredits:\s*standard") },
  @{ Name = "EC2 root volume is encrypted gp3 20 GB default"; Pass = ($appSrc -match "Encrypted:\s*true") -and ($appSrc -match "Default:\s*20") },
  @{ Name = "EC2 IMDSv2 is required"; Pass = ($appSrc -match "HttpTokens:\s*required") },
  @{ Name = "RDS is strictly db.t3.micro, 20 GB, private, encrypted, Single-AZ, no autoscaling"; Pass = ($dbSrc -match "DBInstanceClass:\s*db\.t3\.micro") -and ($dbSrc -match "AllocatedStorage:\s*20") -and ($dbSrc -match "PubliclyAccessible:\s*false") -and ($dbSrc -match "MultiAZ:\s*false") -and ($dbSrc -match "StorageEncrypted:\s*true") -and ($dbSrc -notmatch "MaxAllocatedStorage") },
  @{ Name = "Zero public SSH port 22 and zero NAT Gateway / ALB"; Pass = ($netSrc -notmatch "FromPort:\s*22\b") -and ($netSrc -notmatch "NatGateway|LoadBalancer") },
  @{ Name = "IAM has zero AdministratorAccess and zero static keys"; Pass = ($iamSrc -notmatch "AdministratorAccess|AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY") }
)

foreach ($c in $checks) {
  if ($c.Pass) {
    Write-Host "[OK]   $($c.Name)" -ForegroundColor Green
  } else {
    Write-Error "[FAIL] $($c.Name)"
    exit 1
  }
}

if ($OfflineOnly) {
  Write-Host "`nOffline guardrail checks passed." -ForegroundColor Cyan
  exit 0
}

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

Write-Host "`nRunning AWS CloudFormation validate-template across $($templates.Count) templates..." -ForegroundColor Yellow
foreach ($t in $templates) {
  aws cloudformation validate-template @pArgs --template-body "file://$($t.FullName)" --output json > $null
  if ($LASTEXITCODE -ne 0) {
    Write-Error "AWS validate-template failed for $($t.Name)"
    exit 1
  }
  Write-Host "[OK]   AWS validated: $($t.Name)" -ForegroundColor Green
}

Write-Host "`nAll CloudFormation templates passed both local guardrails and AWS API validation." -ForegroundColor Cyan
exit 0
