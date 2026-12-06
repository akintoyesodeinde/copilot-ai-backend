<#
.SYNOPSIS
  Script 03 — Validate AWS Free Trial eligibility, instance availability, RDS MySQL 8.4 compatibility, and cost.
.DESCRIPTION
  Read-only script that checks:
  - Availability of EC2 t3a.micro in the selected region
  - Availability of RDS MySQL 8.4 + db.t3.micro + supported SSD storage types
  - Free Tier / Billing / Cost Explorer information where CLI permissions allow
  - Prints exact AWS Console instructions whenever billing permissions are restricted.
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

Write-Host "=== CodePilot AI — Script 03: Free Trial Eligibility, Compatibility & Cost Validation ===" -ForegroundColor Cyan

$id = (aws sts get-caller-identity @pArgs --output json | ConvertFrom-Json)
Write-Host "Account: $($id.Account) | Principal: $($id.Arn) | Region: $Region`n"

Write-Host "1) Checking EC2 t3a.micro availability in $Region..." -ForegroundColor Yellow
$ec2Offer = aws ec2 describe-instance-type-offerings @pArgs --location-type availability-zone --filters "Name=instance-type,Values=t3a.micro" --query "InstanceTypeOfferings[].Location" --output json 2>&1
if ($LASTEXITCODE -eq 0) {
  $azs = $ec2Offer | ConvertFrom-Json
  if ($azs.Count -gt 0) {
    Write-Host "   [OK] t3a.micro is available in AZs: $($azs -join ', ')" -ForegroundColor Green
  } else {
    Write-Error "   [BLOCKER] t3a.micro is NOT available in $Region."
    exit 1
  }
} else {
  Write-Warning "   Unable to query EC2 offerings ($ec2Offer). Verify IAM permissions."
}

Write-Host "`n2) Checking RDS MySQL 8.4 + db.t3.micro compatibility in $Region..." -ForegroundColor Yellow
$rdsOpts = aws rds describe-orderable-db-instance-options @pArgs --engine mysql --db-instance-class db.t3.micro --query "OrderableDBInstanceOptions[?starts_with(EngineVersion, '8.4')].{Version:EngineVersion,Storage:StorageType,MultiAZ:MultiAZCapable}" --output json 2>&1
if ($LASTEXITCODE -eq 0) {
  $parsedRds = $rdsOpts | ConvertFrom-Json
  if ($parsedRds.Count -gt 0) {
    $versions = ($parsedRds | Select-Object -ExpandProperty Version -Unique) -join ", "
    $storages = ($parsedRds | Select-Object -ExpandProperty Storage -Unique) -join ", "
    Write-Host "   [OK] db.t3.micro supports MySQL 8.4 version(s): $versions" -ForegroundColor Green
    Write-Host "   [OK] Supported storage types: $storages" -ForegroundColor Green
  } else {
    Write-Error "   [BLOCKER] MySQL 8.4 is NOT orderable with db.t3.micro in $Region. STOP and report before changing requirements."
    exit 1
  }
} else {
  Write-Warning "   Unable to query RDS orderable options ($rdsOpts). Verify IAM permissions."
}

Write-Host "`n3) Checking AWS Free Tier usage / account credits (best-effort read-only)..." -ForegroundColor Yellow
$ftOut = aws freetier get-free-tier-usage @pArgs --output json 2>&1
if ($LASTEXITCODE -eq 0) {
  Write-Host "   [OK] Retrieved Free Tier usage records." -ForegroundColor Green
  $ftOut
} else {
  Write-Host "   [INFO] CLI billing/Free Tier query not permitted for this identity. Verify manually in AWS Console:" -ForegroundColor Yellow
  Write-Host "     -> Open AWS Console > Billing and Cost Management > Free Tier (check remaining credits & plan type)"
  Write-Host "     -> Open AWS Console > Billing and Cost Management > Credits (check exact USD balance & expiration date)"
  Write-Host "     -> Open AWS Console > Billing and Cost Management > Cost Explorer"
}

Write-Host "`n4) Standard On-Demand Reference Estimate ($Region, 730 hrs/mo, assuming ZERO credits):" -ForegroundColor Cyan
Write-Host "   - EC2 1 x t3a.micro (standard CPU credits): ~`$6.86/mo (`$0.0094/hr)"
Write-Host "   - EBS 20 GB gp3 encrypted root volume     : ~`$1.60/mo (`$0.08/GB-mo)"
Write-Host "   - Public IPv4 (1 x EIP or ephemeral IPv4) : ~`$3.65/mo (`$0.005/hr)"
Write-Host "   - RDS 1 x db.t3.micro Single-AZ MySQL 8.4 : ~`$12.41/mo (`$0.017/hr)"
Write-Host "   - RDS 20 GB gp3/gp2 encrypted storage     : ~`$2.30/mo (`$0.115/GB-mo)"
Write-Host "   - S3 + SQS + CloudWatch (7d, 7 alarms)    : ~`$0.50 - `$1.50/mo (within free tier at sandbox volume)"
Write-Host "   - NAT Gateway / ALB / Multi-AZ            : `$0.00 (intentionally omitted)"
Write-Host "   -----------------------------------------------------------------------"
Write-Host "   - Estimated 24/7 Post-Credit Run Rate     : ~`$27.32 - `$28.32/month"
Write-Host "   - With Free Trial Credits / Free Tier     : Covered by remaining credits until depleted or expired; Public IPv4 (`$3.65/mo) and post-credit usage accrue charges."
Write-Host "   - Stopped between demos (EC2+RDS stopped) : ~`$7.55/mo (20GB EBS + 20GB RDS + 1 EIP), or `$0.00 after 11-cleanup-aws-sandbox.ps1."
exit 0
