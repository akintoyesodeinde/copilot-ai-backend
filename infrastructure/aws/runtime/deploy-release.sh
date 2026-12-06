#!/usr/bin/env bash
# CodePilot AI — Serialized Atomic Deployment & Automatic Rollback Script (EC2 Host)
# Invoked exclusively via AWS Systems Manager Run Command from GitHub Actions or 08-deploy-codepilot-ai.ps1.
# Never logs decrypted secret values. Never auto-reverses database migrations on rollback.
set -euo pipefail

CODEPILOT_HOME="${CODEPILOT_HOME:-/opt/codepilot-ai}"
SSM_PREFIX="${CODEPILOT_SSM_PREFIX:-/codepilot-ai/sandbox}"
AWS_REGION="${AWS_REGION:-us-east-1}"
COMPOSE_FILE="$CODEPILOT_HOME/runtime/docker-compose.sandbox.yml"
ENV_FILE="$CODEPILOT_HOME/runtime/backend.env"
CURRENT_MANIFEST="$CODEPILOT_HOME/releases/current.json"
PREVIOUS_MANIFEST="$CODEPILOT_HOME/releases/previous.json"
CANDIDATE_MANIFEST="${1:-$CODEPILOT_HOME/releases/candidate.json}"
LOCK_FILE="/var/lock/codepilot-deploy.lock"

exec 200>"$LOCK_FILE"
if ! flock -n 200; then
  echo "[deploy] ERROR: Another deployment holds $LOCK_FILE. Refusing concurrent rollout."
  exit 1
fi

log() {
  echo "[deploy $(date -u +%Y-%m-%dT%H:%M:%SZ)] $*"
}

hydrate_ssm_env() {
  log "Hydrating runtime configuration from SSM Parameter Store ($SSM_PREFIX) without echoing values..."
  umask 077
  local tmp_env="$ENV_FILE.tmp"
  : > "$tmp_env"

  local next_token=""
  while :; do
    local resp
    if [ -z "$next_token" ]; then
      resp=$(aws ssm get-parameters-by-path --region "$AWS_REGION" --path "$SSM_PREFIX" --with-decryption --output json)
    else
      resp=$(aws ssm get-parameters-by-path --region "$AWS_REGION" --path "$SSM_PREFIX" --with-decryption --next-token "$next_token" --output json)
    fi

    echo "$resp" | jq -r '.Parameters[] | "\(.Name | split("/") | last)=\(.Value)"' >> "$tmp_env"
    next_token=$(echo "$resp" | jq -r '.NextToken // empty')
    [ -z "$next_token" ] && break
  done

  mv "$tmp_env" "$ENV_FILE"
  chmod 0600 "$ENV_FILE"

  # Optional Docker Hub pull auth from SSM (only when private images are used)
  local dh_user dh_token
  dh_user=$(aws ssm get-parameter --region "$AWS_REGION" --name "$SSM_PREFIX/DOCKERHUB_USERNAME" --query 'Parameter.Value' --output text 2>/dev/null || true)
  dh_token=$(aws ssm get-parameter --region "$AWS_REGION" --name "$SSM_PREFIX/DOCKERHUB_TOKEN" --with-decryption --query 'Parameter.Value' --output text 2>/dev/null || true)
  if [ -n "$dh_user" ] && [ -n "$dh_token" ]; then
    printf '%s' "$dh_token" | docker login --username "$dh_user" --password-stdin >/dev/null 2>&1
    log "Authenticated to Docker Hub for image pull."
  fi
}

validate_manifest() {
  local manifest="$1"
  [ -f "$manifest" ] || { log "ERROR: Release manifest missing: $manifest"; exit 1; }
  for key in backendImageDigest workerImageDigest frontendImageDigest; do
    local val
    val=$(jq -r ".$key // empty" "$manifest")
    if [[ ! "$val" =~ @sha256:[0-9a-f]{64}$ ]]; then
      log "ERROR: $key must be an immutable @sha256 digest reference (got invalid format)"
      exit 1
    fi
  done
}

verify_stack_health() {
  log "Waiting for backend readiness, frontend availability, and worker heartbeat..."
  for i in $(seq 1 30); do
    local be_ready fe_ok wk_ok
    be_ready=$(docker exec codepilot-backend curl -fsS http://127.0.0.1:4000/api/v1/health/ready 2>/dev/null || true)
    fe_ok=$(docker exec codepilot-frontend curl -fsS -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/ 2>/dev/null || true)
    wk_ok=$(docker exec codepilot-worker node -e "const fs=require('node:fs');const p=process.env.WORKER_HEARTBEAT_FILE||'/tmp/codepilot-worker-heartbeat';if(Date.now()-fs.statSync(p).mtimeMs>90000)process.exit(1);console.log('ok');" 2>/dev/null || true)

    if [[ "$be_ready" == *"\"status\":\"ok\""* || "$be_ready" == *"ready"* ]] && [ "$fe_ok" = "200" ] && [ "$wk_ok" = "ok" ]; then
      log "Verification PASSED on attempt $i (backend ready, frontend HTTP 200, worker heartbeat active)."
      docker stats --no-stream --format "table {{.Name}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.CPUPerc}}"
      return 0
    fi
    sleep 3
  done

  log "ERROR: Health verification failed after 90 seconds."
  docker compose -f "$COMPOSE_FILE" ps || true
  docker logs --tail 40 codepilot-backend || true
  docker logs --tail 40 codepilot-worker || true
  docker logs --tail 40 codepilot-frontend || true
  return 1
}

rollback_to_previous() {
  log "Initiating automatic rollback to previous approved release manifest (database migrations are NOT auto-reversed)..."
  if [ ! -f "$PREVIOUS_MANIFEST" ]; then
    log "WARNING: No previous release manifest found at $PREVIOUS_MANIFEST; manual recovery required."
    return 1
  fi

  export BACKEND_IMAGE_DIGEST=$(jq -r '.backendImageDigest' "$PREVIOUS_MANIFEST")
  export WORKER_IMAGE_DIGEST=$(jq -r '.workerImageDigest' "$PREVIOUS_MANIFEST")
  export FRONTEND_IMAGE_DIGEST=$(jq -r '.frontendImageDigest' "$PREVIOUS_MANIFEST")

  docker compose -f "$COMPOSE_FILE" up -d --remove-orphans
  if verify_stack_health; then
    cp "$PREVIOUS_MANIFEST" "$CURRENT_MANIFEST"
    log "Rollback recovery SUCCEEDED. Previous approved release is healthy."
  else
    log "CRITICAL: Rollback recovery verification failed; inspect logs immediately."
  fi
}

if [ "${1:-}" = "--recover" ]; then
  CANDIDATE_MANIFEST="$CURRENT_MANIFEST"
fi

hydrate_ssm_env
validate_manifest "$CANDIDATE_MANIFEST"

export BACKEND_IMAGE_DIGEST=$(jq -r '.backendImageDigest' "$CANDIDATE_MANIFEST")
export WORKER_IMAGE_DIGEST=$(jq -r '.workerImageDigest' "$CANDIDATE_MANIFEST")
export FRONTEND_IMAGE_DIGEST=$(jq -r '.frontendImageDigest' "$CANDIDATE_MANIFEST")

log "Pulling immutable digest-pinned images..."
docker pull "$BACKEND_IMAGE_DIGEST"
docker pull "$WORKER_IMAGE_DIGEST"
docker pull "$FRONTEND_IMAGE_DIGEST"

if [ -f "$CURRENT_MANIFEST" ] && [ "$CANDIDATE_MANIFEST" != "$CURRENT_MANIFEST" ]; then
  cp "$CURRENT_MANIFEST" "$PREVIOUS_MANIFEST"
fi

log "Executing forward-only Prisma database migrations via controlled one-off container..."
docker compose -f "$COMPOSE_FILE" run --rm --no-deps --workdir /opt/prisma-cli worker \
  ./node_modules/.bin/prisma migrate deploy

log "Updating sandbox application containers (brief single-instance restart expected)..."
docker compose -f "$COMPOSE_FILE" up -d --remove-orphans

if verify_stack_health; then
  if [ "$CANDIDATE_MANIFEST" != "$CURRENT_MANIFEST" ]; then
    cp "$CANDIDATE_MANIFEST" "$CURRENT_MANIFEST"
  fi
  log "Deployment completed and verified cleanly."
  exit 0
else
  rollback_to_previous
  exit 1
fi
