#!/usr/bin/env bash
# Remove the AWS resources of this project. Nothing is deleted unless you name what to delete
# and type the confirmation.
#
#   scripts/cleanup.sh                 # list what exists (read-only)
#   scripts/cleanup.sh --app           # Helm release, ALB, MongoDB volume, Kubernetes Secret
#   scripts/cleanup.sh --monitoring    # CloudWatch add-on, alarms, dashboard, log groups, alarm topic
#   scripts/cleanup.sh --chatops       # ChatOps stack (SNS topics, Lambda) and its SSM parameters
#   scripts/cleanup.sh --jenkins       # Jenkins EC2 instance, security group, IAM role
#   scripts/cleanup.sh --cluster       # EKS cluster, node group, VPC, load balancer controller roles
#   scripts/cleanup.sh --registry      # the five ECR repositories and all images
#   scripts/cleanup.sh --bucket        # the S3 media bucket and every object in it
#   scripts/cleanup.sh --all           # everything above, in a safe order
#
# Do NOT run this before your submission has been evaluated if the assessor may want to see the
# running application. Collect the evidence first (scripts/collect-evidence.sh + screenshots).

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config
require_aws

DO_APP=0; DO_MON=0; DO_CHAT=0; DO_JENKINS=0; DO_CLUSTER=0; DO_ECR=0; DO_S3=0
while [ $# -gt 0 ]; do
  case "$1" in
    --app)        DO_APP=1 ;;
    --monitoring) DO_MON=1 ;;
    --chatops)    DO_CHAT=1 ;;
    --jenkins)    DO_JENKINS=1 ;;
    --cluster)    DO_CLUSTER=1 ;;
    --registry)   DO_ECR=1 ;;
    --bucket)     DO_S3=1 ;;
    --all)        DO_APP=1; DO_MON=1; DO_CHAT=1; DO_JENKINS=1; DO_CLUSTER=1; DO_ECR=1; DO_S3=1 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

cluster_exists() { aws eks describe-cluster --name "$CLUSTER_NAME" >/dev/null 2>&1; }
jenkins_instance() {
  aws ec2 describe-instances --filters "Name=tag:Name,Values=${PROJECT_NAME}-jenkins" \
    "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text 2>/dev/null || true
}

inventory() {
  log "Resources of project '$PROJECT_NAME' in account $AWS_ACCOUNT_ID / $AWS_REGION"
  if cluster_exists; then echo "  EKS cluster        : $CLUSTER_NAME (BILLED HOURLY: control plane + nodes)"; else echo "  EKS cluster        : none"; fi
  echo "  Load balancers     : $(aws elbv2 describe-load-balancers --query "length(LoadBalancers[?starts_with(LoadBalancerName, 'k8s-')])" --output text 2>/dev/null || echo '?') created by Kubernetes (billed hourly)"
  local jenkins_ids
  jenkins_ids="$(jenkins_instance | tr '\t' ' ')"
  echo "  Jenkins instance   : ${jenkins_ids:-none}"
  echo "  ECR repositories   : $(aws ecr describe-repositories --query "length(repositories[?starts_with(repositoryName, 'streaming-')])" --output text 2>/dev/null || echo '?')"
  if aws s3api head-bucket --bucket "$S3_BUCKET" >/dev/null 2>&1; then echo "  S3 bucket          : $S3_BUCKET"; else echo "  S3 bucket          : none"; fi
  echo "  CloudWatch alarms  : $(aws cloudwatch describe-alarms --alarm-name-prefix "${PROJECT_NAME}-" --query 'length(MetricAlarms)' --output text 2>/dev/null || echo '?')"
  echo "  Log groups         : $(aws logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/$CLUSTER_NAME" --query 'length(logGroups)' --output text 2>/dev/null || echo '?')"
  if aws cloudformation describe-stacks --stack-name "${PROJECT_NAME}-chatops" >/dev/null 2>&1; then echo "  ChatOps stack      : ${PROJECT_NAME}-chatops"; else echo "  ChatOps stack      : none"; fi
  echo "  Unattached volumes : $(aws ec2 describe-volumes --filters Name=status,Values=available --query 'length(Volumes)' --output text 2>/dev/null || echo '?') (check the EC2 console if this is not 0)"
}

if [ $((DO_APP + DO_MON + DO_CHAT + DO_JENKINS + DO_CLUSTER + DO_ECR + DO_S3)) -eq 0 ]; then
  inventory
  printf '\nNothing was deleted. Choose what to remove, for example: scripts/cleanup.sh --all\n'
  exit 0
fi

inventory
confirm "Delete the selected resources of project '$PROJECT_NAME' in account $AWS_ACCOUNT_ID? This cannot be undone."

# --- Application (must go first: deleting the Ingress is what removes the ALB) -----------------
if [ "$DO_APP" -eq 1 ] && cluster_exists; then
  need kubectl helm
  aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null
  log "Removing the Helm release and the load balancer"
  helm uninstall "$HELM_RELEASE" -n "$NAMESPACE" --wait >/dev/null 2>&1 || true
  kubectl -n "$NAMESPACE" delete ingress --all --wait=true --timeout=180s >/dev/null 2>&1 || true
  log "Removing the MongoDB volume and the Secret"
  kubectl -n "$NAMESPACE" delete pvc --all --wait=true --timeout=180s >/dev/null 2>&1 || true
  kubectl -n "$NAMESPACE" delete secret streamingapp-secrets >/dev/null 2>&1 || true
  kubectl delete namespace "$NAMESPACE" --wait=true --timeout=180s >/dev/null 2>&1 || true
  ok "Application removed"
fi

# --- Monitoring --------------------------------------------------------------------------------
if [ "$DO_MON" -eq 1 ]; then
  log "Removing CloudWatch alarms, dashboard, metric filter, add-on and log groups"
  names="$(aws cloudwatch describe-alarms --alarm-name-prefix "${PROJECT_NAME}-" --query 'MetricAlarms[].AlarmName' --output text 2>/dev/null || true)"
  # shellcheck disable=SC2086
  [ -z "$names" ] || aws cloudwatch delete-alarms --alarm-names $names
  aws cloudwatch delete-dashboards --dashboard-names "${PROJECT_NAME}-overview" >/dev/null 2>&1 || true
  if cluster_exists; then
    aws eks delete-addon --cluster-name "$CLUSTER_NAME" --addon-name amazon-cloudwatch-observability >/dev/null 2>&1 || true
  fi
  for group in $(aws logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/$CLUSTER_NAME" --query 'logGroups[].logGroupName' --output text 2>/dev/null || true); do
    aws logs delete-log-group --log-group-name "$group" || true
  done
  topic="arn:aws:sns:${AWS_REGION}:${AWS_ACCOUNT_ID}:${PROJECT_NAME}-alarms"
  aws sns delete-topic --topic-arn "$topic" >/dev/null 2>&1 || true
  role="${CLUSTER_NAME}-cloudwatch-agent-role"
  aws iam detach-role-policy --role-name "$role" --policy-arn arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy >/dev/null 2>&1 || true
  aws iam delete-role --role-name "$role" >/dev/null 2>&1 || true
  ok "Monitoring removed"
fi

# --- ChatOps -----------------------------------------------------------------------------------
if [ "$DO_CHAT" -eq 1 ]; then
  log "Removing the ChatOps stack and its parameters"
  aws cloudformation delete-stack --stack-name "${PROJECT_NAME}-chatops" >/dev/null 2>&1 || true
  aws cloudformation wait stack-delete-complete --stack-name "${PROJECT_NAME}-chatops" >/dev/null 2>&1 || true
  for param in slack-webhook-url telegram-bot-token telegram-chat-id; do
    aws ssm delete-parameter --name "/${PROJECT_NAME}/chatops/$param" >/dev/null 2>&1 || true
  done
  ok "ChatOps removed"
fi

# --- Jenkins -----------------------------------------------------------------------------------
if [ "$DO_JENKINS" -eq 1 ]; then
  ids="$(jenkins_instance)"
  if [ -n "$ids" ]; then
    log "Terminating Jenkins instance(s): $ids"
    # shellcheck disable=SC2086
    aws ec2 terminate-instances --instance-ids $ids >/dev/null
    # shellcheck disable=SC2086
    aws ec2 wait instance-terminated --instance-ids $ids
  fi
  sg="$(aws ec2 describe-security-groups --filters "Name=group-name,Values=${PROJECT_NAME}-jenkins-sg" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || true)"
  [ -z "$sg" ] || [ "$sg" = "None" ] || aws ec2 delete-security-group --group-id "$sg" >/dev/null 2>&1 || true
  role="${PROJECT_NAME}-jenkins-role"
  aws iam remove-role-from-instance-profile --instance-profile-name "$role" --role-name "$role" >/dev/null 2>&1 || true
  aws iam delete-instance-profile --instance-profile-name "$role" >/dev/null 2>&1 || true
  aws iam delete-role-policy --role-name "$role" --policy-name "${PROJECT_NAME}-jenkins-ci" >/dev/null 2>&1 || true
  aws iam detach-role-policy --role-name "$role" --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore >/dev/null 2>&1 || true
  aws iam delete-role --role-name "$role" >/dev/null 2>&1 || true
  ok "Jenkins removed"
fi

# --- Cluster -----------------------------------------------------------------------------------
if [ "$DO_CLUSTER" -eq 1 ] && cluster_exists; then
  need eksctl kubectl
  aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null
  left="$(kubectl get ingress -A --no-headers 2>/dev/null | wc -l | tr -d ' ')"
  if [ "$left" != "0" ]; then
    die "An Ingress still exists. Its load balancer would be orphaned (and keep costing money). Run: scripts/cleanup.sh --app"
  fi
  log "Deleting the EKS cluster $CLUSTER_NAME (10-15 minutes)"
  if command -v helm >/dev/null 2>&1; then helm uninstall aws-load-balancer-controller -n kube-system >/dev/null 2>&1 || true; fi
  eksctl delete cluster --name "$CLUSTER_NAME" --region "$AWS_REGION" --disable-nodegroup-eviction --wait
  for policy in "${CLUSTER_NAME}-lbc-policy" "${CLUSTER_NAME}-app-s3-policy"; do
    arn="arn:aws:iam::${AWS_ACCOUNT_ID}:policy/$policy"
    for version in $(aws iam list-policy-versions --policy-arn "$arn" --query 'Versions[?IsDefaultVersion==`false`].VersionId' --output text 2>/dev/null || true); do
      aws iam delete-policy-version --policy-arn "$arn" --version-id "$version" >/dev/null 2>&1 || true
    done
    aws iam delete-policy --policy-arn "$arn" >/dev/null 2>&1 || true
  done
  ok "Cluster removed"
fi

# --- Registry and bucket -----------------------------------------------------------------------
if [ "$DO_ECR" -eq 1 ]; then
  for repo in $(image_repos); do
    aws ecr delete-repository --repository-name "$repo" --force >/dev/null 2>&1 || true
  done
  ok "ECR repositories removed"
fi
if [ "$DO_S3" -eq 1 ]; then
  aws s3 rb "s3://$S3_BUCKET" --force >/dev/null 2>&1 || true
  ok "S3 bucket removed"
fi

echo
inventory
cat <<EOF

Final check in the AWS console (region $AWS_REGION): EC2 > Instances, EC2 > Load Balancers,
EC2 > Volumes, EKS > Clusters and CloudFormation > Stacks should show nothing for this project.
The next day, Billing > Bills should show no new EKS / EC2 / ELB charges.
EOF