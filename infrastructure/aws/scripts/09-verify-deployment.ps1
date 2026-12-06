<#
.SYNOPSIS
  Script 09 — End-to-end verification of AWS Sandbox infrastructure, containers, DB, SQS, and smoke checks.
#>
[CmdletBinding()]
param(
  [string]$ProfileName = $env:AWS_PROFILE,
  [string]$Region = "us-east-1",
  [string]$StackPrefix = "codepilot-ai-sandbox",
  [string]$BaseUrl = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$pArgs = @("--region", $Region)
if ($ProfileName) { $pArgs += @("--profile", $ProfileName) }

Write-Host "=== CodePilot AI — Script 09: Live Deployment Verification ===" -ForegroundColor Cyan

# 1. Verify EC2 sizing and state
$ec2Id = aws cloudformation describe-stacks @pArgs --stack-name "$StackPrefix-application" --query "Stacks[0].Outputs[?OutputKey=='AppInstanceId'].OutputValue" --output text
$pubIp = aws cloudformation describe-stacks @pArgs --stack-name "$StackPrefix-application" --query "Stacks[0].Outputs[?OutputKey=='AppPublicIp'].OutputValue" --output text
$ec2   = aws ec2 describe-instances @pArgs --instance-ids $ec2Id --query "Reservations[0].Instances[0].{State:State.Name,Type:InstanceType,Imds:MetadataOptions.HttpTokens}" --output json | ConvertFrom-Json
Write-Host "[EC2] $ec2Id | State=$($ec2.State) | Type=$($ec2.Type) | IMDSv2=$($ec2.Imds) | PublicIP=$pubIp"
if (($ec2.Type -notin @("t3.micro", "t3a.micro")) -or $ec2.Imds -ne "required") { Write-Error "EC2 invariant violation!"; exit 1 }

# 2. Verify RDS sizing, private accessibility, and 20 GB allocation
$rdsId = aws cloudformation describe-stacks @pArgs --stack-name "$StackPrefix-database" --query "Stacks[0].Outputs[?OutputKey=='RdsInstanceId'].OutputValue" --output text
$rds   = aws rds describe-db-instances @pArgs --db-instance-identifier $rdsId --query "DBInstances[0].{Status:DBInstanceStatus,Class:DBInstanceClass,Storage:AllocatedStorage,Public:PubliclyAccessible,Encrypted:StorageEncrypted,MultiAZ:MultiAZ,Engine:EngineVersion}" --output json | ConvertFrom-Json
Write-Host "[RDS] $rdsId | Status=$($rds.Status) | Class=$($rds.Class) | Storage=$($rds.Storage)GB | Public=$($rds.Public) | Encrypted=$($rds.Encrypted) | MultiAZ=$($rds.MultiAZ) | MySQL=$($rds.Engine)"
if ($rds.Class -ne "db.t3.micro" -or $rds.Storage -ne 20 -or $rds.Public -ne $false -or $rds.Encrypted -ne $true) {
  Write-Error "RDS invariant violation!"
  exit 1
}

# 3. Verify containers, worker heartbeat, memory usage, and restart counts via SSM
$checkScript = @(
  "set -euo pipefail",
  "docker ps --format 'table {{.Names}}\t{{.Status}}'",
  "docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.CPUPerc}}'",
  "free -m",
  "df -h /",
  "docker exec codepilot-backend curl -fsS http://127.0.0.1:4000/api/v1/health/ready",
  "echo ''",
  "docker exec codepilot-worker cat /tmp/codepilot-worker-heartbeat"
)
$cmdId = aws ssm send-command @pArgs --document-name "AWS-RunShellScript" --instance-ids $ec2Id --parameters (@{ commands = $checkScript } | ConvertTo-Json -Compress) --query "Command.CommandId" --output text
aws ssm wait command-executed @pArgs --command-id $cmdId --instance-id $ec2Id
$inv = aws ssm get-command-invocation @pArgs --command-id $cmdId --instance-id $ec2Id --output json | ConvertFrom-Json
Write-Host "`n--- Host & Container Telemetry ---`n$($inv.StandardOutputContent)"

# 4. External HTTP/HTTPS endpoint smoke checks
$target = if ($BaseUrl) { $BaseUrl.TrimEnd("/") } else { "https://$pubIp" }
Write-Host "`nRunning external smoke checks against $target ..." -ForegroundColor Yellow
foreach ($ep in @("/api/v1/health/live", "/api/v1/health/ready", "/api/v1/openapi.json", "/")) {
  $code = curl.exe -k -s -o NUL -w "%{http_code}" "$target$ep"
  Write-Host "  GET $ep -> HTTP $code"
  if ($code -ne "200") { Write-Warning "Non-200 response on $ep ($code)" }
}

Write-Host "`n[OK] Deployment verification completed." -ForegroundColor Green
exit 0
