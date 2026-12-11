#!/usr/bin/env bash
# Publish the five images to Docker Hub as <user>/streaming-<service>:<tag> (assignment guide, Task 1).
#
# Log in once with `docker login` (use an access token as the password), or let the script log in
# by exporting DOCKERHUB_TOKEN (this is what the Jenkins pipeline does).
#
#   scripts/push-dockerhub.sh                 # tag from config/project.env
#   scripts/push-dockerhub.sh --tag 1.0.1 [--service auth]

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need docker

TAG="$IMAGE_TAG"
ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)     TAG="$2"; shift 2 ;;
    --service) ONLY="$2"; shift 2 ;;
    *) die "Unknown option: $1" ;;
  esac
done

[ -n "$DOCKERHUB_USER" ] || die "DOCKERHUB_USER is empty. Set it in config/project.env."

if [ -n "${DOCKERHUB_TOKEN:-}" ]; then
  printf '%s' "$DOCKERHUB_TOKEN" | docker login --username "$DOCKERHUB_USER" --password-stdin >/dev/null
fi

for entry in "${SERVICES[@]}"; do
  IFS='|' read -r name repo _ _ <<< "$entry"
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  docker image inspect "$repo:$TAG" >/dev/null 2>&1 || die "$repo:$TAG is not built. Run scripts/build-images.sh --tag $TAG first."
  log "Pushing $DOCKERHUB_USER/$repo:$TAG"
  docker tag "$repo:$TAG" "$DOCKERHUB_USER/$repo:$TAG"
  docker push "$DOCKERHUB_USER/$repo:$TAG" >/dev/null \
    || die "Push failed. Run 'docker login' first and make sure the repository is yours."
done

ok "Published to Docker Hub. Image links for the README:"
for entry in "${SERVICES[@]}"; do
  IFS='|' read -r name repo _ _ <<< "$entry"
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  printf '  https://hub.docker.com/r/%s/%s/tags\n' "$DOCKERHUB_USER" "$repo"
done