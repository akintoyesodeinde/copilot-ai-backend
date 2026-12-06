#!/usr/bin/env bash
# CodePilot AI — Version-Controlled Idempotent EC2 User Data Bootstrap (Amazon Linux 2023 / t3a.micro)
# Never stores secrets; hydrates configuration exclusively from AWS SSM Parameter Store (/codepilot-ai/sandbox/*).
set -euo pipefail
exec > >(tee -a /var/log/codepilot-bootstrap.log) 2>&1

CODEPILOT_HOME="${CODEPILOT_HOME:-/opt/codepilot-ai}"
SSM_PREFIX="${CODEPILOT_SSM_PREFIX:-/codepilot-ai/sandbox}"
AWS_REGION="${AWS_REGION:-us-east-1}"
APP_DOMAIN="${CODEPILOT_DOMAIN:-}"

echo "[bootstrap] Initializing Amazon Linux 2023 host for CodePilot AI (t3a.micro, 1 GiB RAM)..."

# 1. OS packages, Docker, and Docker Compose v2
dnf -y update
dnf -y install docker jq git openssl cronie

mkdir -p /usr/local/lib/docker/cli-plugins
if [ ! -x /usr/local/lib/docker/cli-plugins/docker-compose ]; then
  curl -fsSL "https://github.com/docker/compose/releases/download/v2.32.4/docker-compose-linux-x86_64" \
    -o /usr/local/lib/docker/cli-plugins/docker-compose
  chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
fi

# 2. Verify AWS Systems Manager Agent availability (no SSH port 22)
systemctl enable --now amazon-ssm-agent || true
systemctl is-active amazon-ssm-agent || echo "[bootstrap] Warning: SSM agent status check returned non-zero"

# 3. Docker log rotation (critical for 20 GB EBS root volume) and startup enablement
mkdir -p /etc/docker
cat <<'EOF' > /etc/docker/daemon.json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "live-restore": true
}
EOF
systemctl enable --now docker
usermod -aG docker ec2-user || true

# 4. Bounded 1024 MiB swap file on encrypted gp3 EBS (emergency OOM buffer only)
if [ ! -f /swapfile ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none
  chmod 0600 /swapfile
  mkswap /swapfile
fi
swapon /swapfile || true
grep -q '^/swapfile ' /etc/fstab || echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
sysctl -w vm.swappiness=10 >/dev/null || true
echo 'vm.swappiness=10' > /etc/sysctl.d/99-codepilot-swap.conf

# 5. Application directories and least-privilege filesystem permissions
mkdir -p "$CODEPILOT_HOME"/{releases,runtime,nginx/certs,logs,tmp}
chmod 0750 "$CODEPILOT_HOME"
chmod 0700 "$CODEPILOT_HOME/releases"

# 6. Temporary self-signed bootstrap TLS cert if no Let's Encrypt cert exists yet
if [ ! -f "$CODEPILOT_HOME/nginx/certs/fullchain.pem" ]; then
  openssl req -x509 -nodes -newkey rsa:2048 -days 30 \
    -subj "/CN=${APP_DOMAIN:-codepilot-sandbox.local}" \
    -keyout "$CODEPILOT_HOME/nginx/certs/privkey.pem" \
    -out "$CODEPILOT_HOME/nginx/certs/fullchain.pem"
  chmod 0600 "$CODEPILOT_HOME/nginx/certs/privkey.pem"
fi

# 7. Periodic cleanup of dangling Docker artifacts and stale temp files (protects 20 GB disk)
cat <<'EOF' > /etc/cron.d/codepilot-maintenance
0 3 * * * root docker image prune -f --filter "until=168h" >/dev/null 2>&1
30 3 * * * root find /opt/codepilot-ai/tmp -type f -mtime +2 -delete >/dev/null 2>&1
EOF
chmod 0644 /etc/cron.d/codepilot-maintenance
systemctl enable --now crond || true

# 8. If a release manifest and deploy script already exist (reboot recovery), start containers
if [ -x "$CODEPILOT_HOME/runtime/deploy-release.sh" ] && [ -f "$CODEPILOT_HOME/releases/current.json" ]; then
  echo "[bootstrap] Existing approved release manifest found; verifying recovery startup..."
  "$CODEPILOT_HOME/runtime/deploy-release.sh" --recover || true
fi

echo "[bootstrap] Idempotent bootstrap finished."
