# CodePilot AI — CI/CD, Container Release & Authoritative Sandbox Deployment Pipeline

## 1. Independent CI, Release & Authoritative Orchestrated Deployment Flow

```mermaid
flowchart LR
    Push["Push / PR to main"] --> CI["Independent CI (ci.yml)\nLint, Typecheck, Tests, Audit, SBOM, Buildx + Trivy Image Scan"]
    Tag["Semver Tag v*.*.* or Dispatch"] --> Rel["Independent Release (release.yml)\nVerify CI -> Trivy Gate -> CycloneDX SBOM -> Docker Hub Immutable @sha256"]
    Rel --> DH["Docker Hub\nbackend / worker / frontend\n:sha-<commit> + :<semver> + @sha256 Digest"]
    DH --> Deploy["Authoritative Deploy Orchestrator (copilot-ai-backend/.github/workflows/deploy-sandbox.yml)"]
    Deploy --> OIDC["AWS IAM OIDC (environment:sandbox)\nAssumeRoleWithWebIdentity (Zero Static AWS Keys)"]
    OIDC --> Guard["Pre-Flight Invariants\nAccount ID, t3a.micro, db.t3.micro 20GB, Private RDS, Backups"]
    Guard --> SSM["Serialized SSM Run Command\n(concurrency: sandbox-deployment + flock)"]
    SSM --> Rollout["EC2 deploy-release.sh\nHydrate SSM -> Pull @sha256 -> prisma migrate deploy -> Compose Up -> Verify (Auto-Rollback on Failure)"]
```

## 2. Supply-Chain & Deployment Security Guarantees

- **Zero Static AWS Credentials:** Neither repository stores `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, or `AWS_SESSION_TOKEN`. Deployment uses `permissions: { contents: read, id-token: write }` and `aws-actions/configure-aws-credentials` restricted to `environment:sandbox`.
- **Pinned Third-Party Actions:** Every external GitHub Action across `ci.yml`, `release.yml`, and `deploy-sandbox.yml` is pinned to a full 40-character commit SHA.
- **Trivy Container Image Scanning & CycloneDX SBOMs:** Both CI and Release workflows scan every built container image (`codepilot-ai-backend`, `codepilot-ai-worker`, `codepilot-ai-frontend`) with Trivy (`CRITICAL,HIGH`, `--ignore-unfixed`, failing on fixable issues) and upload CycloneDX SBOM artifacts.
- **Immutable `@sha256` Digests Only:** No uncontrolled `:latest` tags are pushed or deployed; `deploy-release.sh` rejects any manifest missing 64-hex `@sha256:` image digests.
- **Authoritative Single Orchestrator & Automatic Rollback:** Only `copilot-ai-backend/.github/workflows/deploy-sandbox.yml` mutates the single `t3a.micro` sandbox host, guarded by GitHub workflow `concurrency: sandbox-deployment` and EC2 `flock`. On verification failure, `deploy-release.sh` automatically restores `previous.json` images without auto-reversing forward-only Prisma database migrations.

## 3. Required GitHub Repository Configuration (When Enabling Live Release/CD)

| Repository              | Kind     | Name                        | Purpose                                                       |
| ----------------------- | -------- | --------------------------- | ------------------------------------------------------------- |
| Backend & Frontend      | Secret   | `DOCKERHUB_USERNAME`        | Docker Hub namespace for image publishing                     |
| Backend & Frontend      | Secret   | `DOCKERHUB_TOKEN`           | Scoped Docker Hub personal access token                       |
| Frontend (Optional)     | Secret   | `CROSS_REPO_DISPATCH_TOKEN` | Narrowly scoped token to trigger backend `deploy-sandbox.yml` |
| Backend (`sandbox` env) | Variable | `AWS_DEPLOY_ROLE_ARN`       | `GitHubAppDeployRoleArn` output from `iam.yaml`               |
| Backend (`sandbox` env) | Variable | `AWS_ACCOUNT_ID`            | Verified AWS Free Trial account ID                            |
| Backend (`sandbox` env) | Variable | `AWS_REGION`                | Target AWS region (`us-east-1`)                               |
| Backend (`sandbox` env) | Variable | `SANDBOX_EC2_INSTANCE_ID`   | `AppInstanceId` output from `application.yaml`                |
| Backend (`sandbox` env) | Variable | `SANDBOX_RDS_INSTANCE_ID`   | `RdsInstanceId` output from `database.yaml`                   |
