#!/usr/bin/env bash
# Installs Jenkins LTS and the pipeline tooling on Ubuntu 24.04 (used as EC2 user data by
# launch-ec2.sh; can also be run by hand with sudo on an existing instance).
#
# Installs: Java 21, Jenkins LTS, Docker Engine + Buildx + Compose, Git, AWS CLI v2, kubectl,
#           Helm 3, kubeconform, Node.js (for the chat smoke test)
# No credentials are stored: the instance gets its AWS permissions from its IAM instance profile.

set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive

KUBECTL_MINOR="${KUBECTL_MINOR:-1.36}"
HELM_VERSION="${HELM_VERSION:-v3.22.2}"
KUBECONFORM_VERSION="${KUBECONFORM_VERSION:-v0.8.0}"

apt-get update
apt-get install -y ca-certificates curl wget gnupg unzip git fontconfig openjdk-21-jre \
  docker.io docker-buildx docker-compose-v2 nodejs npm

# Jenkins LTS (Java must be installed first; repository key as documented on jenkins.io)
install -d -m 0755 /etc/apt/keyrings
wget -q -O /etc/apt/keyrings/jenkins-keyring.asc https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key
echo "deb [signed-by=/etc/apt/keyrings/jenkins-keyring.asc] https://pkg.jenkins.io/debian-stable binary/" \
  > /etc/apt/sources.list.d/jenkins.list
apt-get update
apt-get install -y jenkins

# Let the jenkins user run Docker builds
usermod -aG docker jenkins
systemctl enable --now docker

# AWS CLI v2
curl -fsSL -o /tmp/awscliv2.zip https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip
unzip -q -o /tmp/awscliv2.zip -d /tmp
/tmp/aws/install --update
rm -rf /tmp/aws /tmp/awscliv2.zip

# kubectl (latest patch of the cluster's minor version)
KUBECTL_VERSION="$(curl -fsSL "https://dl.k8s.io/release/stable-${KUBECTL_MINOR}.txt")"
curl -fsSL -o /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
chmod 0755 /usr/local/bin/kubectl

# Helm 3
curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" | tar -xz -C /tmp
install -m 0755 /tmp/linux-amd64/helm /usr/local/bin/helm
rm -rf /tmp/linux-amd64

# kubeconform (Kubernetes schema validation in the pipeline)
curl -fsSL "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/kubeconform-linux-amd64.tar.gz" \
  | tar -xz -C /usr/local/bin kubeconform

systemctl enable jenkins
systemctl restart jenkins

set +x
echo "===================================================================="
echo " Jenkins is starting on port 8080."
echo " Initial admin password: sudo cat /var/lib/jenkins/secrets/initialAdminPassword"
echo " Versions:"
java -version 2>&1 | head -n 1
docker --version
aws --version
kubectl version --client 2>/dev/null | head -n 1
helm version --short
echo "===================================================================="