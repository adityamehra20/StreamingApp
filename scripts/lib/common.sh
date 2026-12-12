#!/usr/bin/env bash
# Shared helpers used by all scripts (logging, config, AWS checks).
# Usage: source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

# Stop Git Bash rewriting args like /aws/... into Windows paths
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'
export AWS_PAGER=""

# Scratch directory (git-ignored)
WORK_DIR=".tmp"

# Git Bash uses Windows curl, which can't open /dev/null with path
# conversion off (exit 23), so use the NUL device there.
case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*|CYGWIN*) NULL_DEVICE="NUL" ;;
  *)                    NULL_DEVICE="/dev/null" ;;
esac

log()  { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
ok()   { printf '\033[1;32m[ OK ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

need() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || die "'$tool' is not installed or not on PATH. See README.md."
  done
}

# Ask before costly/destructive actions (ASSUME_YES=1 skips)
confirm() {
  local prompt="$1" answer
  if [ "${ASSUME_YES:-0}" = "1" ]; then return 0; fi
  read -r -p "$prompt [type yes to continue] " answer
  [ "$answer" = "yes" ] || die "Cancelled."
}

# Load config/project.env (already-set variables win)
load_config() {
  local file="${PROJECT_ENV_FILE:-config/project.env}" line key value
  if [ -f "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      case "$line" in ''|\#*) continue ;; esac
      key="${line%%=*}"
      value="${line#*=}"
      value="${value%%#*}"
      key="$(printf '%s' "$key" | tr -d '[:space:]')"
      value="$(printf '%s' "$value" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/')"
      [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
      if [ -z "${!key:-}" ]; then export "$key=$value"; fi
    done < "$file"
  else
    warn "$file not found - using built-in defaults. Copy config/project.env.example to config/project.env."
  fi

  : "${AWS_REGION:=ap-south-1}"
  : "${PROJECT_NAME:=streamingapp}"
  : "${CLUSTER_NAME:=${PROJECT_NAME}-eks}"
  : "${NAMESPACE:=streamingapp}"
  : "${HELM_RELEASE:=streamingapp}"
  : "${K8S_VERSION:=1.36}"
  : "${NODE_INSTANCE_TYPE:=t3.medium}"
  : "${NODE_COUNT:=3}"
  : "${NODE_MIN:=2}"
  : "${NODE_MAX:=4}"
  : "${IMAGE_TAG:=1.0.0}"
  : "${IMAGE_SOURCE:=ecr}"
  : "${DOCKERHUB_USER:=}"
  : "${LBC_VERSION:=3.7.1}"
  : "${ALERT_EMAIL:=}"
  : "${AWS_ACCOUNT_ID:=}"
  : "${S3_BUCKET:=}"
  export AWS_REGION AWS_DEFAULT_REGION="$AWS_REGION"
  CHART_DIR="helm/streamingapp"
}

# Check AWS login and set account ID, bucket and ECR registry
require_aws() {
  need aws
  if [ -z "${AWS_ACCOUNT_ID:-}" ]; then
    AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" \
      || die "AWS credentials are missing or expired. Run 'aws login' (or 'aws configure') and try again."
  fi
  [[ "$AWS_ACCOUNT_ID" =~ ^[0-9]{12}$ ]] || die "AWS_ACCOUNT_ID '$AWS_ACCOUNT_ID' is not a 12-digit account ID."
  : "${S3_BUCKET:=${PROJECT_NAME}-media-${AWS_ACCOUNT_ID}-${AWS_REGION}}"
  ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
  export AWS_ACCOUNT_ID S3_BUCKET ECR_REGISTRY
}

# name | image repository | Dockerfile | build context
SERVICES=(
  "auth|streaming-auth|backend/authService/Dockerfile|backend/authService"
  "streaming|streaming-stream|backend/streamingService/Dockerfile|backend"
  "admin|streaming-admin|backend/adminService/Dockerfile|backend"
  "chat|streaming-chat|backend/chatService/Dockerfile|backend"
  "frontend|streaming-frontend|frontend/Dockerfile|frontend"
)

image_repos() {
  local entry
  for entry in "${SERVICES[@]}"; do
    IFS='|' read -r _ repo _ _ <<< "$entry"
    printf '%s\n' "$repo"
  done
}

# Registry to pull images from (ECR or Docker Hub)
image_registry() {
  case "$IMAGE_SOURCE" in
    ecr)       require_aws; printf '%s' "$ECR_REGISTRY" ;;
    dockerhub) [ -n "$DOCKERHUB_USER" ] || die "DOCKERHUB_USER is empty in config/project.env."
               printf 'docker.io/%s' "$DOCKERHUB_USER" ;;
    *)         die "IMAGE_SOURCE must be 'ecr' or 'dockerhub' (got '$IMAGE_SOURCE')." ;;
  esac
}

# Replace ${VAR} placeholders in a template (no envsubst needed)
render_template() {
  local src="$1" dst="$2" content name
  content="$(cat "$src")"
  for name in AWS_ACCOUNT_ID AWS_REGION PROJECT_NAME CLUSTER_NAME NAMESPACE K8S_VERSION \
              NODE_INSTANCE_TYPE NODE_COUNT NODE_MIN NODE_MAX S3_BUCKET ECR_REGISTRY; do
    content="${content//\$\{$name\}/${!name:-}}"
  done
  mkdir -p "$(dirname "$dst")"
  printf '%s\n' "$content" > "$dst"
}

# Ingress hostname (empty until the ALB exists)
ingress_host() {
  kubectl -n "$NAMESPACE" get ingress "${INGRESS_NAME:-streamingapp}" \
    -o jsonpath='{.status.loadBalancer.ingress[0].hostname}{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true
}