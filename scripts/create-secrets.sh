#!/usr/bin/env bash
# Create the Kubernetes Secret used by the application, with randomly generated values.
# Nothing is written to disk permanently, printed, or passed through Helm.
#
#   scripts/create-secrets.sh
#
# Keys: JWT_SECRET, MONGO_ROOT_USERNAME, MONGO_ROOT_PASSWORD
# The Secret is never overwritten: the MongoDB password is baked into the database on first
# start, so replacing it later would lock the application out of its own data.

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need kubectl

SECRET_NAME="${SECRET_NAME:-streamingapp-secrets}"

random_hex() { # number of bytes
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$1"
  else
    head -c "$1" /dev/urandom | od -An -tx1 | tr -d ' \n'
  fi
}

kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE"

if kubectl -n "$NAMESPACE" get secret "$SECRET_NAME" >/dev/null 2>&1; then
  ok "Secret $SECRET_NAME already exists in namespace $NAMESPACE - left unchanged."
  exit 0
fi

mkdir -p "$WORK_DIR"
env_file="$WORK_DIR/secret.env"
trap 'rm -f "$env_file"' EXIT
( umask 077
  {
    printf 'JWT_SECRET=%s\n' "$(random_hex 32)"
    printf 'MONGO_ROOT_USERNAME=%s\n' "streamingapp"
    printf 'MONGO_ROOT_PASSWORD=%s\n' "$(random_hex 16)"
  } > "$env_file" )

kubectl -n "$NAMESPACE" create secret generic "$SECRET_NAME" --from-env-file="$env_file"
kubectl -n "$NAMESPACE" label secret "$SECRET_NAME" "app.kubernetes.io/part-of=streamingapp" >/dev/null

ok "Secret $SECRET_NAME created. Keys (values are not shown):"
kubectl -n "$NAMESPACE" describe secret "$SECRET_NAME" | sed -n '/^Data/,$p' | sed 's/^/  /'