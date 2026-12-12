#!/usr/bin/env bash
# Save ECR, S3, EKS and CloudWatch status to docs/evidence/text.
# Usage: scripts/collect-evidence.sh

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
require_aws

OUT=docs/evidence/text
mkdir -p "$OUT"

# Hide the AWS account ID in saved files
mask() { sed "s/${AWS_ACCOUNT_ID}/<ACCOUNT_ID>/g"; }

# Run a command and save its output (failures are noted, not fatal)
save() {
  local f="$OUT/$1" title="$2"
  shift 2
  {
    echo "# $title"
    echo "# Command : $*"
    echo "# Captured: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo
    "$@" 2>&1 || printf '\n[heads up: this command failed, see the output above]\n'
  } | mask > "$f"
  log "wrote $f"
}

save 02-ecr-repositories.txt "Amazon ECR repositories" \
  aws ecr describe-repositories --output table \
  --query 'repositories[?starts_with(repositoryName, `streaming-`)].[repositoryName,repositoryUri]'

for repo in $(image_repos); do
  save "02-ecr-images-$repo.txt" "Image tags in ECR repository $repo" \
    aws ecr describe-images --repository-name "$repo" --output table \
    --query 'sort_by(imageDetails,&imagePushedAt)[].[join(`,`,imageTags||[`<untagged>`]),imagePushedAt,imageSizeInBytes]'
done

save 03-s3-bucket.txt "S3 media bucket: public access block" \
  aws s3api get-public-access-block --bucket "$S3_BUCKET" --output table
save 03-s3-bucket-encryption.txt "S3 media bucket: default encryption" \
  aws s3api get-bucket-encryption --bucket "$S3_BUCKET" --output table

# Stop here if the cluster doesn't exist
if ! aws eks describe-cluster --name "$CLUSTER_NAME" >/dev/null 2>&1; then
  warn "Couldn't find the $CLUSTER_NAME cluster, so I'm skipping the EKS bits. Run this again once it's deployed."
  ok "All done (partial run). You'll find the files in $OUT"
  exit 0
fi

need kubectl

save 05-eks-cluster.txt "EKS cluster" \
  aws eks describe-cluster --name "$CLUSTER_NAME" --output table \
  --query 'cluster.{name:name,status:status,version:version,endpointPublic:resourcesVpcConfig.endpointPublicAccess,created:createdAt}'
save 05-eks-addons.txt "EKS add-ons" aws eks list-addons --cluster-name "$CLUSTER_NAME" --output table
save 06-nodes.txt "Kubernetes nodes" kubectl get nodes -o wide
save 07-pods-svc-ingress-all.txt "kubectl get pods,svc,ingress -A" kubectl get pods,svc,ingress -A
save 07-app-namespace.txt "Application namespace" \
  kubectl -n "$NAMESPACE" get deploy,statefulset,pods,svc,ingress,pvc,pdb,hpa -o wide

if command -v helm >/dev/null; then
  save 08-helm-release.txt "Helm release" helm list -n "$NAMESPACE"
  save 08-helm-history.txt "Helm release history" helm history "$HELM_RELEASE" -n "$NAMESPACE"
fi

save 15-rollout-history-auth.txt "Rollout history of the auth Deployment" \
  kubectl -n "$NAMESPACE" rollout history deploy/auth
save 17-cloudwatch-log-groups.txt "CloudWatch log groups" \
  aws logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/$CLUSTER_NAME" --output table \
  --query 'logGroups[].[logGroupName,retentionInDays,storedBytes]'
save 19-cloudwatch-alarms.txt "CloudWatch alarms" \
  aws cloudwatch describe-alarms --alarm-name-prefix "${PROJECT_NAME}-" --output table \
  --query 'MetricAlarms[].[AlarmName,StateValue,MetricName]'

# Smoke test via Ingress (uploads need ADMIN_EMAIL/ADMIN_PASSWORD, SAMPLE_VIDEO/SAMPLE_THUMB)
host=$(ingress_host)
if [ -n "$host" ]; then
  save 09-smoke-test-eks.txt "Smoke test against the Ingress (http://$host)" \
    bash scripts/smoke-test.sh "http://$host"
fi

# Mask the account ID in all evidence files (other scripts write here too)
for f in "$OUT"/*.txt; do
  if grep -q "$AWS_ACCOUNT_ID" "$f"; then
    mask < "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    log "hid the account ID in $f"
  fi
done

ok "All done! You'll find the files in $OUT"