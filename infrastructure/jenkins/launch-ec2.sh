#!/usr/bin/env bash
# Launch an EC2 instance with Jenkins (project requirement: "Install Jenkins on an AWS EC2 instance").
#
#   infrastructure/jenkins/launch-ec2.sh --plan   # show what would be created
#   infrastructure/jenkins/launch-ec2.sh          # create it (asks for confirmation)
#
# What it creates:
#   - IAM role + instance profile  <project>-jenkins-role   (push to the five ECR repositories,
#     describe the EKS cluster, publish to the deployment SNS topics, Session Manager access)
#   - Security group <project>-jenkins-sg: port 8080 from YOUR current public IP and from GitHub's
#     webhook address ranges. No SSH port: use EC2 > Connect > Session Manager in the AWS console.
#   - One t3.medium Ubuntu 24.04 instance (30 GB gp3), installed by install-jenkins.sh
#
# THIS CREATES BILLABLE RESOURCES (EC2 instance, EBS volume, public IPv4 address).
# Stop the instance when you are not using it; remove it with: scripts/cleanup.sh --jenkins

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
need curl
require_aws

INSTANCE_TYPE="${JENKINS_INSTANCE_TYPE:-t3.medium}"
NAME="${PROJECT_NAME}-jenkins"
ROLE="${PROJECT_NAME}-jenkins-role"
SG_NAME="${PROJECT_NAME}-jenkins-sg"
mkdir -p "$WORK_DIR"

MY_IP="$(curl -fsS -m 10 https://checkip.amazonaws.com | tr -d '[:space:]')"
[[ "$MY_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Could not determine your public IP address."

cat <<EOF

  Instance       : $NAME ($INSTANCE_TYPE, Ubuntu 24.04, 30 GB gp3) in $AWS_REGION, default VPC
  IAM role       : $ROLE (ECR push for streaming-*, eks:DescribeCluster, SNS publish, Session Manager)
  Security group : $SG_NAME - TCP 8080 from $MY_IP/32 and from GitHub webhook ranges; no SSH

  Billable while it exists: EC2 instance hours (stopped = no compute charge), 30 GB EBS, public IPv4.

EOF
if [ "${1:-}" = "--plan" ]; then ok "Plan only - nothing was created."; exit 0; fi

existing="$(aws ec2 describe-instances --filters "Name=tag:Name,Values=$NAME" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)"
if [ "$existing" != "None" ] && [ -n "$existing" ]; then
  die "An instance named $NAME already exists ($existing). Start it from the EC2 console or remove it with scripts/cleanup.sh --jenkins."
fi
confirm "Create the Jenkins EC2 instance in account $AWS_ACCOUNT_ID now?"

# --- IAM role and instance profile -------------------------------------------------------------
if ! aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  aws iam create-role --role-name "$ROLE" --assume-role-policy-document file://infrastructure/iam/ec2-trust-policy.json \
    --tags "Key=Project,Value=$PROJECT_NAME" >/dev/null
fi
render_template infrastructure/iam/jenkins-ci-policy.json.tpl "$WORK_DIR/jenkins-ci-policy.json"
aws iam put-role-policy --role-name "$ROLE" --policy-name "${PROJECT_NAME}-jenkins-ci" \
  --policy-document "file://$WORK_DIR/jenkins-ci-policy.json"
rm -f "$WORK_DIR/jenkins-ci-policy.json"
aws iam attach-role-policy --role-name "$ROLE" --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
if ! aws iam get-instance-profile --instance-profile-name "$ROLE" >/dev/null 2>&1; then
  aws iam create-instance-profile --instance-profile-name "$ROLE" >/dev/null
  aws iam add-role-to-instance-profile --instance-profile-name "$ROLE" --role-name "$ROLE"
  log "Waiting for the instance profile to propagate"
  sleep 15
fi

# --- Security group ----------------------------------------------------------------------------
VPC_ID="$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)"
[ "$VPC_ID" != "None" ] || die "No default VPC in $AWS_REGION. Create one with: aws ec2 create-default-vpc"
SG_ID="$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC_ID" \
  --query 'SecurityGroups[0].GroupId' --output text)"
if [ "$SG_ID" = "None" ] || [ -z "$SG_ID" ]; then
  SG_ID="$(aws ec2 create-security-group --group-name "$SG_NAME" --description "Jenkins for $PROJECT_NAME" --vpc-id "$VPC_ID" \
    --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=$PROJECT_NAME},{Key=Name,Value=$SG_NAME}]" \
    --query GroupId --output text)"
fi
allow() { aws ec2 authorize-security-group-ingress --group-id "$SG_ID" --protocol tcp --port 8080 --cidr "$1" >/dev/null 2>&1 || true; }
allow "$MY_IP/32"
# GitHub publishes the address ranges its webhooks come from
for cidr in $(curl -fsS -m 15 https://api.github.com/meta | tr -d ' "' | awk '/^hooks:\[/{flag=1;next} /^\]/{flag=0} flag' | tr -d ',' | grep -v ':'); do
  allow "$cidr"
done

# --- Instance ----------------------------------------------------------------------------------
AMI_ID="$(aws ssm get-parameter --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query Parameter.Value --output text)"
INSTANCE_ID="$(aws ec2 run-instances --image-id "$AMI_ID" --instance-type "$INSTANCE_TYPE" \
  --iam-instance-profile "Name=$ROLE" --security-group-ids "$SG_ID" --associate-public-ip-address \
  --block-device-mappings 'DeviceName=/dev/sda1,Ebs={VolumeSize=30,VolumeType=gp3,Encrypted=true,DeleteOnTermination=true}' \
  --metadata-options 'HttpTokens=required,HttpPutResponseHopLimit=1,HttpEndpoint=enabled' \
  --user-data file://infrastructure/jenkins/install-jenkins.sh \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$NAME},{Key=Project,Value=$PROJECT_NAME}]" \
                       "ResourceType=volume,Tags=[{Key=Name,Value=$NAME},{Key=Project,Value=$PROJECT_NAME}]" \
  --query 'Instances[0].InstanceId' --output text)"
log "Instance $INSTANCE_ID launched - waiting until it is running"
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
PUBLIC_DNS="$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" --query 'Reservations[0].Instances[0].PublicDnsName' --output text)"

ok "Jenkins EC2 instance is running. The installation takes about 5 more minutes."
cat <<EOF

  Jenkins URL      : http://$PUBLIC_DNS:8080
  Webhook URL      : http://$PUBLIC_DNS:8080/github-webhook/
  Admin password   : AWS console > EC2 > Instances > $NAME > Connect > Session Manager > Connect, then run
                     sudo cat /var/lib/jenkins/secrets/initialAdminPassword
  Install log      : sudo tail -n 30 /var/log/cloud-init-output.log
  Allow deployment : infrastructure/eks/grant-jenkins-access.sh   (after the EKS cluster exists)

  The public DNS name changes when the instance is stopped and started again.
  Your IP ($MY_IP) may also change; re-run this script's "allow" step from the EC2 console if Jenkins stops loading.
EOF