#!/usr/bin/env bash
# Allow the Jenkins EC2 role to deploy to the application namespace only (EKS access entry with
# the AmazonEKSEditPolicy scoped to one namespace - no cluster-admin rights).
#
#   infrastructure/eks/grant-jenkins-access.sh                       # role created by launch-ec2.sh
#   infrastructure/eks/grant-jenkins-access.sh arn:aws:iam::...:role/other-role

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
require_aws

ROLE_ARN="${1:-arn:aws:iam::${AWS_ACCOUNT_ID}:role/${PROJECT_NAME}-jenkins-role}"

if aws eks describe-access-entry --cluster-name "$CLUSTER_NAME" --principal-arn "$ROLE_ARN" >/dev/null 2>&1; then
  log "Access entry for $ROLE_ARN already exists"
else
  aws eks create-access-entry --cluster-name "$CLUSTER_NAME" --principal-arn "$ROLE_ARN" --type STANDARD >/dev/null
fi

aws eks associate-access-policy --cluster-name "$CLUSTER_NAME" --principal-arn "$ROLE_ARN" \
  --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy \
  --access-scope "type=namespace,namespaces=$NAMESPACE" >/dev/null

ok "$ROLE_ARN can now deploy to namespace '$NAMESPACE' of cluster '$CLUSTER_NAME'."