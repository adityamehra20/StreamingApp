#!/usr/bin/env bash
# Save the command-line evidence for the submission as text files under docs/evidence/text/.
# These are real command outputs from your environment; the script never invents content.
# The AWS account ID is replaced by <ACCOUNT_ID> so the files are safe to commit.
#
#   scripts/collect-evidence.sh
#
# Screenshots still have to be taken by hand - see docs/evidence/README.md.

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
require_aws

OUT="docs/evidence/text"
mkdir -p "$OUT"
redact() { sed -e "s/${AWS_ACCOUNT_ID}/<ACCOUNT_ID>/g"; }

capture() { # file, title, command...
  local file="$OUT/$1" title="$2"
  shift 2
  {
    printf '# %s\n# Command : %s\n# Captured: %s\n\n' "$title" "$*" "$(date -u +'%Y-%m-%d %H:%M:%S UTC')"
    "$@" 2>&1 || printf '\n[command exited with an error]\n'
  } | redact > "$file"
  log "saved $file"
}

capture 02-ecr-repositories.txt "Amazon ECR repositories" \
  aws ecr describe-repositories --query 'repositories[?starts_with(repositoryName, `streaming-`)].[repositoryName,repositoryUri]' --output table
for repo in $(image_repos); do
  capture "02-ecr-images-$repo.txt" "Image tags in ECR repository $repo" \
    aws ecr describe-images --repository-name "$repo" --query 'sort_by(imageDetails,&imagePushedAt)[].[join(`,`,imageTags||[`<untagged>`]),imagePushedAt,imageSizeInBytes]' --output table
done
capture 03-s3-bucket.txt "S3 media bucket: public access block" \
  aws s3api get-public-access-block --bucket "$S3_BUCKET" --output table
capture 03-s3-bucket-encryption.txt "S3 media bucket: default encryption" \
  aws s3api get-bucket-encryption --bucket "$S3_BUCKET" --output table

# Everything below needs the EKS cluster; before it exists only the registry and bucket are captured
if ! aws eks describe-cluster --name "$CLUSTER_NAME" >/dev/null 2>&1; then
  warn "EKS cluster $CLUSTER_NAME does not exist yet - cluster evidence skipped. Run this script again after the deployment."
  ok "Evidence saved in $OUT. Review the files before committing them."
  exit 0
fi
need kubectl

capture 05-eks-cluster.txt "EKS cluster" \
  aws eks describe-cluster --name "$CLUSTER_NAME" --query 'cluster.{name:name,status:status,version:version,endpointPublic:resourcesVpcConfig.endpointPublicAccess,created:createdAt}' --output table
capture 05-eks-addons.txt "EKS add-ons" aws eks list-addons --cluster-name "$CLUSTER_NAME" --output table
capture 06-nodes.txt "Kubernetes nodes" kubectl get nodes -o wide
capture 07-pods-svc-ingress-all.txt "kubectl get pods,svc,ingress -A" kubectl get pods,svc,ingress -A
capture 07-app-namespace.txt "Application namespace" kubectl -n "$NAMESPACE" get deploy,statefulset,pods,svc,ingress,pvc,pdb,hpa -o wide
if command -v helm >/dev/null 2>&1; then
  capture 08-helm-release.txt "Helm release" helm list -n "$NAMESPACE"
  capture 08-helm-history.txt "Helm release history" helm history "$HELM_RELEASE" -n "$NAMESPACE"
fi
capture 15-rollout-history-auth.txt "Rollout history of the auth Deployment" kubectl -n "$NAMESPACE" rollout history deploy/auth
capture 17-cloudwatch-log-groups.txt "CloudWatch log groups" \
  aws logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/$CLUSTER_NAME" --query 'logGroups[].[logGroupName,retentionInDays,storedBytes]' --output table
capture 19-cloudwatch-alarms.txt "CloudWatch alarms" \
  aws cloudwatch describe-alarms --alarm-name-prefix "${PROJECT_NAME}-" --query 'MetricAlarms[].[AlarmName,StateValue,MetricName]' --output table

# Smoke test through the public entry point. Set ADMIN_EMAIL/ADMIN_PASSWORD and SAMPLE_VIDEO/SAMPLE_THUMB
# to include the upload and playback checks (KEEP_UPLOAD=1 leaves the sample video in the catalogue).
host="$(ingress_host)"
if [ -n "$host" ]; then
  capture 09-smoke-test-eks.txt "Smoke test against the Ingress (http://$host)" bash scripts/smoke-test.sh "http://$host"
fi

# Reports written by other scripts (for example scale-test.sh) contain image URIs and ARNs
for file in "$OUT"/*.txt; do
  if grep -q "$AWS_ACCOUNT_ID" "$file"; then
    redact < "$file" > "$file.tmp" && mv "$file.tmp" "$file"
    log "masked the account ID in $file"
  fi
done

ok "Evidence saved in $OUT. Review the files before committing them."