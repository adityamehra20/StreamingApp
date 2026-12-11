#!/usr/bin/env bash
# Create the Amazon EKS cluster with eksctl (takes 15-20 minutes).
#
#   infrastructure/eks/create-cluster.sh --plan     # render the config and show what would be created
#   infrastructure/eks/create-cluster.sh            # create the cluster (asks for confirmation)
#
# THIS CREATES BILLABLE RESOURCES. See docs/cost-estimate.md and run scripts/cleanup.sh afterwards.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
need eksctl kubectl
require_aws

RENDERED="infrastructure/eks/rendered/cluster.yaml"
render_template infrastructure/eks/cluster.yaml.tpl "$RENDERED"
log "Rendered cluster definition: $RENDERED"

cat <<EOF

  Cluster        : $CLUSTER_NAME  (Kubernetes $K8S_VERSION, region $AWS_REGION, account $AWS_ACCOUNT_ID)
  Worker nodes   : $NODE_COUNT x $NODE_INSTANCE_TYPE (managed node group, min $NODE_MIN / max $NODE_MAX)
  Networking     : new VPC, public subnets, no NAT gateway
  Add-ons        : vpc-cni, kube-proxy, coredns, eks-pod-identity-agent, aws-ebs-csi-driver, metrics-server

  Billable while the cluster exists (see docs/cost-estimate.md for figures):
    - EKS control plane (hourly, not covered by the free tier)
    - $NODE_COUNT EC2 instances + their EBS volumes + one public IPv4 address each
  Charges continue while the application is idle. Remove everything with scripts/cleanup.sh.

EOF

if [ "${1:-}" = "--plan" ]; then
  ok "Plan only - nothing was created."
  exit 0
fi

if eksctl get cluster --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null 2>&1; then
  log "Cluster $CLUSTER_NAME already exists - skipping creation"
else
  confirm "Create the EKS cluster '$CLUSTER_NAME' in account $AWS_ACCOUNT_ID now?"
  eksctl create cluster -f "$RENDERED"
fi

log "Updating kubeconfig"
aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null
kubectl apply -f infrastructure/eks/storageclass-gp3.yaml
kubectl get nodes -o wide
ok "Cluster is ready. Next: infrastructure/eks/install-addons.sh"