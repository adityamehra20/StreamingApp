#!/usr/bin/env bash
# Create one private Amazon ECR repository per application component (idempotent).
# Repositories: streaming-auth, streaming-stream, streaming-admin, streaming-chat, streaming-frontend
#
# Cost: ECR storage is billed per GB-month; five small images stay well under one US dollar a month.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
require_aws

for repo in $(image_repos); do
  if aws ecr describe-repositories --repository-names "$repo" >/dev/null 2>&1; then
    log "Repository $repo already exists"
  else
    log "Creating repository $repo"
    aws ecr create-repository \
      --repository-name "$repo" \
      --image-scanning-configuration scanOnPush=true \
      --image-tag-mutability MUTABLE \
      --encryption-configuration encryptionType=AES256 \
      --tags "Key=Project,Value=$PROJECT_NAME" "Key=ManagedBy,Value=script" >/dev/null
  fi
  aws ecr put-lifecycle-policy --repository-name "$repo" \
    --lifecycle-policy-text file://infrastructure/ecr/lifecycle-policy.json >/dev/null
done

ok "ECR repositories in $AWS_REGION:"
aws ecr describe-repositories --repository-names $(image_repos) \
  --query 'repositories[].[repositoryName,repositoryUri]' --output text | sed 's/^/  /'