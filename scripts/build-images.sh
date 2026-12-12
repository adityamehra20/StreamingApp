#!/usr/bin/env bash
# Build the five app Docker images locally (streaming-auth:<tag>, ...).
# Usage: scripts/build-images.sh [--tag 1.0.1] [--service auth] [--no-cache]

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need docker

TAG="$IMAGE_TAG"
ONLY=""
EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)      TAG="$2"; shift 2 ;;
    --service)  ONLY="$2"; shift 2 ;;
    --no-cache) EXTRA+=(--no-cache); shift ;;
    *) die "Unknown option: $1" ;;
  esac
done

docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop (or the docker service) first."

# EKS nodes are x86_64, so build amd64 even on an ARM laptop
EXTRA+=(--platform "${BUILD_PLATFORM:-linux/amd64}")
# Skip provenance attestation so ECR shows a plain single image
if docker buildx version >/dev/null 2>&1; then EXTRA+=(--provenance=false); fi

REVISION="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
built=0
for entry in "${SERVICES[@]}"; do
  IFS='|' read -r name repo dockerfile context <<< "$entry"
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  log "Building $repo:$TAG  (context: $context)"
  docker build "${EXTRA[@]}" \
    --label "org.opencontainers.image.revision=$REVISION" \
    --label "org.opencontainers.image.version=$TAG" \
    -t "$repo:$TAG" -f "$dockerfile" "$context"
  built=$((built + 1))
done
[ "$built" -gt 0 ] || die "No service matched '--service $ONLY'. Use one of: auth streaming admin chat frontend."

ok "Built $built image(s) with tag $TAG:"
docker images --format '  {{.Repository}}:{{.Tag}}  {{.Size}}' | grep -E "streaming-(auth|stream|admin|chat|frontend):${TAG}\b" || true