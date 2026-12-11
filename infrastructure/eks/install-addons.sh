#!/usr/bin/env bash
# Cluster add-ons that the application needs (idempotent, run after create-cluster.sh):
#   1. AWS Load Balancer Controller - turns the Ingress into an Application Load Balancer
#   2. IAM role for the application pods (S3 bucket access) through EKS Pod Identity
#   3. gp3 StorageClass and the application namespace
#
# ingress-nginx is not used: the project was retired in March 2026 and no longer receives fixes.
# Cost: the controller itself is free; the ALB it creates when the app is deployed is billed hourly.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
need eksctl kubectl helm curl
require_aws

kubectl cluster-info >/dev/null 2>&1 || aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null
mkdir -p "$WORK_DIR"

ensure_policy() { # policy name, policy document file -> prints the ARN
  local name="$1" file="$2" arn="arn:aws:iam::${AWS_ACCOUNT_ID}:policy/$1"
  if aws iam get-policy --policy-arn "$arn" >/dev/null 2>&1; then
    # Keep the policy current: add a new default version and drop the oldest non-default one
    local old
    old="$(aws iam list-policy-versions --policy-arn "$arn" --query 'Versions[?IsDefaultVersion==`false`]|[-1].VersionId' --output text)"
    if [ "$(aws iam list-policy-versions --policy-arn "$arn" --query 'length(Versions)' --output text)" -ge 5 ] && [ "$old" != "None" ]; then
      aws iam delete-policy-version --policy-arn "$arn" --version-id "$old"
    fi
    aws iam create-policy-version --policy-arn "$arn" --policy-document "file://$file" --set-as-default >/dev/null
  else
    aws iam create-policy --policy-name "$name" --policy-document "file://$file" \
      --tags "Key=Project,Value=$PROJECT_NAME" >/dev/null
  fi
  printf '%s' "$arn"
}

ensure_association() { # namespace, service account, policy arn, role name, extra eksctl args...
  local ns="$1" sa="$2" policy="$3" role="$4"
  shift 4
  if aws eks list-pod-identity-associations --cluster-name "$CLUSTER_NAME" --namespace "$ns" --service-account "$sa" \
       --query 'associations[0].associationId' --output text 2>/dev/null | grep -q '^a-'; then
    log "Pod Identity association for $ns/$sa already exists"
  else
    eksctl create podidentityassociation --cluster "$CLUSTER_NAME" --region "$AWS_REGION" \
      --namespace "$ns" --service-account-name "$sa" \
      --permission-policy-arns "$policy" --role-name "$role" "$@"
  fi
}

# --- 1. AWS Load Balancer Controller ----------------------------------------------------------
log "AWS Load Balancer Controller v$LBC_VERSION"
curl -fsSL -o "$WORK_DIR/lbc-iam-policy.json" \
  "https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v${LBC_VERSION}/docs/install/iam_policy.json"
LBC_POLICY_ARN="$(ensure_policy "${CLUSTER_NAME}-lbc-policy" "$WORK_DIR/lbc-iam-policy.json")"
ensure_association kube-system aws-load-balancer-controller "$LBC_POLICY_ARN" "${CLUSTER_NAME}-lbc-role" --create-service-account

VPC_ID="$(aws eks describe-cluster --name "$CLUSTER_NAME" --query 'cluster.resourcesVpcConfig.vpcId' --output text)"
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks >/dev/null
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --version "$LBC_VERSION" \
  --set "clusterName=$CLUSTER_NAME" \
  --set "region=$AWS_REGION" \
  --set "vpcId=$VPC_ID" \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --wait --timeout 5m
kubectl -n kube-system get deployment aws-load-balancer-controller

# --- 2. S3 access for the application pods ----------------------------------------------------
log "IAM role for the application service account (bucket: $S3_BUCKET)"
render_template infrastructure/iam/app-s3-policy.json.tpl "$WORK_DIR/app-s3-policy.json"
APP_POLICY_ARN="$(ensure_policy "${CLUSTER_NAME}-app-s3-policy" "$WORK_DIR/app-s3-policy.json")"
ensure_association "$NAMESPACE" streamingapp "$APP_POLICY_ARN" "${CLUSTER_NAME}-app-role"

# --- 3. Storage class and namespace -----------------------------------------------------------
kubectl apply -f infrastructure/eks/storageclass-gp3.yaml
kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE"
kubectl label namespace "$NAMESPACE" elbv2.k8s.aws/pod-readiness-gate-inject=enabled --overwrite >/dev/null

rm -f "$WORK_DIR/lbc-iam-policy.json" "$WORK_DIR/app-s3-policy.json"
ok "Add-ons installed. Next: scripts/create-secrets.sh, then scripts/deploy.sh"