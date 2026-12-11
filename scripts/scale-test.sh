#!/usr/bin/env bash
# Scaling, rolling update and self-healing demonstration with MEASURED availability.
#
# While the steps run, a background probe requests one endpoint of every service through the
# public entry point in a continuous loop (roughly once per second each) and records each response. The report shows how many
# requests failed in every phase - zero downtime is measured, not assumed.
#
#   scripts/scale-test.sh                          # full demo against the Ingress of the current cluster
#   scripts/scale-test.sh --base-url http://...    # explicit entry point
#   scripts/scale-test.sh --new-tag 1.0.1          # auth image version for the rolling update (default 1.0.1)
#   scripts/scale-test.sh --replicas 4             # target replica count for streaming (default 4)
#   scripts/scale-test.sh --skip-update            # scaling and self-healing only
#   scripts/scale-test.sh --rollback               # also demonstrate "helm rollback" after the update
#   scripts/scale-test.sh --mongo                  # also restart MongoDB and check that data persisted
#
# Before running the update step, publish the new auth image:
#   scripts/build-images.sh --tag 1.0.1 --service auth && scripts/push-ecr.sh --tag 1.0.1 --service auth

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need kubectl curl

BASE_URL="${BASE_URL:-}"
NEW_TAG="1.0.1"
REPLICAS=4
DO_UPDATE=1
DO_ROLLBACK=0
DO_MONGO=0
while [ $# -gt 0 ]; do
  case "$1" in
    --base-url)    BASE_URL="$2"; shift 2 ;;
    --new-tag)     NEW_TAG="$2"; shift 2 ;;
    --replicas)    REPLICAS="$2"; shift 2 ;;
    --skip-update) DO_UPDATE=0; shift ;;
    --rollback)    DO_ROLLBACK=1; shift ;;
    --mongo)       DO_MONGO=1; shift ;;
    *) die "Unknown option: $1" ;;
  esac
done
[ "$DO_UPDATE" -eq 0 ] || need helm

if [ -z "$BASE_URL" ]; then
  host="$(ingress_host)"
  [ -n "$host" ] || die "No --base-url given and the Ingress has no address."
  BASE_URL="http://$host"
fi
BASE_URL="${BASE_URL%/}"

K="kubectl -n $NAMESPACE"
STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT_FILE="${REPORT_FILE:-docs/evidence/text/scale-test-$STAMP.txt}"
mkdir -p "$WORK_DIR" "$(dirname "$REPORT_FILE")"
PROBE_LOG="$WORK_DIR/availability-$STAMP.log"
PHASE_FILE="$WORK_DIR/phase-$STAMP"
: > "$PROBE_LOG"
echo baseline > "$PHASE_FILE"

# service | path | expected status (401 = the service answered and asked for a token)
PROBES=(
  "frontend|/|200"
  "auth|/api/auth/verify|401"
  "streaming|/api/streaming/videos|200"
  "admin|/api/admin/videos|401"
  "chat|/api/chat/history/probe|401"
)

probe_loop() {
  local item name path want code phase
  while [ -f "$PHASE_FILE" ]; do
    phase="$(cat "$PHASE_FILE" 2>/dev/null || echo unknown)"
    for item in "${PROBES[@]}"; do
      IFS='|' read -r name path want <<< "$item"
      code="$(curl -s -o "$NULL_DEVICE" -m 5 -w '%{http_code}' "${BASE_URL}${path}" 2>/dev/null)" || code="000"
      if [ "$code" = "$want" ]; then
        printf '%s %s %s %s ok\n' "$(date +%s)" "$phase" "$name" "$code" >> "$PROBE_LOG"
      else
        printf '%s %s %s %s fail\n' "$(date +%s)" "$phase" "$name" "${code:-000}" >> "$PROBE_LOG"
      fi
    done
    sleep 0.2
  done
}

STEPS=()
STEP_FAILED=0
step() { # name, status, detail
  STEPS+=("$(printf '%-34s | %-4s | %s' "$1" "$2" "$3")")
  if [ "$2" = "PASS" ]; then ok "$1: $3"; else warn "$1: $3"; STEP_FAILED=$((STEP_FAILED + 1)); fi
}
phase() { echo "$1" > "$PHASE_FILE"; log "--- phase: $1 ---"; }
ready_of() { $K get deploy "$1" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true; }
image_of() { $K get deploy "$1" -o jsonpath='{.spec.template.spec.containers[0].image}'; }

finish() { rm -f "$PHASE_FILE"; wait 2>/dev/null || true; }
trap finish EXIT

log "Target: $BASE_URL  (namespace $NAMESPACE)"
for item in "${PROBES[@]}"; do
  IFS='|' read -r name path want <<< "$item"
  code="$(curl -s -o "$NULL_DEVICE" -m 10 -w '%{http_code}' "${BASE_URL}${path}" 2>/dev/null || true)"
  [ "$code" = "$want" ] || die "Pre-check failed: $name answered HTTP ${code:-none} on $path (expected $want). Fix the deployment first."
done

log "Baseline:"
$K get deploy -o wide

probe_loop &
sleep 10

# The numbers are only meaningful if the probe itself works: every baseline request must succeed
baseline_failed="$(awk '$5 != "ok"' "$PROBE_LOG" | wc -l | tr -d ' ')"
baseline_total="$(wc -l < "$PROBE_LOG" | tr -d ' ')"
if [ "$baseline_total" -eq 0 ] || [ "$baseline_failed" -gt 0 ]; then
  die "Baseline is not clean ($baseline_failed of $baseline_total probe requests failed before any change). Nothing was changed. Inspect $PROBE_LOG."
fi
ok "Baseline clean: $baseline_total of $baseline_total probe requests succeeded"

# --- 1. Scale the streaming service ------------------------------------------------------------
phase scale
before="$(ready_of streaming)"
log "kubectl scale deploy/streaming --replicas=$REPLICAS   (currently ${before:-0} ready)"
$K scale deploy/streaming --replicas="$REPLICAS"
if $K rollout status deploy/streaming --timeout=300s; then
  ready="$(ready_of streaming)"
  if [ "$ready" = "$REPLICAS" ]; then
    step "Scale streaming to $REPLICAS replicas" PASS "$ready/$REPLICAS pods Ready (was ${before:-0})"
  else
    step "Scale streaming to $REPLICAS replicas" FAIL "only ${ready:-0}/$REPLICAS pods Ready"
  fi
else
  step "Scale streaming to $REPLICAS replicas" FAIL "rollout status timed out"
fi
$K get pods -l app.kubernetes.io/component=streaming -o wide
sleep 5

# --- 2. Rolling update of the auth service -----------------------------------------------------
if [ "$DO_UPDATE" -eq 1 ]; then
  phase update
  old_image="$(image_of auth)"
  log "helm upgrade $HELM_RELEASE --set services.auth.tag=$NEW_TAG   (current image: $old_image)"
  # streaming.replicas is passed as well so the release values match the manual scaling above
  if helm upgrade "$HELM_RELEASE" "$CHART_DIR" -n "$NAMESPACE" --reuse-values \
       --set "services.auth.tag=$NEW_TAG" --set "services.streaming.replicas=$REPLICAS" >/dev/null \
     && $K rollout status deploy/auth --timeout=300s; then
    new_image="$(image_of auth)"
    case "$new_image" in
      *":$NEW_TAG") step "Rolling update auth -> $NEW_TAG" PASS "image is now $new_image, rollout complete" ;;
      *)            step "Rolling update auth -> $NEW_TAG" FAIL "image is $new_image" ;;
    esac
    helm -n "$NAMESPACE" history "$HELM_RELEASE" --max 5
  else
    warn "Rollout did not complete (is streaming-auth:$NEW_TAG published?). Old pods keep serving; rolling back."
    $K get pods -l app.kubernetes.io/component=auth
    helm rollback "$HELM_RELEASE" -n "$NAMESPACE" >/dev/null 2>&1 || true
    $K rollout status deploy/auth --timeout=180s || true
    step "Rolling update auth -> $NEW_TAG" FAIL "rollout failed; release rolled back to $old_image"
  fi
  sleep 5

  if [ "$DO_ROLLBACK" -eq 1 ]; then
    phase rollback
    log "helm rollback $HELM_RELEASE   (back to the previous revision)"
    if helm rollback "$HELM_RELEASE" -n "$NAMESPACE" >/dev/null && $K rollout status deploy/auth --timeout=300s; then
      step "Helm rollback of the release" PASS "auth image is $(image_of auth)"
    else
      step "Helm rollback of the release" FAIL "rollback did not complete"
    fi
    sleep 5
  fi
fi

# --- 3. Self-healing ---------------------------------------------------------------------------
phase selfheal
desired="$($K get deploy streaming -o jsonpath='{.spec.replicas}')"
victim="$($K get pods -l app.kubernetes.io/component=streaming -o jsonpath='{.items[0].metadata.name}')"
log "kubectl delete pod $victim"
started="$(date +%s)"
$K delete pod "$victim" --wait=false >/dev/null
healed=0
for _ in $(seq 1 90); do
  sleep 2
  running="$($K get pods -l app.kubernetes.io/component=streaming --no-headers 2>/dev/null \
              | grep -v "^$victim " | grep -c ' 1/1 *Running' || true)"
  if [ "$running" -ge "$desired" ]; then healed=1; break; fi
done
elapsed=$(( $(date +%s) - started ))
if [ "$healed" -eq 1 ]; then
  step "Self-healing after pod deletion" PASS "replacement Ready after ${elapsed}s, $running/$desired pods Running"
else
  step "Self-healing after pod deletion" FAIL "only ${running:-0}/$desired pods Running after ${elapsed}s"
fi
$K get pods -l app.kubernetes.io/component=streaming
sleep 10

# --- 4. MongoDB persistence (optional, causes a short planned database outage) -----------------
if [ "$DO_MONGO" -eq 1 ]; then
  phase mongo-restart
  marker="persist-$(date +%s)@example.com"
  curl -s -o "$NULL_DEVICE" -m 15 -X POST "$BASE_URL/api/auth/register" -H 'Content-Type: application/json' -H "Origin: $BASE_URL" \
    -d "{\"name\":\"Persistence Check\",\"email\":\"$marker\",\"password\":\"Persist-12345\"}" || true
  log "kubectl delete pod mongo-0   (the PersistentVolume must survive)"
  $K delete pod mongo-0 >/dev/null
  $K rollout status statefulset/mongo --timeout=300s || true
  code="000"
  for _ in $(seq 1 30); do
    code="$(curl -s -o "$NULL_DEVICE" -m 10 -w '%{http_code}' -X POST "$BASE_URL/api/auth/login" -H 'Content-Type: application/json' \
            -H "Origin: $BASE_URL" -d "{\"email\":\"$marker\",\"password\":\"Persist-12345\"}" 2>/dev/null || true)"
    [ "$code" = "200" ] && break
    sleep 3
  done
  if [ "$code" = "200" ]; then
    step "MongoDB data survives a pod restart" PASS "user created before the restart can log in afterwards"
  else
    step "MongoDB data survives a pod restart" FAIL "login after restart returned HTTP $code"
  fi
  sleep 5
fi

# --- Report ------------------------------------------------------------------------------------
rm -f "$PHASE_FILE"
wait 2>/dev/null || true

availability="$(awk '
  { key = $2 " " $3; total[key]++; if ($5 != "ok") { failed[key]++; codes[key] = codes[key] " " $4 } }
  END {
    printf "%-14s %-10s %8s %8s %13s  %s\n", "PHASE", "SERVICE", "REQUESTS", "FAILED", "AVAILABILITY", "FAILED CODES"
    n = split("baseline scale update rollback selfheal mongo-restart", order, " ")
    m = split("frontend auth streaming admin chat", svc, " ")
    for (i = 1; i <= n; i++) for (j = 1; j <= m; j++) {
      key = order[i] " " svc[j]
      if (total[key] > 0)
        printf "%-14s %-10s %8d %8d %12.2f%%  %s\n", order[i], svc[j], total[key], failed[key] + 0, 100 * (total[key] - failed[key]) / total[key], codes[key]
    }
  }' "$PROBE_LOG")"

# Requests that failed outside the planned MongoDB restart count against zero downtime
unplanned="$(awk '$2 != "mongo-restart" && $5 != "ok"' "$PROBE_LOG" | wc -l | tr -d ' ')"
total_requests="$(awk '$2 != "mongo-restart"' "$PROBE_LOG" | wc -l | tr -d ' ')"
if [ "$total_requests" -gt 0 ] && [ "$unplanned" -eq 0 ]; then
  step "Availability during scale/update/heal" PASS "0 of $total_requests requests failed"
else
  step "Availability during scale/update/heal" FAIL "$unplanned of $total_requests requests failed"
fi

report="$(
  printf 'Scaling and rolling update report\nTarget : %s\nDate   : %s\nCluster: %s\n\n' \
    "$BASE_URL" "$(date -u +'%Y-%m-%d %H:%M:%S UTC')" "$(kubectl config current-context)"
  printf '%-34s | %-4s | %s\n' "STEP" "RES" "DETAIL"
  printf '%s\n' "-----------------------------------+------+------------------------------------------"
  printf '%s\n' "${STEPS[@]}"
  printf '\nMeasured availability (the probe requests every service in a loop, roughly once per second each):\n%s\n' "$availability"
  if [ "$DO_MONGO" -eq 1 ]; then
    printf '\nNote: the mongo-restart phase restarts the single MongoDB instance on purpose, so API\nerrors in that phase are expected and are not counted against zero downtime.\n'
  fi
  printf '\nFinal state:\n'
  $K get deploy
)"
printf '\n%s\n' "$report"
printf '%s\n' "$report" > "$REPORT_FILE"
log "Report written to $REPORT_FILE (raw probe log: $PROBE_LOG)"

[ "$STEP_FAILED" -eq 0 ] || exit 1