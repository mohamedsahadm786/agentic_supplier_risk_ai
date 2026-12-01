#!/usr/bin/env bash
# =====================================================================
# SERVER DEPLOY — run on the EC2 instance created by deploy/aws_setup.sh
#
#   sudo bash /opt/agentic_supplier_risk_ai/deploy/server_deploy.sh
#
# What it does (safe to re-run; finished steps are skipped or refreshed):
#   1. Writes .env (asks for your API keys; generates DB/Redis/JWT secrets)
#   2. Builds the API image and starts Postgres, Redis, Qdrant, API
#   3. Loads the RAG knowledge base into Qdrant (first run only)
#   4. Creates your super_admin login (first run only)
#   5. Builds the React frontend and uploads it to the S3 website bucket
#
# Options:
#   --frontend-only   only step 5 (rebuild + upload the website)
#   --reingest        force step 3 to rebuild the RAG index
# =====================================================================
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$APP_DIR"

FRONTEND_ONLY=false
REINGEST=false
for arg in "$@"; do
  case "$arg" in
    --frontend-only) FRONTEND_ONLY=true ;;
    --reingest) REINGEST=true ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '    \033[33m!\033[0m %s\n' "$*"; }
die()  { printf '\n\033[31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Please run with sudo:  sudo bash $0"

if [ ! -f /var/log/supplier-risk-bootstrap.done ]; then
  die "First-boot setup hasn't finished yet. Wait a minute and try again.
   Progress:  sudo tail -f /var/log/supplier-risk-bootstrap.log"
fi
[ -f deploy/aws.env ] || die "deploy/aws.env is missing (it is written by the instance's first-boot setup)."
# shellcheck source=/dev/null
source deploy/aws.env
docker compose version >/dev/null 2>&1 || die "Docker Compose is not installed. See /var/log/supplier-risk-bootstrap.log"

# Read a secret without echoing it. Usage: ask_secret VAR "Prompt" [required]
ask_secret() {
  local __var="$1" __prompt="$2" __required="${3:-}" __val=""
  while true; do
    read -r -s -p "    $__prompt: " __val; echo
    if [ -n "$__val" ] || [ -z "$__required" ]; then break; fi
    echo "    (required)"
  done
  printf -v "$__var" '%s' "$__val"
}

# ---------------------------------------------------------------------
# 1. .env
# ---------------------------------------------------------------------
write_env() {
  say "1/5  Backend settings (.env)"
  echo "    Paste your keys below. Nothing is shown while you type/paste — that's expected."
  echo

  local OPENAI_API_KEY RESEND_API_KEY NEWSAPI_KEY FROM_EMAIL code LLM_BASE_URL="" LLM_MODEL=""
  ask_secret OPENAI_API_KEY "AI key — OpenAI (sk-...) or OpenRouter (sk-or-...) (required)" required
  if [[ "$OPENAI_API_KEY" == sk-or-* ]]; then
    LLM_BASE_URL="https://openrouter.ai/api/v1"
    LLM_MODEL="openai/gpt-4o-mini"
    code="$(curl -s -o /dev/null -w '%{http_code}' https://openrouter.ai/api/v1/key \
              -H "Authorization: Bearer ${OPENAI_API_KEY}" || echo 000)"
    if [ "$code" = "200" ]; then ok "OpenRouter key works (model: ${LLM_MODEL})"
    else warn "OpenRouter returned HTTP $code for that key — evaluations will fail until it's fixed (re-run after: sudo rm .env)"; fi
  else
    code="$(curl -s -o /dev/null -w '%{http_code}' https://api.openai.com/v1/models \
              -H "Authorization: Bearer ${OPENAI_API_KEY}" || echo 000)"
    if [ "$code" = "200" ]; then ok "OpenAI key works"
    else warn "OpenAI returned HTTP $code for that key — evaluations will fail until it's fixed (re-run after: sudo rm .env)"; fi
  fi

  ask_secret RESEND_API_KEY "Resend API key (optional, press Enter to skip)"
  FROM_EMAIL="onboarding@resend.dev"
  if [ -n "$RESEND_API_KEY" ]; then
    read -r -p "    Sender email [onboarding@resend.dev]: " input_from || true
    FROM_EMAIL="${input_from:-onboarding@resend.dev}"
  fi
  ask_secret NEWSAPI_KEY "NewsAPI key (optional, press Enter to use sample news)"

  umask 077
  cat > .env <<EOF
# Written by deploy/server_deploy.sh on $(date -u +%Y-%m-%dT%H:%MZ)
OPENAI_API_KEY=${OPENAI_API_KEY}
LLM_BASE_URL=${LLM_BASE_URL}
LLM_MODEL=${LLM_MODEL}

POSTGRES_USER=supplier_risk_user
POSTGRES_PASSWORD=$(openssl rand -hex 24)
POSTGRES_DB=supplier_risk_db

REDIS_PASSWORD=$(openssl rand -hex 24)

JWT_SECRET_KEY=$(openssl rand -hex 32)

S3_BUCKET_NAME=${DOCS_BUCKET}
AWS_REGION=${REGION}

CORS_ORIGINS=${FRONTEND_URL}

RESEND_API_KEY=${RESEND_API_KEY}
FROM_EMAIL=${FROM_EMAIL}
NEWSAPI_KEY=${NEWSAPI_KEY}
EOF
  umask 022
  ok ".env written (readable by root only)"
}

if ! $FRONTEND_ONLY; then
  if [ -f .env ]; then
    say "1/5  Backend settings (.env)"
    ok "using the existing .env  (to re-enter keys: sudo rm $APP_DIR/.env and re-run)"
  else
    write_env
  fi
fi

set -a
# shellcheck source=/dev/null
[ -f .env ] && source .env
set +a

# ---------------------------------------------------------------------
# 2. Build and start the backend
# ---------------------------------------------------------------------
if ! $FRONTEND_ONLY; then
  say "2/5  Building the API image and starting the stack"
  echo "    First build takes ~5-10 minutes (PyTorch + AI model). Later builds are quick."
  docker build -t supplier-risk-api:latest .
  docker compose up -d
  ok "containers started"

  echo "    waiting for the API to report healthy..."
  healthy=false
  for _ in $(seq 1 60); do
    if curl -fsS http://127.0.0.1:8000/health 2>/dev/null | grep -q '"database":"connected"'; then
      healthy=true; break
    fi
    sleep 5
  done
  if ! $healthy; then
    docker compose ps
    docker compose logs --tail 60 api
    die "The API didn't become healthy. The logs above usually say why."
  fi
  ok "API healthy at http://127.0.0.1:8000"
fi

# ---------------------------------------------------------------------
# 3. RAG knowledge base
# ---------------------------------------------------------------------
if ! $FRONTEND_ONLY; then
  say "3/5  RAG knowledge base (Qdrant)"
  points="$(curl -fsS http://127.0.0.1:6333/collections/compliance_policies 2>/dev/null \
            | grep -o '"points_count":[0-9]*' | cut -d: -f2 || true)"
  points="${points:-0}"
  if [ "$points" -gt 0 ] && ! $REINGEST; then
    ok "already loaded ($points chunks)"
  else
    echo "    indexing the compliance PDFs (a few minutes on CPU)..."
    docker compose exec -T api python rag/ingest_pipeline.py 2>&1 | grep -E "Found|Total chunks|COMPLETED|ERROR|Error" || true
    points="$(curl -fsS http://127.0.0.1:6333/collections/compliance_policies \
              | grep -o '"points_count":[0-9]*' | cut -d: -f2 || echo 0)"
    [ "${points:-0}" -gt 0 ] || die "RAG ingestion failed. Check: sudo docker compose logs api"
    ok "loaded $points chunks"
  fi
fi

# ---------------------------------------------------------------------
# 4. super_admin login
# ---------------------------------------------------------------------
psql_q() {
  docker compose exec -T postgres psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 "$@"
}

if ! $FRONTEND_ONLY; then
  say "4/5  Platform super_admin account"
  admins="$(psql_q -tAc "SELECT count(*) FROM users WHERE role = 'super_admin'" | tr -d '[:space:]')"
  if [ "${admins:-0}" -gt 0 ]; then
    ok "a super_admin already exists — skipping"
  else
    echo "    This is the login for the /platform-admin page. Use a real-looking email (e.g. you@gmail.com)."
    while true; do
      read -r -p "    Admin email: " ADMIN_EMAIL
      [[ "$ADMIN_EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] && break
      echo "    That doesn't look like an email address, try again."
    done
    read -r -p "    Admin full name [Platform Administrator]: " ADMIN_NAME
    ADMIN_NAME="${ADMIN_NAME:-Platform Administrator}"
    while true; do
      ask_secret ADMIN_PASSWORD "Admin password (min 8 characters)" required
      ask_secret ADMIN_PASSWORD2 "Repeat password" required
      if [ "$ADMIN_PASSWORD" != "$ADMIN_PASSWORD2" ]; then echo "    Passwords don't match, try again."
      elif [ "${#ADMIN_PASSWORD}" -lt 8 ]; then echo "    Too short, try again."
      else break; fi
    done

    HASH="$(printf '%s' "$ADMIN_PASSWORD" | docker compose exec -T api python -c \
      "import sys; from api.auth import hash_password; print(hash_password(sys.stdin.read()))" 2>/dev/null | tail -n1)"
    [[ "$HASH" == \$2* ]] || die "Could not hash the password (got: ${HASH:0:20}...)"

    psql_q -q -v email="$ADMIN_EMAIL" -v pw_hash="$HASH" -v full_name="$ADMIN_NAME" <<'SQL'
INSERT INTO companies (company_name, subscription_tier, max_users, max_evaluations_per_month)
VALUES ('Platform Admin', 'premium', 5, 1000)
ON CONFLICT (company_name) DO NOTHING;

INSERT INTO users (company_id, full_name, email, password_hash, role, is_active)
SELECT company_id, :'full_name', :'email', :'pw_hash', 'super_admin', TRUE
FROM companies WHERE company_name = 'Platform Admin'
ON CONFLICT (email) DO UPDATE
   SET password_hash = EXCLUDED.password_hash, role = 'super_admin', is_active = TRUE;
SQL
    ok "super_admin $ADMIN_EMAIL created"
  fi
fi

# ---------------------------------------------------------------------
# 5. Frontend -> S3
# ---------------------------------------------------------------------
say "5/5  Building the frontend and uploading it to S3"
echo "    API address baked into the site: $API_URL"
rm -rf frontend/dist
if ! docker run --rm \
      -v "$APP_DIR/frontend:/app" -w /app \
      -e VITE_API_URL="$API_URL" \
      node:22-alpine \
      sh -c "npm ci --no-audit --no-fund --loglevel=error && npm run build" > /tmp/frontend-build.log 2>&1; then
  tail -n 30 /tmp/frontend-build.log
  die "Frontend build failed (full log: /tmp/frontend-build.log)."
fi
[ -f frontend/dist/index.html ] || die "Frontend build produced no index.html (log: /tmp/frontend-build.log)."
ok "frontend built"
aws s3 sync frontend/dist "s3://${FRONTEND_BUCKET}" --delete --region "$REGION" --only-show-errors
aws s3 cp frontend/dist/index.html "s3://${FRONTEND_BUCKET}/index.html" \
  --cache-control "no-cache" --content-type "text/html" --region "$REGION" --only-show-errors
ok "uploaded to s3://${FRONTEND_BUCKET}"

code="$(curl -s -o /dev/null -w '%{http_code}' "$FRONTEND_URL" || echo 000)"
[ "$code" = "200" ] && ok "website responds (HTTP 200)" || warn "website returned HTTP $code (S3 can take a minute)"

cat <<EOF

=====================================================================
 Deployed.
=====================================================================
 Website      : $FRONTEND_URL
 Admin page   : $FRONTEND_URL/platform-admin
 API          : $API_URL
 API docs     : $API_URL/docs

 Handy commands (run from $APP_DIR):
   sudo docker compose ps                 # what's running
   sudo docker compose logs -f api        # live API logs (watch an evaluation)
   sudo bash deploy/server_deploy.sh --frontend-only   # re-upload the website
   sudo git pull && sudo bash deploy/server_deploy.sh  # deploy new code
=====================================================================
EOF
