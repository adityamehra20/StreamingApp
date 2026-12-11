#!/usr/bin/env bash
# Tag the locally built images for Amazon ECR, push them and verify that every tag exists.
# Run infrastructure/ecr/create-repos.sh once before the first push.
#
#   scripts/push-ecr.sh                 # tag from config/project.env
#   scripts/push-ecr.sh --tag 1.0.1 [--service auth]
#   scripts/push-ecr.sh --step login|tag|push|verify   # one step only (used by the Jenkins stages)

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need docker
require_aws

TAG="$IMAGE_TAG"
ONLY=""
STEP="all"
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)     TAG="$2"; shift 2 ;;
    --service) ONLY="$2"; shift 2 ;;
    --step)    STEP="$2"; shift 2 ;;
    *) die "Unknown option: $1" ;;
  esac
done
case "$STEP" in all|login|tag|push|verify) ;; *) die "--step must be one of: login tag push verify" ;; esac
wants() { [ "$STEP" = "all" ] || [ "$STEP" = "$1" ]; }

# Docker Desktop on Windows keeps registry passwords in the Windows Credential Manager, which
# rejects the ECR token because of its length ("The stub received bad data"). In that case the
# ECR session uses a throw-away Docker config inside the scratch directory instead; it is removed
# when the push has been verified.
ECR_DOCKER_CONFIG="$WORK_DIR/docker-ecr-config"
if [ -f "$ECR_DOCKER_CONFIG/config.json" ]; then
  export DOCKER_HOST="${DOCKER_HOST:-$(cat "$ECR_DOCKER_CONFIG/docker-host" 2>/dev/null || true)}"
  export DOCKER_CONFIG="$ECR_DOCKER_CONFIG"
fi

if wants login; then
  log "Logging Docker in to $ECR_REGISTRY"
  mkdir -p "$WORK_DIR"
  token="$(aws ecr get-login-password --region "$AWS_REGION")" || die "Could not get an ECR token. Are the AWS credentials valid?"
  if ! printf '%s' "$token" | docker login --username AWS --password-stdin "$ECR_REGISTRY" >/dev/null 2>"$WORK_DIR/ecr-login.err"; then
    if grep -qiE 'storing credentials|stub received bad data' "$WORK_DIR/ecr-login.err"; then
      warn "The OS credential store cannot hold the ECR token - using a temporary Docker config for this push"
      daemon="$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
      mkdir -p "$ECR_DOCKER_CONFIG"
      # Write the registry auth entry directly. Docker only falls back to the OS credential
      # store when its config file holds no auth entry, so "docker login" cannot be used here.
      ( umask 077
        printf '{"auths":{"%s":{"auth":"%s"}}}\n' "$ECR_REGISTRY" "$(printf 'AWS:%s' "$token" | base64 | tr -d '\r\n')" \
          > "$ECR_DOCKER_CONFIG/config.json" )
      printf '%s' "$daemon" > "$ECR_DOCKER_CONFIG/docker-host"
      [ -z "$daemon" ] || export DOCKER_HOST="${DOCKER_HOST:-$daemon}"
      export DOCKER_CONFIG="$ECR_DOCKER_CONFIG"
    else
      cat "$WORK_DIR/ecr-login.err" >&2
      die "docker login to ECR failed."
    fi
  fi
  rm -f "$WORK_DIR/ecr-login.err"
  unset token
  ok "Docker is authenticated with Amazon ECR"
fi

for entry in "${SERVICES[@]}"; do
  IFS='|' read -r name repo _ _ <<< "$entry"
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  if wants tag; then
    docker image inspect "$repo:$TAG" >/dev/null 2>&1 || die "$repo:$TAG is not built. Run scripts/build-images.sh --tag $TAG first."
    docker tag "$repo:$TAG" "$ECR_REGISTRY/$repo:$TAG"
    log "Tagged $ECR_REGISTRY/$repo:$TAG"
  fi
  if wants push; then
    log "Pushing $ECR_REGISTRY/$repo:$TAG"
    docker push "$ECR_REGISTRY/$repo:$TAG" >/dev/null
  fi
done

wants verify || exit 0
log "Verifying images in ECR"
printf '  %-20s %-10s %-28s %s\n' "REPOSITORY" "TAG" "PUSHED" "SIZE (bytes)"
missing=0
for entry in "${SERVICES[@]}"; do
  IFS='|' read -r name repo _ _ <<< "$entry"
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  if info="$(aws ecr describe-images --repository-name "$repo" --image-ids "imageTag=$TAG" \
        --query 'imageDetails[0].[imagePushedAt,imageSizeInBytes]' --output text 2>/dev/null)"; then
    printf '  %-20s %-10s %-28s %s\n' "$repo" "$TAG" $info
  else
    printf '  %-20s %-10s MISSING\n' "$repo" "$TAG"; missing=$((missing + 1))
  fi
done
# The temporary ECR session (if one was needed) is no longer required
rm -rf "$ECR_DOCKER_CONFIG"
[ "$missing" -eq 0 ] || die "$missing image(s) are missing in ECR."
ok "All images are in Amazon ECR ($ECR_REGISTRY)."