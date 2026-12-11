#!/usr/bin/env bash
# Build the five application images with local names (streaming-auth:<tag>, ...).
# Build contexts are the ones from the assignment guide: authService and frontend build from
# their own folder, the other three use backend/ as context.
#
#   scripts/build-images.sh                    # all five, tag from config/project.env (IMAGE_TAG)
#   scripts/build-images.sh --tag 1.0.1        # another version
#   scripts/build-images.sh --tag 1.0.1 --service auth
#   scripts/build-images.sh --no-cache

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

# EKS worker nodes are x86_64; build for that platform even on an ARM laptop
EXTRA+=(--platform "${BUILD_PLATFORM:-linux/amd64}")
# Plain single-manifest images are easier to read in ECR / Docker Hub than index + attestation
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