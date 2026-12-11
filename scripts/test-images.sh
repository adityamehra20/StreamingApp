#!/usr/bin/env bash
# Validate the built images before they are published (Jenkins stage "Image validation").
#   1. per image: starts as a non-root user (backends), contains no .env / video files, Nginx config valid
#   2. whole stack: runs the images behind the local gateway (docker-compose.gateway.yml) and
#      executes scripts/smoke-test.sh against it
#
#   scripts/test-images.sh [--tag 1.0.1] [--no-stack]

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need docker curl

TAG="$IMAGE_TAG"
RUN_STACK=1
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)      TAG="$2"; shift 2 ;;
    --no-stack) RUN_STACK=0; shift ;;
    *) die "Unknown option: $1" ;;
  esac
done

failures=0
for entry in "${SERVICES[@]}"; do
  IFS='|' read -r name repo _ _ <<< "$entry"
  image="$repo:$TAG"
  docker image inspect "$image" >/dev/null 2>&1 || die "$image is not built."

  leaked="$(docker run --rm --entrypoint sh "$image" -c \
    'find /app /usr/share/nginx/html -xdev \( -name ".env" -o -name "*.mp4" -o -name "*.pem" \) -not -path "*/node_modules/*" 2>/dev/null' || true)"
  if [ -n "$leaked" ]; then warn "$image contains files that must not ship: $leaked"; failures=$((failures + 1)); fi

  if [ "$name" = "frontend" ]; then
    docker run --rm "$image" nginx -t >/dev/null 2>&1 || { warn "$image: nginx configuration test failed"; failures=$((failures + 1)); }
    docker run --rm --entrypoint sh "$image" -c 'test -s /usr/share/nginx/html/index.html' \
      || { warn "$image: index.html is missing"; failures=$((failures + 1)); }
    ok "$image: nginx config valid, static build present, no secrets"
  else
    uid="$(docker run --rm --entrypoint id "$image" -u)"
    if [ "$uid" = "0" ]; then warn "$image runs as root"; failures=$((failures + 1)); fi
    docker run --rm --entrypoint node "$image" --check index.js || { warn "$image: index.js does not parse"; failures=$((failures + 1)); }
    ok "$image: runs as uid $uid, entry file parses, no secrets"
  fi
done
[ "$failures" -eq 0 ] || die "$failures image check(s) failed."

[ "$RUN_STACK" -eq 1 ] || { ok "Image checks passed (stack test skipped)."; exit 0; }

export IMAGE_TAG="$TAG"
export GATEWAY_PORT="${GATEWAY_PORT:-8080}"
COMPOSE=(docker compose -f docker-compose.gateway.yml)
BASE="http://localhost:$GATEWAY_PORT"

cleanup() { "${COMPOSE[@]}" down -v --remove-orphans >/dev/null 2>&1 || true; }
trap cleanup EXIT

log "Starting the stack behind the local gateway on $BASE"
CLIENT_URLS="$BASE" "${COMPOSE[@]}" up -d --no-build

log "Waiting for the services"
ready=0
for _ in $(seq 1 60); do
  a="$(curl -s -o "$NULL_DEVICE" -m 3 -w '%{http_code}' "$BASE/api/auth/verify" 2>/dev/null || true)"
  s="$(curl -s -o "$NULL_DEVICE" -m 3 -w '%{http_code}' "$BASE/api/streaming/videos" 2>/dev/null || true)"
  c="$(curl -s -o "$NULL_DEVICE" -m 3 -w '%{http_code}' "$BASE/api/chat/history/x" 2>/dev/null || true)"
  if [ "$a" = "401" ] && [ "$s" = "200" ] && [ "$c" = "401" ]; then ready=1; break; fi
  sleep 3
done
if [ "$ready" -ne 1 ]; then
  "${COMPOSE[@]}" ps
  "${COMPOSE[@]}" logs --tail 30
  die "The stack did not become ready."
fi

bash scripts/smoke-test.sh "$BASE"
ok "Images validated: per-image checks and the full-stack smoke test passed."