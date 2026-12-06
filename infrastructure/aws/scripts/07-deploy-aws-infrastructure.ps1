<#
.SYNOPSIS
  Script 07 — Provision CodePilot AI AWS Sandbox stacks ONLY after explicit approval.
.DESCRIPTION
  Refuses to execute without -ApproveChangeSet. Uses CloudFormation change sets in dependency order:
  network -> storage -> messaging -> budget -> iam -> database -> application -> monitoring.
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
  [string]$StorageType = "gp3",
  [switch]$ApproveChangeSet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not $ApproveChangeSet) {
  Write-Host "STOP: -ApproveChangeSet was NOT supplied. No live AWS resources will be provisioned." -ForegroundColor Yellow
  Write-Host "Preview first using .\06-create-infrastructure-changeset.ps1, then re-run with -ApproveChangeSet."
  exit 2
}

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

$identity = aws sts get-caller-identity @pArgs --output json | ConvertFrom-Json
$templateDir = (Resolve-Path (Join-Path $PSScriptRoot "..\templates")).Path
$plainDbPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
  [Runtime.InteropServices.Marshal]::SecureStringToBSTR($DbMasterPassword)
)

try {
  Write-Host "=== CodePilot AI — Script 07: Approved AWS Infrastructure Provisioning ===" -ForegroundColor Cyan
  Write-Host "Account: $($identity.Account) | Principal: $($identity.Arn) | Region: $Region`n"

  # Auto-detect existing GitHub OIDC provider if not provided
  if (-not $ExistingGitHubOidcProviderArn) {
    $detected = aws iam list-open-id-connect-providers @pArgs --query "OpenIDConnectProviderList[?contains(Arn, 'token.actions.githubusercontent.com')].Arn" --output text 2>$null
    if ($LASTEXITCODE -eq 0 -and $detected -and $detected.Trim() -ne "") {
      $ExistingGitHubOidcProviderArn = ($detected.Trim() -split "\s+")[0]
      Write-Host "[OK] Reusing existing GitHub OIDC provider: $ExistingGitHubOidcProviderArn" -ForegroundColor Green
    }
  }

  $orderedStacks = @(
    @{ Name = "$StackPrefix-network";     File = "network.yaml";     Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix") },
    @{ Name = "$StackPrefix-storage";     File = "storage.yaml";     Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix") },
    @{ Name = "$StackPrefix-messaging";   File = "messaging.yaml";   Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix") },
    @{ Name = "$StackPrefix-budget";      File = "budget.yaml";      Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix", "ParameterKey=AlertEmailAddress,ParameterValue=$AlertEmailAddress", "ParameterKey=MonthlyBudgetLimitUsd,ParameterValue=10") },
    @{ Name = "$StackPrefix-iam";         File = "iam.yaml";         Caps = @("CAPABILITY_NAMED_IAM"); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix", "ParameterKey=ExistingGitHubOidcProviderArn,ParameterValue=$ExistingGitHubOidcProviderArn") },
    @{ Name = "$StackPrefix-database";    File = "database.yaml";    Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix", "ParameterKey=StorageType,ParameterValue=$StorageType", "ParameterKey=DbMasterPassword,ParameterValue=$plainDbPass") },
    @{ Name = "$StackPrefix-application"; File = "application.yaml"; Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix", "ParameterKey=AppDomain,ParameterValue=$AppDomain") },
    @{ Name = "$StackPrefix-monitoring";  File = "monitoring.yaml";  Caps = @(); Params = @("ParameterKey=StackPrefix,ParameterValue=$StackPrefix", "ParameterKey=AlertEmailAddress,ParameterValue=$AlertEmailAddress") }
  )

  foreach ($st in $orderedStacks) {
    $csName = "approved-$(Get-Date -Format 'yyyyMMddHHmmss')"
    $stackStatus = aws cloudformation describe-stacks @pArgs --stack-name $st.Name --query "Stacks[0].StackStatus" --output text 2>$null
    $isUpdate = ($LASTEXITCODE -eq 0 -and $stackStatus -and $stackStatus -ne "REVIEW_IN_PROGRESS")
    $csType = if ($isUpdate) { "UPDATE" } else { "CREATE" }

    Write-Host "`n--- Deploying $($st.Name) via Change Set ($csType) ---" -ForegroundColor Cyan
    $argsList = @("cloudformation", "create-change-set") + $pArgs + @(
      "--stack-name", $st.Name,
      "--change-set-name", $csName,
      "--change-set-type", $csType,
      "--template-body", "file://$(Join-Path $templateDir $st.File)",
      "--parameters"
    ) + $st.Params
    if ($st.Caps.Count -gt 0) {
      $argsList += @("--capabilities") + $st.Caps
    }
    & aws @argsList | Out-Null

    aws cloudformation wait change-set-create-complete @pArgs --stack-name $st.Name --change-set-name $csName 2>$null
    $desc = aws cloudformation describe-change-set @pArgs --stack-name $st.Name --change-set-name $csName --output json | ConvertFrom-Json
    if ($desc.Status -eq "FAILED" -and $desc.StatusReason -match "didn't contain changes") {
      Write-Host "[OK] No changes for $($st.Name); skipping execution." -ForegroundColor Green
      aws cloudformation delete-change-set @pArgs --stack-name $st.Name --change-set-name $csName | Out-Null
      continue
    }

    aws cloudformation execute-change-set @pArgs --stack-name $st.Name --change-set-name $csName
    $waitCmd = if ($isUpdate) { "stack-update-complete" } else { "stack-create-complete" }
    aws cloudformation wait $waitCmd @pArgs --stack-name $st.Name
    Write-Host "[OK] Stack $($st.Name) completed." -ForegroundColor Green
  }

  Write-Host "`nAll 8 sandbox CloudFormation stacks deployed cleanly. Next: populate SSM parameters & run Script 08." -ForegroundColor Green
} finally {
  $plainDbPass = $null
}
exit 0
