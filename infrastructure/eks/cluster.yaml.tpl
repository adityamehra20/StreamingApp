# eksctl cluster definition. Rendered by infrastructure/eks/create-cluster.sh from config/project.env
# into infrastructure/eks/rendered/cluster.yaml (git-ignored because it contains the account setup).
#
# Cost-conscious choices for an academic project:
#   - no NAT gateway: worker nodes run in public subnets with public IPs (security groups still
#     block inbound traffic; only the ALB is reachable from the internet)
#   - three small burstable nodes instead of two large ones (enough pod slots for the scaling demo)
#   - no control-plane logging to CloudWatch

apiVersion: eksctl.io/v1alpha5
kind: ClusterConfig

metadata:
  name: ${CLUSTER_NAME}
  region: ${AWS_REGION}
  version: "${K8S_VERSION}"
  tags:
    Project: ${PROJECT_NAME}
    Environment: academic
    ManagedBy: eksctl

vpc:
  nat:
    gateway: Disable

# Add-ons that need AWS permissions receive them through EKS Pod Identity (no OIDC provider needed)
addonsConfig:
  autoApplyPodIdentityAssociations: true

addons:
  - name: vpc-cni
  - name: kube-proxy
  - name: coredns
  - name: eks-pod-identity-agent
  # Provisions the EBS volume behind the MongoDB PersistentVolumeClaim
  - name: aws-ebs-csi-driver
  # Resource metrics for "kubectl top" and the optional Horizontal Pod Autoscalers
  - name: metrics-server

managedNodeGroups:
  - name: app-nodes
    instanceType: ${NODE_INSTANCE_TYPE}
    desiredCapacity: ${NODE_COUNT}
    minSize: ${NODE_MIN}
    maxSize: ${NODE_MAX}
    amiFamily: AmazonLinux2023
    volumeSize: 20
    volumeType: gp3
    privateNetworking: false
    labels:
      workload: streamingapp
    tags:
      Project: ${PROJECT_NAME}
      Environment: academic