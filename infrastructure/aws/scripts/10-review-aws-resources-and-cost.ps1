<#
.SYNOPSIS
  Script 10 — Review all CodePilot AI AWS resources and check for unexpected paid infrastructure.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

Write-Host "=== CodePilot AI — Script 10: AWS Resource Inventory & Cost Hygiene Check ===" -ForegroundColor Cyan

Write-Host "`n1) Tagged Project=CodePilotAI Resources:" -ForegroundColor Yellow
aws resourcegroupstaggingapi get-resources @pArgs --tag-filters "Key=Project,Values=CodePilotAI" --query "ResourceTagMappingList[].ResourceARN" --output table

Write-Host "`n2) Checking EC2 instances in $Region (expect strictly 1 t3a.micro):" -ForegroundColor Yellow
aws ec2 describe-instances @pArgs --filters "Name=tag:Project,Values=CodePilotAI" --query "Reservations[].Instances[].{Id:InstanceId,Type:InstanceType,State:State.Name,PublicIp:PublicIpAddress}" --output table

Write-Host "`n3) Checking RDS instances in $Region (expect strictly 1 db.t3.micro, 20 GB):" -ForegroundColor Yellow
aws rds describe-db-instances @pArgs --query "DBInstances[].{Id:DBInstanceIdentifier,Class:DBInstanceClass,StorageGB:AllocatedStorage,Public:PubliclyAccessible,MultiAZ:MultiAZ,Status:DBInstanceStatus}" --output table

Write-Host "`n4) Expensive Unintended Resource Guard (expect ZERO NAT Gateways & ZERO Load Balancers):" -ForegroundColor Yellow
$nats = aws ec2 describe-nat-gateways @pArgs --filter "Name=state,Values=available,pending" --query "NatGateways[].NatGatewayId" --output json | ConvertFrom-Json
$elbs = aws elbv2 describe-load-balancers @pArgs --query "LoadBalancers[].LoadBalancerName" --output json | ConvertFrom-Json
Write-Host "  Active NAT Gateways   : $($nats.Count)"
Write-Host "  Active Load Balancers : $($elbs.Count)"
if ($nats.Count -gt 0 -or $elbs.Count -gt 0) {
  Write-Warning "Unexpected expensive networking resources detected! Review immediately."
}

Write-Host "`n5) Current Month Cost Explorer Summary (best-effort):" -ForegroundColor Yellow
$start = (Get-Date -Day 1).ToString("yyyy-MM-dd")
$end   = (Get-Date).AddDays(1).ToString("yyyy-MM-dd")
aws ce get-cost-and-usage @pArgs --time-period "Start=$start,End=$end" --granularity MONTHLY --metrics "UnblendedCost" --output table 2>$null
if ($LASTEXITCODE -ne 0) {
  Write-Host "  [INFO] Cost Explorer CLI access not enabled/permitted. Review live spend in AWS Console > Billing > Bills." -ForegroundColor Yellow
}
exit 0
