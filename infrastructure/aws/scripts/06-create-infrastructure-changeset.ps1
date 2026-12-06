<#
.SYNOPSIS
  Script 06 — Preview infrastructure changes using CloudFormation Change Sets WITHOUT executing them.
.DESCRIPTION
  Displays verified AWS account ID, region, exact stacks & resources to be created,
  estimated monthly cost, and security implications. Creates preview change sets without executing.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [string]$StackPrefix = "codepilot-ai-sandbox",
  [Parameter(Mandatory = $true)]
  [string]$AlertEmailAddress,
  [Parameter(Mandatory = $true)]
  [SecureString]$DbMasterPassword,
  [string]$ExistingGitHubOidcProviderArn = "",
  [string]$AppDomain = "",
  [ValidateSet("gp3", "gp2")]
  [string]$StorageType = "gp3"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

$identity = aws sts get-caller-identity @pArgs --output json | ConvertFrom-Json
$templateDir = (Resolve-Path (Join-Path $PSScriptRoot "..\templates")).Path
$changeSetId = "preview-$(Get-Date -Format 'yyyyMMddHHmmss')"

Write-Host "=== CodePilot AI — Script 06: Infrastructure Change Set Preview (NO EXECUTION) ===" -ForegroundColor Cyan
Write-Host "AWS Account ID  : $($identity.Account)"
Write-Host "AWS Principal   : $($identity.Arn)"
Write-Host "AWS Region      : $Region"
Write-Host "Stack Prefix    : $StackPrefix"
Write-Host "Change Set Tag  : $changeSetId`n"

Write-Host "Planned Resources Summary:" -ForegroundColor Yellow
Write-Host "  1. $StackPrefix-network     : 1 VPC, 1 public subnet, 2 private DB subnets, IGW, App SG (80/443 only), RDS SG (3306 from App SG)"
Write-Host "  2. $StackPrefix-storage     : 1 private AES-256 S3 bucket (Block Public Access, 7d/90d expiry)"
Write-Host "  3. $StackPrefix-messaging   : 1 SQS primary queue + 1 SQS DLQ"
Write-Host "  4. $StackPrefix-iam         : GitHub OIDC provider (reused if present), scoped deploy role, EC2 role/profile"
Write-Host "  5. $StackPrefix-database    : 1 x RDS MySQL 8.4 db.t3.micro, 20 GB $StorageType, Single-AZ, private, encrypted, TLS ON"
Write-Host "  6. $StackPrefix-application : EC2 Launch Template + 1 x t3a.micro (standard CPU credits, 20 GB gp3, IMDSv2) + 1 EIP"
Write-Host "  7. $StackPrefix-monitoring  : 5 CloudWatch log groups (7d) + 7 essential alarms + SNS alert topic"
Write-Host "  8. $StackPrefix-budget      : AWS Budgets notifications at `$1, `$5, `$10 actual & `$10 forecasted (alerting only)"

Write-Host "`nSecurity Posture: Zero SSH port 22, private RDS (not publicly accessible), zero static AWS keys in GitHub Actions."
Write-Host "Estimated Post-Credit Run Rate ($Region): ~`$27.32-`$28.32/mo 24/7; Free Trial credits cover eligible charges until depleted.`n"

# Create non-executing preview change set for independent root stacks (network, storage, messaging, budget)
$independentStacks = @(
  @{ Name = "$StackPrefix-network";   File = "network.yaml";   Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix") },
  @{ Name = "$StackPrefix-storage";   File = "storage.yaml";   Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix") },
  @{ Name = "$StackPrefix-messaging"; File = "messaging.yaml"; Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix") },
  @{ Name = "$StackPrefix-budget";    File = "budget.yaml";    Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix", "ParameterKey=AlertEmailAddress,ParameterValue=$AlertEmailAddress", "ParameterKey=MonthlyBudgetLimitUsd,ParameterValue=10") }
)

foreach ($st in $independentStacks) {
  $exists = $false
  aws cloudformation describe-stacks @pArgs --stack-name $st.Name 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) { $exists = $true }
  $csType = if ($exists) { "UPDATE" } else { "CREATE" }

  Write-Host "Creating preview change set for $($st.Name) ($csType)..." -ForegroundColor Cyan
  $cmdArgs = @("cloudformation", "create-change-set") + $pArgs + @(
    "--stack-name", $st.Name,
    "--change-set-name", $changeSetId,
    "--change-set-type", $csType,
    "--template-body", "file://$(Join-Path $templateDir $st.File)",
    "--parameters"
  ) + $st.Params
  & aws @cmdArgs | Out-Null
  aws cloudformation wait change-set-create-complete @pArgs --stack-name $st.Name --change-set-name $changeSetId
  aws cloudformation describe-change-set @pArgs --stack-name $st.Name --change-set-name $changeSetId `
    --query "Changes[].ResourceChange.{Action:Action,LogicalId:LogicalResourceId,ResourceType:ResourceType}" --output table
}

Write-Host "`nNOTE: Dependent stacks (iam, database, application, monitoring) import CloudFormation outputs from network/storage/messaging;" -ForegroundColor Yellow
Write-Host "Script 07 creates and displays each dependent stack's change set immediately prior to execution ONLY when -ApproveChangeSet is supplied." -ForegroundColor Yellow
Write-Host "`nNO RESOURCES HAVE BEEN PROVISIONED. Review carefully, then run Script 07 with -ApproveChangeSet to deploy." -ForegroundColor Green
exit 0
