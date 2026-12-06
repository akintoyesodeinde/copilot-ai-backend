<#
.SYNOPSIS
  Script 02 — Verify AWS authentication and confirm the target Free Trial account.
.DESCRIPTION
  Guides temporary-credential authentication (AWS IAM Identity Center SSO or `aws login`
  browser-based session — never permanent root access keys) and verifies `aws sts get-caller-identity`,
  active AWS profile, region, and account confirmation for zakinssodeinde123@gmail.com.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [string]$ExpectedAccountId = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Write-Host "=== CodePilot AI — Script 02: AWS Authentication Verification ===" -ForegroundColor Cyan
Write-Host "Intended AWS Account Owner Email: zakinssodeinde123@gmail.com (for verification only — NOT a credential)."
Write-Host "Recommended secure login methods (NO permanent root access keys):"
Write-Host "  1) AWS CLI v2 Browser Login : aws login --profile codepilot-sandbox"
Write-Host "  2) AWS IAM Identity Center  : aws configure sso --profile codepilot-sandbox && aws sso login --profile codepilot-sandbox"
Write-Host ""

$profileArgs = @()
if ($ProfileName) {
  $profileArgs += @("--profile", $ProfileName)
  Write-Host "Active AWS CLI Profile : $ProfileName"
} else {
  Write-Host "Active AWS CLI Profile : (default)"
}
Write-Host "Target AWS Region      : $Region"

$raw = aws sts get-caller-identity @profileArgs --region $Region --output json
if ($LASTEXITCODE -ne 0) {
  Write-Error "AWS CLI authentication failed. Run 'aws login --profile codepilot-sandbox' or 'aws sso login' first."
  exit 1
}

$identity = $raw | ConvertFrom-Json
Write-Host "`nAuthenticated Identity:" -ForegroundColor Green
Write-Host "  Account ID : $($identity.Account)"
Write-Host "  ARN        : $($identity.Arn)"
Write-Host "  UserId     : $($identity.UserId)"

if ($identity.Arn -match ":root$") {
  Write-Warning "You are authenticated as the AWS account ROOT user. Strongly prefer an IAM Identity Center user or temporary role instead."
}

if ($ExpectedAccountId -and ($identity.Account -ne $ExpectedAccountId)) {
  Write-Error "STOP: Authenticated account ($($identity.Account)) does NOT match -ExpectedAccountId ($ExpectedAccountId). Refusing to continue."
  exit 1
}

Write-Host "`nCONFIRMATION REQUIRED: Verify in the AWS Console that Account ID $($identity.Account) belongs to zakinssodeinde123@gmail.com." -ForegroundColor Yellow
Write-Host "Next step: run .\03-check-aws-free-tier-and-cost.ps1 -ProfileName '$ProfileName' -Region '$Region'" -ForegroundColor Cyan
exit 0
