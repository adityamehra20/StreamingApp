#!/usr/bin/env bash
# Make a registered user an admin in MongoDB (log in again afterwards to get a new JWT).
# Usage: scripts/make-admin.sh user@example.com [--compose]

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config

EMAIL="${1:-}"
MODE="${2:-}"
[[ "$EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || die "Usage: scripts/make-admin.sh <email> [--compose]"

DB_NAME="${MONGO_DB:-streamingapp}"
QUERY="const r = db.users.updateOne({email: '$EMAIL'}, {\\\$set: {role: 'admin'}}); print('matched=' + r.matchedCount + ' modified=' + r.modifiedCount);"
SHELL_CMD="mongosh --quiet -u \"\$MONGO_INITDB_ROOT_USERNAME\" -p \"\$MONGO_INITDB_ROOT_PASSWORD\" --authenticationDatabase admin $DB_NAME --eval \"$QUERY\""

if [ "$MODE" = "--compose" ]; then
  need docker
  result="$(docker compose -f docker-compose.gateway.yml exec -T mongo sh -c "$SHELL_CMD")"
else
  need kubectl
  result="$(kubectl -n "$NAMESPACE" exec mongo-0 -c mongo -- sh -c "$SHELL_CMD")"
fi

case "$result" in
  *matched=1*) ok "$EMAIL is now an admin ($result). Log out and log in again to get a token with the admin role." ;;
  *)           die "No user with e-mail $EMAIL was found ($result). Register the account in the app first." ;;
esac