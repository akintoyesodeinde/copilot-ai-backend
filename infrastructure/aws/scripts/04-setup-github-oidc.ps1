<#
.SYNOPSIS
  Script 04 — Preview and optionally configure GitHub Actions OIDC Provider and least-privilege IAM stack.
.DESCRIPTION
  Checks for an existing token.actions.githubusercontent.com OIDC provider so duplicates are never created,
  displays proposed IAM changes via CloudFormation change set, and requires explicit -Approve before executing.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [string]$StackPrefix = "codepilot-ai-sandbox",
  [switch]$Approve
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

Write-Host "=== CodePilot AI — Script 04: GitHub OIDC & IAM Role Setup ===" -ForegroundColor Cyan

$existingArn = ""
$providers = aws iam list-open-id-connect-providers @pArgs --query "OpenIDConnectProviderList[?contains(Arn, 'token.actions.githubusercontent.com')].Arn" --output text 2>&1
if ($LASTEXITCODE -eq 0 -and $providers -and $providers.Trim() -ne "") {
  $existingArn = ($providers.Trim() -split "\s+")[0]
  Write-Host "[OK] Existing GitHub OIDC provider detected (will reuse, no duplicate): $existingArn" -ForegroundColor Green
} else {
  Write-Host "[INFO] No existing GitHub OIDC provider found; iam.yaml will create https://token.actions.githubusercontent.com" -ForegroundColor Yellow
}

$iamTemplate = (Resolve-Path (Join-Path $PSScriptRoot "..\templates\iam.yaml")).Path
$stackName = "$StackPrefix-iam"
$csName = "iam-preview-$(Get-Date -Format 'yyyyMMddHHmmss')"

Write-Host "`nProposed IAM Resources (least-privilege, zero AdministratorAccess, zero static AWS keys):"
Write-Host "  - GitHubAppDeployRole (trust: repo:akintoyesodeinde/copilot-ai-backend:environment:sandbox)"
Write-Host "  - GitHubFrontendReadOnlyVerifyRole (trust: repo:akintoyesodeinde/codepilot-ai-frontend:environment:sandbox)"
Write-Host "  - Ec2InstanceRole + Ec2InstanceProfile (SSM + scoped S3/SQS/CloudWatch only)"
Write-Host "  - ExistingGitHubOidcProviderArn: '$existingArn'"

if (-not $Approve) {
  Write-Host "`nDRY-RUN MODE: No IAM modifications executed. Re-run with -Approve after storage & messaging stacks exist." -ForegroundColor Yellow
  exit 0
}

Write-Host "`nCreating IAM CloudFormation Change Set ($csName)..." -ForegroundColor Cyan
aws cloudformation create-change-set @pArgs `
  --stack-name $stackName `
  --change-set-name $csName `
  --change-set-type CREATE `
  --template-body "file://$iamTemplate" `
  --capabilities CAPABILITY_NAMED_IAM `
  --parameters "ParameterKey=StackPrefix,ParameterValue=$StackPrefix" "ParameterKey=ExistingGitHubOidcProviderArn,ParameterValue=$existingArn"

aws cloudformation wait change-set-create-complete @pArgs --stack-name $stackName --change-set-name $csName
aws cloudformation describe-change-set @pArgs --stack-name $stackName --change-set-name $csName --query "Changes[].ResourceChange.{Action:Action,LogicalId:LogicalResourceId,Type:ResourceType}" --output table

aws cloudformation execute-change-set @pArgs --stack-name $stackName --change-set-name $csName
aws cloudformation wait stack-create-complete @pArgs --stack-name $stackName
Write-Host "[OK] IAM stack '$stackName' deployed cleanly." -ForegroundColor Green
exit 0
