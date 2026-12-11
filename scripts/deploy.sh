#!/usr/bin/env bash
# DRAFT ONLY — Homebrain deploy script, run on the home server.
# Idempotent and safe: pulls main (fast-forward only), restarts the
# Docker stack, waits for the health endpoint, prints status.
# It never deletes data, never overwrites .env, and never prunes volumes.
#
# Usage:
#   bash scripts/deploy.sh [checkout-path]
#   HOMEBRAIN_CHECKOUT_PATH=<checkout-path> bash scripts/deploy.sh
#
# Called by .github/workflows/deploy.yml (self-hosted runner path),
# or by hand over SSH when testing.

set -euo pipefail

# Read one KEY from a dotenv file. Does not source the file and does not
# execute values, so command substitutions and other shell syntax stay text.
# Prints the raw value, or nothing and returns 1 when the key is absent or empty.
dotenv_value() {
  local key="$1"
  local file="$2"
  local line name rest value
  [ -f "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in
      ""|\#*) continue ;;
    esac
    # Compose allows an export prefix and whitespace around "=".
    case "$line" in
      export\ *) line="${line#export }" ; line="${line#"${line%%[![:space:]]*}"}" ;;
    esac
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    name="${line%%=*}"
    rest="${line#*=}"
    name="${name%"${name##*[![:space:]]}"}"
    [ "$name" = "$key" ] || continue
    rest="${rest#"${rest%%[![:space:]]*}"}"
    rest="${rest%"${rest##*[![:space:]]}"}"
    if [ "${rest#\"}" != "$rest" ]; then
      value="${rest#\"}"
      value="${value%%\"*}"
    elif [ "${rest#\'}" != "$rest" ]; then
      value="${rest#\'}"
      value="${value%%\'*}"
    else
      value="${rest%%[[:space:]]#*}"
      value="${value%"${value##*[![:space:]]}"}"
    fi
    [ -n "$value" ] || return 1
    printf '%s\n' "$value"
    return 0
  done < "$file"
  return 1
}

# Host port for the dashboard. Prefer the process environment, then the
# checkout .env, then the Compose default. Never prints other .env values.
publish_port() {
  local checkout="$1"
  local port="${HOMEBRAIN_PUBLISH_PORT:-}"
  if [ -z "$port" ]; then
    port="$(dotenv_value HOMEBRAIN_PUBLISH_PORT "$checkout/.env" || true)"
  fi
  if [ -z "$port" ]; then
    port=8787
  fi
  case "$port" in
    ''|*[!0-9]*)
      echo "ERROR: HOMEBRAIN_PUBLISH_PORT must be an integer from 1 to 65535." >&2
      exit 1
      ;;
  esac
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    echo "ERROR: HOMEBRAIN_PUBLISH_PORT must be an integer from 1 to 65535." >&2
    exit 1
  fi
  printf '%s\n' "$port"
}

if [ "${1:-}" = "--print-publish-port" ]; then
  checkout="${2:-${HOMEBRAIN_CHECKOUT_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}}"
  publish_port "$checkout"
  exit 0
fi

REPO_DIR="${1:-${HOMEBRAIN_CHECKOUT_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}}"
WAIT_SECONDS="${HOMEBRAIN_HEALTH_WAIT_SECONDS:-120}"

echo "Deploying Homebrain from: $REPO_DIR"
cd "$REPO_DIR"

# --- Sanity checks (fail loudly, change nothing) -------------------
command -v git >/dev/null 2>&1 || { echo "ERROR: git is not installed." >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "ERROR: docker is not installed (is Docker Desktop running?)." >&2; exit 1; }
[ -f docker-compose.yml ] || { echo "ERROR: docker-compose.yml not found in $REPO_DIR." >&2; exit 1; }
[ -f scripts/deploy.sh ] || { echo "ERROR: scripts/deploy.sh not found in $REPO_DIR." >&2; exit 1; }

# Warn (do not fail) if remote access is not locked down yet.
if ! grep -q '^HOMEBRAIN_API_TOKEN=[^[:space:]]' .env 2>/dev/null && ! grep -q '^[[:space:]]*HOMEBRAIN_API_TOKEN:' docker-compose.yml 2>/dev/null; then
  echo "WARNING: HOMEBRAIN_API_TOKEN is not set. Set it before allowing remote access (see DEPLOY.md)."
fi

# --- Pull latest main, fast-forward only ---------------------------
# --ff-only refuses if the checkout has local commits; that is deliberate —
# it stops a deploy rather than silently merging or overwriting work.
echo "Pulling latest main..."
git fetch origin main
git checkout main
git pull --ff-only origin main
echo "Now at: $(git rev-parse --short HEAD) $(git log -1 --format=%s)"

# --- Restart the stack ---------------------------------------------
echo "Starting Docker stack..."
docker compose up -d

# --- Wait for health ------------------------------------------------
# Resolve after the checkout is current, so the host port matches Compose.
if [ -n "${HOMEBRAIN_HEALTH_URL:-}" ]; then
  HEALTH_URL="$HOMEBRAIN_HEALTH_URL"
else
  PUBLISH_PORT="$(publish_port "$REPO_DIR")"
  HEALTH_URL="http://127.0.0.1:${PUBLISH_PORT}/api/v1/health"
fi
echo "Waiting for the health endpoint (up to ${WAIT_SECONDS}s)..."
STARTED_AT=$(date +%s)
until curl --fail --silent "$HEALTH_URL" >/dev/null 2>&1; do
  if [ "$(( $(date +%s) - STARTED_AT ))" -ge "$WAIT_SECONDS" ]; then
    echo "ERROR: Homebrain did not become healthy within ${WAIT_SECONDS}s." >&2
    docker compose ps || true
    docker compose logs --tail=100 homebrain || true
    exit 1
  fi
  sleep 4
done

echo "Homebrain is healthy."
docker compose ps
echo "Deploy complete."
