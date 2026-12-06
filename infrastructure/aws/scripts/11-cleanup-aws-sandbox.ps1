<#
.SYNOPSIS
  Script 11 — Controlled teardown of all CodePilot AI AWS Sandbox CloudFormation stacks.
.DESCRIPTION
  NEVER executes destructively without -ConfirmCleanup AND interactive confirmation.
  Warns explicitly about RDS deletion, automated/final snapshots, retained S3 bucket, and data loss.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [string]$StackPrefix = "codepilot-ai-sandbox",
  [switch]$ConfirmCleanup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Write-Host "=== CodePilot AI — Script 11: Controlled Sandbox Teardown ===" -ForegroundColor Red
Write-Host "WARNING: Deleting these stacks will permanently destroy:" -ForegroundColor Yellow
Write-Host "  - EC2 t3a.micro instance, EBS volume, and Elastic IP"
Write-Host "  - RDS MySQL 8.4 db.t3.micro database (a final snapshot is retained per DeletionPolicy: Snapshot — remember to delete snapshots manually if you want `$0 storage spend!)"
Write-Host "  - SQS analysis queue + DLQ, CloudWatch log groups/alarms, IAM roles, VPC/Subnets, and AWS Budget"
Write-Host "  - NOTE: The S3 artifact bucket has DeletionPolicy: Retain to protect data; empty and delete it manually if desired.`n"

if (-not $ConfirmCleanup) {
  Write-Host "STOP: Dry-run protection active. Re-run with -ConfirmCleanup to proceed." -ForegroundColor Green
  exit 2
}

$typed = Read-Host "Type exact stack prefix '$StackPrefix' to confirm deletion"
if ($typed -ne $StackPrefix) {
  Write-Host "Confirmation did not match. Aborting teardown with zero changes." -ForegroundColor Green
  exit 1
}

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

$reverseStacks = @(
  "$StackPrefix-monitoring",
  "$StackPrefix-application",
  "$StackPrefix-database",
  "$StackPrefix-iam",
  "$StackPrefix-budget",
  "$StackPrefix-messaging",
  "$StackPrefix-storage",
  "$StackPrefix-network"
)

foreach ($st in $reverseStacks) {
  aws cloudformation describe-stacks @pArgs --stack-name $st 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[SKIP] Stack not present: $st"
    continue
  }
  Write-Host "Deleting stack $st ..." -ForegroundColor Yellow
  aws cloudformation delete-stack @pArgs --stack-name $st
  aws cloudformation wait stack-delete-complete @pArgs --stack-name $st
  Write-Host "[OK]   Deleted: $st" -ForegroundColor Green
}

Write-Host "`nTeardown complete. Check RDS Snapshots and S3 Buckets in AWS Console to verify `$0 retained storage if no longer needed." -ForegroundColor Cyan
exit 0
