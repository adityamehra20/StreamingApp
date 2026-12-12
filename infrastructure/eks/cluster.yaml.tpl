# eksctl cluster config, rendered by create-cluster.sh into rendered/cluster.yaml (git-ignored).
# Low cost: no NAT gateway (public subnets, ALB is the only public entry), small nodes, no CloudWatch logs.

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

# Add-ons get AWS permissions via Pod Identity (no OIDC)
addonsConfig:
  autoApplyPodIdentityAssociations: true

addons:
  - name: vpc-cni
  - name: kube-proxy
  - name: coredns
  - name: eks-pod-identity-agent
  # EBS volumes for MongoDB
  - name: aws-ebs-csi-driver
  # Metrics for kubectl top and HPA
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