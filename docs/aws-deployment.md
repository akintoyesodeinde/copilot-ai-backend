# CodePilot AI — AWS Free Trial Sandbox Deployment Architecture (`t3a.micro` + `db.t3.micro`)

## 1. Network & Cloud Topology

```mermaid
flowchart TB
    subgraph Internet
        Browser["Users & GitHub Webhooks"]
        GHA["GitHub Actions (OIDC — Zero Static AWS Keys)"]
        DH["Docker Hub (Immutable @sha256 Digests)"]
    end

    subgraph AWS["AWS Free Trial Account (us-east-1 — Single-Region Sandbox)"]
        OIDC["IAM OIDC Deploy Role (environment:sandbox)"]
        SSM["AWS Systems Manager (Parameter Store & Session Manager)"]
        CW["CloudWatch Logs (7d) & 7 Alarms"]
        Budget["AWS Budgets Alerts ($1 / $5 / $10 — Alerting Only)"]
        SQS["Amazon SQS Queue + DLQ"]
        S3["Private S3 Artifacts Bucket (AES-256)"]

        subgraph VPC["VPC 10.42.0.0/16"]
            subgraph PubSub["Public Subnet 10.42.1.0/24 (AZ-a)"]
                EC2["1 x EC2 t3a.micro (Launch Template, 1 GiB RAM, Standard Credits, IMDSv2, 20 GB gp3)\nNginx TLS + Frontend (256m) + Backend (320m) + Worker (256m)"]
            end
            subgraph PrivSub["Private DB Subnets (AZ-a + AZ-b)"]
                RDS["1 x Private Single-AZ RDS MySQL 8.4 (db.t3.micro, 20 GB SSD)\nTLS Enforced, PubliclyAccessible=false, Autoscaling Disabled"]
            end
        end
    end

    Browser -->|HTTPS 443| EC2
    GHA -->|AssumeRoleWithWebIdentity| OIDC
    OIDC -->|ssm:SendCommand| SSM
    SSM -->|Atomic Rollout + Secrets| EC2
    EC2 -->|Pull Digest-Pinned Images| DH
    EC2 -->|"TCP 3306 (App SG Only)"| RDS
    EC2 <--> SQS
    EC2 <--> S3
    EC2 --> CW
```

## 2. Modular CloudFormation Templates (`infrastructure/aws/templates/`)

All taggable resources carry `Project=CodePilotAI`, `Environment=Sandbox`, `ManagedBy=CloudFormation`, and `CostCenter=Portfolio`:

1. **`network.yaml`:** 1 VPC, IGW, 1 public app subnet, 2 private DB subnets across 2 AZs, route tables, `AppHostSecurityGroup` (ports `80`/`443` only; **zero SSH port 22**), `RdsSecurityGroup` (TCP `3306` strictly from `AppHostSecurityGroup`), RDS DB subnet group. Zero NAT Gateway or Load Balancers.
2. **`storage.yaml`:** 1 private AES-256 S3 artifact bucket with Block Public Access, HTTPS-only bucket policy, and 7d/90d lifecycle expiry.
3. **`messaging.yaml`:** 1 SQS primary analysis queue (long polling, visibility timeout 120s, redrive `maxReceiveCount: 3`) + 1 SQS DLQ.
4. **`iam.yaml`:** GitHub Actions OIDC provider (reuses existing provider when `ExistingGitHubOidcProviderArn` is supplied), least-privilege `GitHubAppDeployRole` restricted to `akintoyesodeinde/copilot-ai-backend` (`environment:sandbox`), read-only `GitHubFrontendReadOnlyVerifyRole`, and `Ec2InstanceRole` / `Ec2InstanceProfile` scoped strictly to sandbox SSM/S3/SQS/CloudWatch resources (zero `AdministratorAccess`).
5. **`database.yaml`:** Strictly `1 x db.t3.micro` private Single-AZ encrypted RDS MySQL 8.4 LTS instance with **20 GB** SSD storage, storage autoscaling disabled, `PubliclyAccessible: false`, `require_secure_transport=ON`, and `max_connections=50`.
6. **`application.yaml`:** EC2 Launch Template + strictly `1 x t3a.micro` (AL2023 x86_64, `CpuCredits: standard`, encrypted 20 GB `gp3`, IMDSv2 `HttpTokens: required`, idempotent user data bootstrap with 1024 MiB emergency swap & log rotation) + optional single Elastic IP.
7. **`monitoring.yaml`:** 5 CloudWatch log groups (7-day retention), 7 essential CloudWatch alarms (within the 10-alarm free allowance), and SNS alert topic.
8. **`budget.yaml`:** AWS Budgets monthly cost alerts at **\$1**, **\$5**, and **\$10** actual plus **\$10** forecasted (**alerting only — not a hard spending cap**).
9. **`main.yaml`:** Optional nested-stack orchestrator entrypoint referencing all 8 modular templates.

## 3. Windows PowerShell Operator Scripts (`infrastructure/aws/scripts/`)

1. `.\01-check-aws-prerequisites.ps1` — Verify PowerShell, AWS CLI, Git, GitHub CLI, Node.js, Docker, and directories.
2. `.\02-verify-aws-authentication.ps1` — Authenticate via temporary credentials (`aws login` or IAM Identity Center SSO) and verify Account ID for `zakinssodeinde123@gmail.com`.
3. `.\03-check-aws-free-tier-and-cost.ps1` — Verify regional `t3a.micro` & RDS MySQL 8.4 + `db.t3.micro` compatibility, Free Tier/credit details, and itemized monthly cost.
4. `.\04-setup-github-oidc.ps1` — Preview/create OIDC & IAM stack without duplicating an existing OIDC provider.
5. `.\05-validate-cloudformation.ps1` — Validate all 9 templates locally and via AWS CloudFormation API.
6. `.\06-create-infrastructure-changeset.ps1` — Preview CloudFormation change sets **without executing**.
7. `.\07-deploy-aws-infrastructure.ps1 -ApproveChangeSet` — Provision stacks ONLY after explicit user approval.
8. `.\08-deploy-codepilot-ai.ps1` — Deploy immutable `@sha256` digests via AWS SSM Run Command (zero SSH).
9. `.\09-verify-deployment.ps1` — Verify EC2/RDS sizing, container health, worker heartbeat, memory usage, and HTTP/HTTPS smoke checks.
10. `.\10-review-aws-resources-and-cost.ps1` — Inventory `Project=CodePilotAI` resources and guard against unintended paid infrastructure.
11. `.\11-cleanup-aws-sandbox.ps1 -ConfirmCleanup` — Controlled teardown with interactive confirmation and snapshot/S3 retention warnings.

## 4. Account Verification & Deployment Gate

Live AWS provisioning is strictly gated on authenticating to the verified AWS Free Trial account associated with `zakinssodeinde123@gmail.com` (never provisioning into an unverified or SCP-blocked profile), confirming regional `t3a.micro` and MySQL 8.4 + `db.t3.micro` compatibility via Script 03, reviewing CloudFormation change sets via Script 06, and receiving explicit user approval before executing Script 07.
