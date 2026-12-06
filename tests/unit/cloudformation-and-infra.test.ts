import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

const ROOT = process.cwd();
const AWS_DIR = path.join(ROOT, 'infrastructure', 'aws');
const CFN_DIR = path.join(AWS_DIR, 'templates');

function readCfn(filename: string): string {
  return fs.readFileSync(path.join(CFN_DIR, filename), 'utf8');
}

describe('Phase 4 — AWS Free Trial Sandbox IaC (t3a.micro + db.t3.micro), Scripts & OIDC Security Guards', () => {
  it('enforces zero public SSH, zero NAT/ALB, mandatory tags, and private RDS isolation in network.yaml', () => {
    const net = readCfn('network.yaml');
    expect(net).toContain("AWSTemplateFormatVersion: '2010-09-09'");
    expect(net).toContain('AWS::EC2::VPC');
    expect(net).toContain('PrivateDbSubnetA');
    expect(net).toContain('PrivateDbSubnetB');
    expect(net).toContain('Value: CodePilotAI');
    expect(net).toContain('Value: Sandbox');
    expect(net).toContain('Value: CloudFormation');
    expect(net).toContain('Value: Portfolio');
    // Port 22 must NEVER be exposed
    expect(net).not.toMatch(/FromPort:\s*22\b/);
    expect(net).not.toMatch(/ToPort:\s*22\b/);
    // Zero NAT Gateway or Load Balancers
    expect(net).not.toContain('AWS::EC2::NatGateway');
    expect(net).not.toContain('AWS::ElasticLoadBalancingV2::LoadBalancer');
    // RDS security group only accepts TCP 3306 from AppHostSecurityGroup
    expect(net).toContain('SourceSecurityGroupId: !Ref AppHostSecurityGroup');
    expect(net).toContain('FromPort: 3306');
  });

  it('enforces strictly 1 x private encrypted MySQL 8.4 db.t3.micro with 20 GB storage and autoscaling disabled in database.yaml', () => {
    const db = readCfn('database.yaml');
    expect(db).toContain('DBInstanceClass: db.t3.micro');
    expect(db).toContain('AllocatedStorage: 20');
    expect(db).toContain('PubliclyAccessible: false');
    expect(db).toContain('StorageEncrypted: true');
    expect(db).toContain('MultiAZ: false');
    expect(db).toContain("require_secure_transport: 'ON'");
    expect(db).not.toContain('MaxAllocatedStorage');
  });

  it('enforces strictly 1 x micro Launch Template (t3.micro/t3a.micro), standard CPU credits, 20 GB encrypted gp3, and IMDSv2 in application.yaml', () => {
    const app = readCfn('application.yaml');
    expect(app).toContain('AWS::EC2::LaunchTemplate');
    expect(app).toContain('- t3.micro');
    expect(app).toContain('- t3a.micro');
    expect(app).not.toContain('t3.small');
    expect(app).not.toContain('t3.medium');
    expect(app).toContain('CpuCredits: standard');
    expect(app).toContain('HttpTokens: required');
    expect(app).toContain('Encrypted: true');
    expect(app).toContain('Default: 20');
  });

  it('enforces private AES256 S3 bucket, SQS DLQ, scoped OIDC IAM roles with zero AdministratorAccess, and low-threshold budgets', () => {
    const storage = readCfn('storage.yaml');
    expect(storage).toContain('BlockPublicAcls: true');
    expect(storage).toContain('RestrictPublicBuckets: true');
    expect(storage).toContain('SSEAlgorithm: AES256');

    const sqs = readCfn('messaging.yaml');
    expect(sqs).toContain('AnalysisDeadLetterQueue');
    expect(sqs).toContain('maxReceiveCount: 3');

    const iam = readCfn('iam.yaml');
    expect(iam).toContain('ExistingGitHubOidcProviderArn');
    expect(iam).toContain('sts:AssumeRoleWithWebIdentity');
    expect(iam).toContain('token.actions.githubusercontent.com:aud: sts.amazonaws.com');
    expect(iam).toContain('repo:${GithubOrg}/${BackendRepoName}:environment:${GitHubEnvironment}');
    expect(iam).not.toContain('AdministratorAccess');
    expect(iam).not.toContain('AWS_ACCESS_KEY_ID');

    const budget = readCfn('budget.yaml');
    expect(budget).toContain('AWS::Budgets::Budget');
    expect(budget).toContain('Default: 10');
    expect(budget).toContain('Threshold: 10');
    expect(budget).toContain('Threshold: 50');
    expect(budget).toContain('Threshold: 100');
    expect(budget).toContain('NotificationType: FORECASTED');
  });

  it('verifies every cross-stack Fn::ImportValue matches an Export across modular templates', () => {
    const files = [
      'network.yaml',
      'storage.yaml',
      'messaging.yaml',
      'iam.yaml',
      'database.yaml',
      'application.yaml',
      'monitoring.yaml',
    ];
    const sources = files.map((f) => ({ file: f, content: readCfn(f) }));

    const exports = new Set<string>();
    for (const { content } of sources) {
      for (const m of content.matchAll(/Export:\s*\n\s*Name:\s*!Sub\s+'?([^\s']+)'?/g)) {
        if (m[1]) exports.add(m[1]);
      }
    }

    for (const { content } of sources) {
      for (const m of content.matchAll(/Fn::ImportValue:\s*!Sub\s+'?([^\s']+)'?/g)) {
        expect(exports.has(m[1]!)).toBe(true);
      }
    }
  });

  it('verifies all 11 ordered PowerShell scripts, runtime manifests, and bounded 1 GiB compose limits exist', () => {
    const expectedScripts = [
      '01-check-aws-prerequisites.ps1',
      '02-verify-aws-authentication.ps1',
      '03-check-aws-free-tier-and-cost.ps1',
      '04-setup-github-oidc.ps1',
      '05-validate-cloudformation.ps1',
      '06-create-infrastructure-changeset.ps1',
      '07-deploy-aws-infrastructure.ps1',
      '08-deploy-codepilot-ai.ps1',
      '09-verify-deployment.ps1',
      '10-review-aws-resources-and-cost.ps1',
      '11-cleanup-aws-sandbox.ps1',
    ];
    for (const script of expectedScripts) {
      expect(fs.existsSync(path.join(AWS_DIR, 'scripts', script))).toBe(true);
    }

    const compose = fs.readFileSync(
      path.join(AWS_DIR, 'runtime', 'docker-compose.sandbox.yml'),
      'utf8',
    );
    expect(compose).toContain('mem_limit: 320m');
    expect(compose).toContain('mem_limit: 256m');
    expect(compose).toContain("WORKER_CONCURRENCY: '1'");
    expect(compose).toContain('BACKEND_IMAGE_DIGEST');
    expect(compose).not.toContain('image: mysql:');
  });

  it('verifies all GitHub Actions workflows pin actions to 40-char SHAs, include Trivy scanning, and contain zero static AWS keys', () => {
    const wfDir = path.join(ROOT, '.github', 'workflows');
    for (const file of ['ci.yml', 'release.yml', 'deploy-sandbox.yml']) {
      const content = fs.readFileSync(path.join(wfDir, file), 'utf8');
      expect(content).not.toContain('AWS_SECRET_ACCESS_KEY');
      expect(content).not.toContain('AWS_ACCESS_KEY_ID');
      expect(content).not.toContain('AWS_SESSION_TOKEN');
      if (file === 'ci.yml' || file === 'release.yml') {
        expect(content).toContain('aquasecurity/trivy-action@');
      }
      const usesMatches = [
        ...content.matchAll(/uses:\s+([a-zA-Z0-9_.-]+\/[a-zA-Z0-9_.-]+)@([^\s#]+)/g),
      ];
      expect(usesMatches.length).toBeGreaterThan(0);
      for (const match of usesMatches) {
        expect(match[2]).toMatch(/^[0-9a-f]{40}$/);
      }
    }
  });
});
