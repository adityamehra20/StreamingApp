#!/usr/bin/env bash
# Regenerate the plain Kubernetes manifests in kubernetes/ from the Helm chart, so the two can
# never drift apart. The manifests use Docker Hub images and the local-cluster values.
#
#   scripts/render-manifests.sh
#
# DOCKERHUB_USER from config/project.env is used for the image names; without it the placeholder
# YOUR_DOCKERHUB_USER is written and has to be replaced before "kubectl apply".

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
need helm

USER_NAME="${DOCKERHUB_USER:-YOUR_DOCKERHUB_USER}"
[ -n "$USER_NAME" ] || USER_NAME="YOUR_DOCKERHUB_USER"
STAGE="$WORK_DIR/manifests"
rm -rf "$STAGE"
mkdir -p "$STAGE"

helm template "$HELM_RELEASE" "$CHART_DIR" --namespace "$NAMESPACE" \
  -f "$CHART_DIR/values-local.yaml" -f "$CHART_DIR/values-dockerhub.yaml" \
  --set "global.imageRegistry=docker.io/$USER_NAME" \
  --set secret.jwtSecret=CHANGE_ME_JWT_SECRET \
  --set secret.mongoRootPassword=CHANGEMEMONGOPASSWORD \
  --output-dir "$STAGE" >/dev/null
SRC="$STAGE/streamingapp/templates"

# Strip Helm-only metadata so the files read like hand-written manifests
clean() {
  sed -e '/^# Source: /d' -e '/helm\.sh\/chart:/d' -e '/helm\.sh\/resource-policy:/d' \
      -e '/# Kept on "helm uninstall"/d' \
      -e 's/app.kubernetes.io\/managed-by: Helm/app.kubernetes.io\/managed-by: kubectl/' "$1"
}

rm -rf kubernetes/deployments kubernetes/services kubernetes/config kubernetes/mongo kubernetes/redis kubernetes/ingress kubernetes/policies
mkdir -p kubernetes/deployments kubernetes/services kubernetes/config kubernetes/mongo kubernetes/redis kubernetes/ingress kubernetes/policies

for name in auth streaming admin chat frontend; do
  clean "$SRC/$name-deployment.yaml" > "kubernetes/deployments/$name-deployment.yaml"
  clean "$SRC/$name-service.yaml"    > "kubernetes/services/$name-service.yaml"
done
clean "$SRC/configmap.yaml"         > kubernetes/config/configmap.yaml
clean "$SRC/serviceaccount.yaml"    > kubernetes/config/serviceaccount.yaml
clean "$SRC/secret.yaml" | sed '/^  annotations:$/d' > kubernetes/config/secret.example.yaml
clean "$SRC/mongo-statefulset.yaml" > kubernetes/mongo/mongo-statefulset.yaml
clean "$SRC/mongo-service.yaml"     > kubernetes/mongo/mongo-service.yaml
clean "$SRC/redis.yaml"             > kubernetes/redis/redis.yaml
clean "$SRC/ingress.yaml"           > kubernetes/ingress/ingress.yaml
clean "$SRC/pdb.yaml"               > kubernetes/policies/pod-disruption-budgets.yaml

rm -rf "$STAGE"
ok "kubernetes/ regenerated from $CHART_DIR (images: docker.io/$USER_NAME/streaming-*:1.0.0)"
find kubernetes -name '*.yaml' | sort | sed 's/^/  /'