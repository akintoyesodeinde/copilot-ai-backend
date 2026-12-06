# CodePilot AI — AWS Free Trial Sandbox Infrastructure (`infrastructure/aws/`)

This directory contains the complete, cost-minimized AWS CloudFormation Infrastructure as Code, IAM least-privilege policies, Amazon Linux 2023 EC2 Launch Template user data bootstrap, 1 GiB RAM production Docker Compose & Nginx runtime files, and 11 ordered Windows PowerShell operator scripts for deploying **CodePilot AI** into an AWS Free Trial sandbox account (`zakinssodeinde123@gmail.com`).

## Strict Sandbox Sizing & Network Guardrails

| Component                  | Mandatory Sandbox Configuration                                                                                                                                                                                             |
| -------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Compute**                | Exactly `1 x t3a.micro` (2 vCPU, 1 GiB RAM, x86_64, AL2023, `CpuCredits: standard`, encrypted 20 GB `gp3` EBS, IMDSv2 required) provisioned via EC2 Launch Template                                                         |
| **Database**               | Exactly `1 x db.t3.micro` Amazon RDS MySQL 8.4 LTS (Single-AZ, 20 GB encrypted SSD, storage autoscaling disabled, `PubliclyAccessible: false`, `require_secure_transport=ON`, private subnets across 2 AZs)                 |
| **Networking**             | 1 VPC (`10.42.0.0/16`), 1 public app subnet, 2 private DB subnets, 1 IGW, App SG (`80`/`443` only, **zero SSH port 22**), RDS SG (`3306` strictly from App SG). Zero NAT Gateways, zero ALB/NLB, zero Redis/OpenSearch/EKS. |
| **Async & Storage**        | 1 SQS primary analysis queue + 1 DLQ (`maxReceiveCount: 3`), 1 private AES-256 S3 artifact bucket with Block Public Access & 7d/90d lifecycle expiry                                                                        |
| **Observability & Alerts** | 5 CloudWatch Log Groups (7-day retention), 7 essential CloudWatch Alarms, AWS Budgets alerts at \$1, \$5, and \$10 actual + \$10 forecasted (alerting only — not a hard spending cap)                                       |
| **CI/CD Auth**             | GitHub Actions IAM OIDC (`token.actions.githubusercontent.com`, `sts.amazonaws.com`) scoped to `environment:sandbox` — **zero static AWS keys**                                                                             |
| **Mandatory Tags**         | `Project=CodePilotAI`, `Environment=Sandbox`, `ManagedBy=CloudFormation`, `CostCenter=Portfolio`                                                                                                                            |

## Ordered Windows PowerShell Execution Guide

Run scripts sequentially from `infrastructure\aws\scripts\`:

1. `.\01-check-aws-prerequisites.ps1` — Verify PowerShell, AWS CLI, Git, GitHub CLI, Node.js, Docker, and repo directories.
2. `.\02-verify-aws-authentication.ps1 -ProfileName codepilot-sandbox -Region us-east-1` — Authenticate via temporary credentials (`aws login` or IAM Identity Center SSO — no root keys) and confirm Account ID for `zakinssodeinde123@gmail.com`.
3. `.\03-check-aws-free-tier-and-cost.ps1 -ProfileName codepilot-sandbox -Region us-east-1` — Verify `t3a.micro` & RDS MySQL 8.4 + `db.t3.micro` regional support, Free Tier/credit details, and itemized cost estimate.
4. `.\04-setup-github-oidc.ps1` — Preview (and optionally deploy with `-Approve`) OIDC provider & IAM roles without creating duplicate OIDC providers.
5. `.\05-validate-cloudformation.ps1` — Run strict local security/sizing invariants + `aws cloudformation validate-template` across all 9 templates.
6. `.\06-create-infrastructure-changeset.ps1` — Preview CloudFormation change sets **without executing**.
7. `.\07-deploy-aws-infrastructure.ps1 -ApproveChangeSet` — Provision stacks ONLY after explicit review & approval.
8. `.\08-deploy-codepilot-ai.ps1` — Deploy immutable `@sha256` digest-pinned images via AWS SSM Run Command (zero SSH).
9. `.\09-verify-deployment.ps1` — Verify EC2/RDS invariants, container health, worker heartbeat, memory usage, and HTTP/HTTPS smoke tests.
10. `.\10-review-aws-resources-and-cost.ps1` — Inspect full `Project=CodePilotAI` inventory and check for zero unexpected paid resources.
11. `.\11-cleanup-aws-sandbox.ps1 -ConfirmCleanup` — Controlled reverse-order stack cleanup with explicit interactive confirmation.
