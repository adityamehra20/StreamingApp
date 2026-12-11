#!/usr/bin/env bash
# Fast static checks that need no cloud access (Jenkins stage "Code checks").
#   1. shell syntax of every script
#   2. JavaScript syntax of the four backend services
#   3. Docker Compose files are valid
#   4. no AWS access keys or private keys in tracked files

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
failures=0

log "Shell syntax"
for file in scripts/*.sh scripts/lib/*.sh infrastructure/*/*.sh; do
  bash -n "$file" || { warn "syntax error in $file"; failures=$((failures + 1)); }
done

log "JavaScript syntax (backend services and test client)"
JS_CHECK='status=0; for f in $(find backend scripts/chat-test -name "*.js" -not -path "*/node_modules/*"); do node --check "$f" || status=1; done; exit $status'
if command -v node >/dev/null 2>&1; then
  sh -c "$JS_CHECK" || failures=$((failures + 1))
elif command -v docker >/dev/null 2>&1; then
  docker run --rm -v "$PWD:/src:ro" -w /src node:24-alpine sh -c "$JS_CHECK" || failures=$((failures + 1))
else
  warn "Neither Node.js nor Docker is available - JavaScript check skipped"
fi

log "Docker Compose files"
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  for file in docker-compose.yml docker-compose.gateway.yml; do
    docker compose -f "$file" config -q || { warn "$file is invalid"; failures=$((failures + 1)); }
  done
else
  warn "docker compose is not available - compose validation skipped"
fi

log "Secret scan of tracked files"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if git grep -nIE '(AKIA|ASIA)[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|xox[baprs]-[0-9A-Za-z-]{10,}|hooks\.slack\.com/services/T[0-9A-Z]+/' -- . ':!scripts/ci-checks.sh' >/dev/null 2>&1; then
    warn "Possible credential found in tracked files:"
    git grep -nIE '(AKIA|ASIA)[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|xox[baprs]-[0-9A-Za-z-]{10,}|hooks\.slack\.com/services/T[0-9A-Z]+/' -- . ':!scripts/ci-checks.sh' | cut -c1-120 >&2 || true
    failures=$((failures + 1))
  fi
  if git ls-files | grep -E '(^|/)\.env$|\.pem$|(^|/)config/project\.env$|kubeconfig' >/dev/null; then
    warn "A secret-bearing file is tracked by git:"; git ls-files | grep -E '(^|/)\.env$|\.pem$|(^|/)config/project\.env$|kubeconfig' >&2
    failures=$((failures + 1))
  fi
fi

[ "$failures" -eq 0 ] || die "$failures check(s) failed."
ok "All code checks passed."