#!/usr/bin/env bash
# End-to-end smoke test through the single public entry point (Ingress / ALB / local gateway).
#
#   scripts/smoke-test.sh                          # uses the Ingress address of the current cluster
#   scripts/smoke-test.sh http://localhost:8080    # local gateway stack
#
# Optional environment variables:
#   ADMIN_EMAIL / ADMIN_PASSWORD   an account promoted with scripts/make-admin.sh (enables admin checks)
#   SAMPLE_VIDEO / SAMPLE_THUMB    small .mp4 and image (relative or C:/ style path) to test upload + playback
#   KEEP_UPLOAD=1                  keep the uploaded sample video instead of deleting it
#   CHAT_ROUNDS=8                  number of two-client chat rounds
#   REPORT_FILE=path               also write the result table to this file
#
# Exit code is 0 only when no check failed. Checks that cannot run are reported as SKIP, never as PASS.

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need curl

BASE_URL="${1:-${BASE_URL:-}}"
if [ -z "$BASE_URL" ]; then
  need kubectl
  host="$(ingress_host)"
  [ -n "$host" ] || die "No BASE_URL given and the Ingress in namespace '$NAMESPACE' has no address yet."
  BASE_URL="http://$host"
fi
BASE_URL="${BASE_URL%/}"

RESULTS=()
FAILED=0
record() { # id, description, status, detail
  RESULTS+=("$(printf '%-7s | %-52s | %-4s | %s' "$1" "$2" "$3" "$4")")
  case "$3" in
    PASS) printf '\033[1;32m%-4s\033[0m %-7s %s\n' "$3" "$1" "$2" ;;
    SKIP) printf '\033[1;33m%-4s\033[0m %-7s %s (%s)\n' "$3" "$1" "$2" "$4" ;;
    *)    printf '\033[1;31m%-4s\033[0m %-7s %s (%s)\n' "$3" "$1" "$2" "$4"; FAILED=$((FAILED + 1)) ;;
  esac
}

# http METHOD PATH [curl args...]  -> HTTP_CODE, HTTP_BODY
http() {
  local method="$1" path="$2" out
  shift 2
  out="$(curl -sS -m "${HTTP_TIMEOUT:-30}" -X "$method" -w '\n%{http_code}' "$@" "${BASE_URL}${path}" 2>/dev/null)" || out=$'\n000'
  HTTP_CODE="${out##*$'\n'}"
  HTTP_BODY="${out%$'\n'*}"
}

expect_code() { # id, description, expected code
  if [ "$HTTP_CODE" = "$3" ]; then record "$1" "$2" PASS "HTTP $HTTP_CODE"; else record "$1" "$2" FAIL "expected HTTP $3, got $HTTP_CODE"; fi
}

json_field() { printf '%s' "$HTTP_BODY" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p" | head -n 1; }

# Browsers send the page origin on POST requests; the backends only accept origins listed in CLIENT_URLS
ORIGIN=(-H "Origin: $BASE_URL")
JSON=(-H "Content-Type: application/json")

log "Smoke test against $BASE_URL"

# --- Frontend and Ingress routing -------------------------------------------------------------
http GET /
if [ "$HTTP_CODE" = "200" ] && printf '%s' "$HTTP_BODY" | grep -q 'id="root"'; then
  record TC-09a "Frontend loads at /" PASS "HTTP 200, React root element present"
else
  record TC-09a "Frontend loads at /" FAIL "HTTP $HTTP_CODE"
fi
INDEX_HTML="$HTTP_BODY"

http GET /browse
if [ "$HTTP_CODE" = "200" ] && printf '%s' "$HTTP_BODY" | grep -q 'id="root"'; then
  record TC-09b "SPA route /browse survives a page refresh" PASS "HTTP 200 (index.html fallback)"
else
  record TC-09b "SPA route /browse survives a page refresh" FAIL "HTTP $HTTP_CODE"
fi

asset="$(printf '%s' "$INDEX_HTML" | grep -o '/static/js/main\.[^"]*\.js' | head -n 1 || true)"
if [ -n "$asset" ]; then
  http GET "$asset"
  expect_code TC-09c "Frontend JavaScript bundle is served" 200
else
  record TC-09c "Frontend JavaScript bundle is served" FAIL "no bundle reference in index.html"
fi

http GET /api/auth/verify
if [ "$HTTP_CODE" = "401" ] && printf '%s' "$HTTP_BODY" | grep -q '"success":false'; then
  record TC-08a "Route /api/auth reaches authService" PASS "HTTP 401 JSON without token"
else
  record TC-08a "Route /api/auth reaches authService" FAIL "HTTP $HTTP_CODE"
fi

http GET /api/streaming/videos
if [ "$HTTP_CODE" = "200" ] && printf '%s' "$HTTP_BODY" | grep -q '"success":true'; then
  record TC-08b "Route /api/streaming reaches streamingService" PASS "HTTP 200, catalogue JSON"
else
  record TC-08b "Route /api/streaming reaches streamingService" FAIL "HTTP $HTTP_CODE"
fi

http GET /api/admin/videos
if [ "$HTTP_CODE" = "401" ] && printf '%s' "$HTTP_BODY" | grep -q 'Authorization token missing'; then
  record TC-08c "Route /api/admin reaches adminService" PASS "HTTP 401 without token"
else
  record TC-08c "Route /api/admin reaches adminService" FAIL "HTTP $HTTP_CODE"
fi

http GET /api/chat/history/smoke
if [ "$HTTP_CODE" = "401" ] && printf '%s' "$HTTP_BODY" | grep -q 'Authentication required'; then
  record TC-08d "Route /api/chat reaches chatService" PASS "HTTP 401 without token"
else
  record TC-08d "Route /api/chat reaches chatService" FAIL "HTTP $HTTP_CODE"
fi

ws_code="$(curl -s -o "$NULL_DEVICE" -m 10 -w '%{http_code}' \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
  -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
  "${BASE_URL}/socket.io/?EIO=4&transport=websocket" 2>/dev/null || true)"
if [ "$ws_code" = "101" ]; then
  record TC-08e "Route /socket.io upgrades to WebSocket" PASS "HTTP 101 Switching Protocols"
else
  record TC-08e "Route /socket.io upgrades to WebSocket" FAIL "expected HTTP 101, got ${ws_code:-none}"
fi

# --- Registration, login, JWT -----------------------------------------------------------------
TEST_EMAIL="smoke-$(date +%s)-$RANDOM@example.com"
TEST_PASSWORD="Sm0ke-$RANDOM-$RANDOM"

http POST /api/auth/register "${JSON[@]}" "${ORIGIN[@]}" \
  -d "{\"name\":\"Smoke Test\",\"email\":\"$TEST_EMAIL\",\"password\":\"$TEST_PASSWORD\"}"
expect_code TC-10 "New user can register" 201

http POST /api/auth/login "${JSON[@]}" "${ORIGIN[@]}" \
  -d "{\"email\":\"$TEST_EMAIL\",\"password\":\"$TEST_PASSWORD\"}"
TOKEN="$(json_field token)"
if [ "$HTTP_CODE" = "200" ] && [[ "$TOKEN" =~ ^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$ ]]; then
  record TC-11a "User can log in and receives a JWT" PASS "HTTP 200, three-part token"
else
  record TC-11a "User can log in and receives a JWT" FAIL "HTTP $HTTP_CODE"
  TOKEN=""
fi

if [ -n "$TOKEN" ]; then
  AUTH=(-H "Authorization: Bearer $TOKEN")

  http GET /api/auth/verify "${AUTH[@]}"
  expect_code TC-11b "JWT is accepted by authService (/verify)" 200

  http GET /api/admin/videos "${AUTH[@]}"
  if [ "$HTTP_CODE" = "403" ]; then
    record TC-11c "JWT is verified by adminService (role check)" PASS "HTTP 403 for a non-admin user"
  else
    record TC-11c "JWT is verified by adminService (role check)" FAIL "expected HTTP 403, got $HTTP_CODE"
  fi

  http GET "/api/chat/history/smoke?limit=1" "${AUTH[@]}"
  expect_code TC-11d "JWT is accepted by chatService (/history)" 200
else
  record TC-11b "JWT is accepted by authService (/verify)" SKIP "no token"
  record TC-11c "JWT is verified by adminService (role check)" SKIP "no token"
  record TC-11d "JWT is accepted by chatService (/history)" SKIP "no token"
fi

http POST /api/auth/login "${JSON[@]}" -H "Origin: http://not-allowed.invalid" \
  -d "{\"email\":\"$TEST_EMAIL\",\"password\":\"$TEST_PASSWORD\"}"
if [ "$HTTP_CODE" != "200" ]; then
  record TC-08f "CORS rejects an origin that is not allowed" PASS "HTTP $HTTP_CODE"
else
  record TC-08f "CORS rejects an origin that is not allowed" FAIL "foreign origin was accepted"
fi

# --- Live chat between two clients ------------------------------------------------------------
if [ -z "$TOKEN" ]; then
  record TC-15 "Chat message reaches a second client" SKIP "no token"
elif ! command -v node >/dev/null 2>&1; then
  record TC-15 "Chat message reaches a second client" SKIP "Node.js not installed on this machine"
else
  if [ ! -d scripts/chat-test/node_modules ]; then
    (cd scripts/chat-test && npm ci --silent --no-audit --no-fund >/dev/null 2>&1) || true
  fi
  if [ -d scripts/chat-test/node_modules ]; then
    if chat_out="$(node scripts/chat-test/chat-test.js "$BASE_URL" "$TOKEN" "${CHAT_ROUNDS:-8}" 2>&1)"; then
      record TC-15 "Chat message reaches a second client" PASS "$(printf '%s' "$chat_out" | tail -n 1)"
    else
      record TC-15 "Chat message reaches a second client" FAIL "$(printf '%s' "$chat_out" | tail -n 1)"
    fi
  else
    record TC-15 "Chat message reaches a second client" SKIP "npm ci failed in scripts/chat-test"
  fi
fi

# --- Admin: upload, catalogue, playback (needs an admin account and S3) -----------------------
if [ -z "${ADMIN_EMAIL:-}" ] || [ -z "${ADMIN_PASSWORD:-}" ]; then
  record TC-12 "Admin uploads a video and thumbnail" SKIP "set ADMIN_EMAIL and ADMIN_PASSWORD"
  record TC-13 "Uploaded video appears in the catalogue" SKIP "depends on TC-12"
  record TC-14 "Uploaded video plays (HTTP range request)" SKIP "depends on TC-12"
else
  http POST /api/auth/login "${JSON[@]}" "${ORIGIN[@]}" \
    -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\"}"
  ADMIN_TOKEN="$(json_field token)"
  ADMIN_AUTH=(-H "Authorization: Bearer $ADMIN_TOKEN")
  http GET /api/admin/videos "${ADMIN_AUTH[@]}"
  if [ -z "$ADMIN_TOKEN" ] || [ "$HTTP_CODE" != "200" ]; then
    record TC-12 "Admin uploads a video and thumbnail" FAIL "admin login or listing failed (HTTP $HTTP_CODE) - run scripts/make-admin.sh"
    record TC-13 "Uploaded video appears in the catalogue" SKIP "depends on TC-12"
    record TC-14 "Uploaded video plays (HTTP range request)" SKIP "depends on TC-12"
  elif [ -z "${SAMPLE_VIDEO:-}" ] || [ -z "${SAMPLE_THUMB:-}" ] || [ ! -f "$SAMPLE_VIDEO" ] || [ ! -f "$SAMPLE_THUMB" ]; then
    record TC-12 "Admin uploads a video and thumbnail" SKIP "admin API reachable; set SAMPLE_VIDEO and SAMPLE_THUMB to test the upload"
    record TC-13 "Uploaded video appears in the catalogue" SKIP "depends on TC-12"
    record TC-14 "Uploaded video plays (HTTP range request)" SKIP "depends on TC-12"
  else
    HTTP_TIMEOUT=300
    http POST /api/admin/videos/upload/thumbnail "${ADMIN_AUTH[@]}" "${ORIGIN[@]}" -F "file=@${SAMPLE_THUMB}"
    THUMB_KEY="$(json_field thumbnailKey)"
    http POST /api/admin/videos/upload/video "${ADMIN_AUTH[@]}" "${ORIGIN[@]}" -F "file=@${SAMPLE_VIDEO};type=video/mp4"
    VIDEO_KEY="$(json_field videoKey)"
    HTTP_TIMEOUT=30
    VIDEO_ID=""
    if [ -n "$THUMB_KEY" ] && [ -n "$VIDEO_KEY" ]; then
      http POST /api/admin/videos "${ADMIN_AUTH[@]}" "${JSON[@]}" "${ORIGIN[@]}" \
        -d "{\"title\":\"Smoke test $(date +%H%M%S)\",\"description\":\"Uploaded by scripts/smoke-test.sh\",\"genre\":\"Documentary\",\"releaseYear\":$(date +%Y),\"duration\":${SAMPLE_DURATION:-10},\"s3Key\":\"$VIDEO_KEY\",\"thumbnailKey\":\"$THUMB_KEY\",\"status\":\"ready\"}"
      VIDEO_ID="$(json_field _id)"
    fi
    if [ -n "$VIDEO_ID" ]; then
      record TC-12 "Admin uploads a video and thumbnail" PASS "stored in S3, video id $VIDEO_ID"

      http GET /api/streaming/videos
      if printf '%s' "$HTTP_BODY" | grep -q "$VIDEO_ID"; then
        record TC-13 "Uploaded video appears in the catalogue" PASS "id found in /api/streaming/videos"
      else
        record TC-13 "Uploaded video appears in the catalogue" FAIL "id not in catalogue (HTTP $HTTP_CODE)"
      fi

      range_code="$(curl -s -o "$NULL_DEVICE" -m 60 -w '%{http_code}' -H 'Range: bytes=0-1023' "${BASE_URL}/api/streaming/stream/${VIDEO_ID}" 2>/dev/null || true)"
      thumb_code="$(curl -s -o "$NULL_DEVICE" -m 60 -w '%{http_code}' "${BASE_URL}/api/streaming/thumbnails/${THUMB_KEY}" 2>/dev/null || true)"
      if [ "$range_code" = "206" ] && [ "$thumb_code" = "200" ]; then
        record TC-14 "Uploaded video plays (HTTP range request)" PASS "stream HTTP 206, thumbnail HTTP 200"
      else
        record TC-14 "Uploaded video plays (HTTP range request)" FAIL "stream HTTP ${range_code:-none}, thumbnail HTTP ${thumb_code:-none}"
      fi

      if [ "${KEEP_UPLOAD:-0}" != "1" ]; then
        http DELETE "/api/admin/videos/$VIDEO_ID" "${ADMIN_AUTH[@]}" "${ORIGIN[@]}"
        [ "$HTTP_CODE" = "200" ] || warn "Could not delete the sample video $VIDEO_ID (HTTP $HTTP_CODE)."
      fi
    else
      record TC-12 "Admin uploads a video and thumbnail" FAIL "upload or record creation failed (HTTP $HTTP_CODE) - check S3 bucket and pod identity"
      record TC-13 "Uploaded video appears in the catalogue" SKIP "depends on TC-12"
      record TC-14 "Uploaded video plays (HTTP range request)" SKIP "depends on TC-12"
    fi
  fi
fi

# --- Summary ----------------------------------------------------------------------------------
summary="$(
  printf 'Smoke test report\nTarget : %s\nDate   : %s\n\n' "$BASE_URL" "$(date -u +'%Y-%m-%d %H:%M:%S UTC')"
  printf '%-7s | %-52s | %-4s | %s\n' "ID" "Check" "Res" "Detail"
  printf '%s\n' "--------+------------------------------------------------------+------+---------------------------"
  printf '%s\n' "${RESULTS[@]}"
  printf '\nFailed checks: %s\n' "$FAILED"
)"
printf '\n%s\n' "$summary"
if [ -n "${REPORT_FILE:-}" ]; then
  mkdir -p "$(dirname "$REPORT_FILE")"
  printf '%s\n' "$summary" > "$REPORT_FILE"
  log "Report written to $REPORT_FILE"
fi

[ "$FAILED" -eq 0 ] || exit 1