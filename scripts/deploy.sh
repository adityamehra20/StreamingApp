#!/usr/bin/env bash
# Deploy or upgrade the app on EKS using Helm.
# Usage: scripts/deploy.sh [--tag 1.0.7] [--hpa] [--tls] [--dry-run]   (optional env: PUBLIC_URL)

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need helm kubectl

TAG="$IMAGE_TAG"
EXTRA_VALUES=()
DRY_RUN=()
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)     TAG="$2"; shift 2 ;;
    --hpa)     EXTRA_VALUES+=(-f "$CHART_DIR/values-hpa.yaml"); shift ;;
    --tls)     [ -f "$CHART_DIR/values-tls.yaml" ] || die "Create $CHART_DIR/values-tls.yaml from values-tls.example.yaml first."
               EXTRA_VALUES+=(-f "$CHART_DIR/values-tls.yaml"); shift ;;
    --dry-run) DRY_RUN=(--dry-run=server); shift ;;
    *) die "Unknown option: $1" ;;
  esac
done

# Resolve account in the main shell (a value set inside $(...) would be lost)
require_aws
REGISTRY="$(image_registry)"
if [ "$IMAGE_SOURCE" = "ecr" ]; then REGISTRY_VALUES="$CHART_DIR/values-ecr.yaml"; else REGISTRY_VALUES="$CHART_DIR/values-dockerhub.yaml"; fi
[ -n "$S3_BUCKET" ] || die "S3_BUCKET is empty. Set it in config/project.env or create the bucket with infrastructure/s3/create-bucket.sh."

kubectl version >/dev/null 2>&1 || die "kubectl cannot reach a cluster. Run: aws eks update-kubeconfig --name $CLUSTER_NAME --region $AWS_REGION"
log "Cluster: $(kubectl config current-context)"

# Create namespace (install-addons.sh already did this for limited roles like Jenkins)
kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE" \
  || die "Namespace $NAMESPACE does not exist. Run infrastructure/eks/install-addons.sh first."
# Pods are Ready only after the ALB sees them healthy (zero-downtime rollouts)
kubectl label namespace "$NAMESPACE" elbv2.k8s.aws/pod-readiness-gate-inject=enabled --overwrite >/dev/null 2>&1 \
  || log "Namespace label left as is (no permission to change it)"

kubectl -n "$NAMESPACE" get secret streamingapp-secrets >/dev/null 2>&1 \
  || die "Secret streamingapp-secrets is missing. Run scripts/create-secrets.sh first."

PUBLIC_URL="${PUBLIC_URL:-}"
if [ -z "$PUBLIC_URL" ]; then
  host="$(ingress_host)"
  if [ -n "$host" ]; then PUBLIC_URL="http://$host"; fi
fi

# Deploy using Helm
helm_release() { # public url
  local tag_args=() name
  for name in auth streaming admin chat frontend; do tag_args+=(--set "services.$name.tag=$TAG"); done
  helm upgrade --install "$HELM_RELEASE" "$CHART_DIR" \
    --namespace "$NAMESPACE" \
    -f "$CHART_DIR/values-eks.yaml" -f "$REGISTRY_VALUES" "${EXTRA_VALUES[@]}" \
    --set "global.imageRegistry=$REGISTRY" \
    --set "config.awsRegion=$AWS_REGION" \
    --set "config.s3Bucket=$S3_BUCKET" \
    --set "config.publicUrl=$1" \
    "${tag_args[@]}" \
    --wait --timeout 10m "${DRY_RUN[@]}"
}

log "Deploying release '$HELM_RELEASE' to namespace '$NAMESPACE' (images: $REGISTRY, tag: $TAG)"
helm_release "$PUBLIC_URL"
[ ${#DRY_RUN[@]} -eq 0 ] || { ok "Dry run finished - nothing was changed."; exit 0; }

# CORS needs the public URL, which is unknown until the ALB exists:
# wait for the ALB, then upgrade again with config.publicUrl set
if [ -z "$PUBLIC_URL" ]; then
  log "Waiting for the load balancer address (up to 5 minutes)"
  for _ in $(seq 1 60); do
    host="$(ingress_host)"
    [ -n "$host" ] && break
    sleep 5
  done
  [ -n "${host:-}" ] || die "The Ingress has no address. Check: kubectl -n kube-system logs deploy/aws-load-balancer-controller"
  PUBLIC_URL="http://$host"
  log "Setting the public URL to $PUBLIC_URL and rolling the backends once more"
  helm_release "$PUBLIC_URL"
fi

# Wait for the app health check
log "Waiting for $PUBLIC_URL to answer (new load balancers need 2-3 minutes)"
for _ in $(seq 1 60); do
  code="$(curl -s -o "$NULL_DEVICE" -m 5 -w '%{http_code}' "$PUBLIC_URL/healthz" 2>/dev/null || true)"
  [ "$code" = "200" ] && break
  sleep 5
done

kubectl -n "$NAMESPACE" get deploy,statefulset,ingress
if [ "${code:-}" = "200" ]; then
  ok "StreamingApp is reachable at $PUBLIC_URL"
else
  warn "Deployed, but $PUBLIC_URL did not answer yet. Try again in a minute, then see docs/deployment-guide.md."
fi
printf '\nNext: scripts/smoke-test.sh %s\n' "$PUBLIC_URL"