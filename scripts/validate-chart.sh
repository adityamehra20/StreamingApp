#!/usr/bin/env bash
# Static validation of the Helm chart: lint, render every supported values combination and check
# the rendered manifests against the Kubernetes API schemas. Nothing is sent to a cluster.
#
#   scripts/validate-chart.sh

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config

# Fall back to the official Helm container image on build nodes without a Helm binary
if ! command -v helm >/dev/null 2>&1; then
  command -v docker >/dev/null 2>&1 || die "Neither helm nor docker is available."
  log "helm not found - using the alpine/helm container image"
  helm() { docker run --rm -v "$PWD:/work" -w /work "alpine/helm:${HELM_IMAGE_TAG:-3.22.2}" "$@"; }
fi

SCHEMA_VERSION="${K8S_VERSION}.0"
mkdir -p "$WORK_DIR/render"

# name | helm arguments
COMBINATIONS=(
  "defaults|"
  "eks-ecr|-f $CHART_DIR/values-eks.yaml -f $CHART_DIR/values-ecr.yaml --set global.imageRegistry=111122223333.dkr.ecr.ap-south-1.amazonaws.com --set config.s3Bucket=example-bucket --set config.publicUrl=http://example.elb.amazonaws.com"
  "eks-dockerhub|-f $CHART_DIR/values-eks.yaml -f $CHART_DIR/values-dockerhub.yaml --set global.imageRegistry=docker.io/example"
  "eks-hpa-tls|-f $CHART_DIR/values-eks.yaml -f $CHART_DIR/values-ecr.yaml -f $CHART_DIR/values-hpa.yaml -f $CHART_DIR/values-tls.example.yaml --set global.imageRegistry=111122223333.dkr.ecr.ap-south-1.amazonaws.com"
  "local|-f $CHART_DIR/values-local.yaml -f $CHART_DIR/values-dockerhub.yaml --set global.imageRegistry=docker.io/example"
  "external-db|--set mongo.enabled=false --set secret.mongoUri=mongodb://db.example.com/streamingapp --set redis.enabled=false --set services.chat.replicas=1"
)

kubeconform_cmd=""
if command -v kubeconform >/dev/null 2>&1; then
  kubeconform_cmd="kubeconform"
elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  kubeconform_cmd="docker run --rm -i ghcr.io/yannh/kubeconform:latest"
else
  warn "kubeconform (or Docker) not available - schema validation is skipped."
fi

failures=0
for entry in "${COMBINATIONS[@]}"; do
  name="${entry%%|*}"
  args="${entry#*|}"
  out="$WORK_DIR/render/$name.yaml"

  # shellcheck disable=SC2086
  if ! helm lint "$CHART_DIR" $args >/dev/null; then
    warn "helm lint failed for '$name'"; failures=$((failures + 1)); continue
  fi
  # shellcheck disable=SC2086
  if ! helm template "$HELM_RELEASE" "$CHART_DIR" --namespace "$NAMESPACE" $args > "$out"; then
    warn "helm template failed for '$name'"; failures=$((failures + 1)); continue
  fi
  resources="$(grep -c '^kind:' "$out")"

  if [ -n "$kubeconform_cmd" ]; then
    # shellcheck disable=SC2086
    if result="$($kubeconform_cmd -strict -summary -kubernetes-version "$SCHEMA_VERSION" - < "$out" 2>&1)"; then
      ok "$name: lint ok, $resources objects rendered, schema: $(printf '%s' "$result" | tail -n 1)"
    else
      warn "$name: schema validation failed"; printf '%s\n' "$result" >&2; failures=$((failures + 1))
    fi
  else
    ok "$name: lint ok, $resources objects rendered (schema check skipped)"
  fi
done

# The chart must refuse to render while a registry placeholder is still in place
if helm template "$HELM_RELEASE" "$CHART_DIR" -f "$CHART_DIR/values-ecr.yaml" >/dev/null 2>&1; then
  warn "placeholder guard did not trigger"; failures=$((failures + 1))
else
  ok "placeholder guard: rendering is refused until global.imageRegistry is set"
fi

[ "$failures" -eq 0 ] || die "$failures chart validation step(s) failed."
ok "Chart validation passed (Kubernetes $SCHEMA_VERSION schemas)."