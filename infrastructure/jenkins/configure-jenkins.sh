#!/usr/bin/env bash
# Configure the Jenkins EC2 instance from your own computer - no SSH, no setup-wizard clicking.
# Uses AWS Systems Manager Run Command (the instance role from launch-ec2.sh allows it).
#
#   infrastructure/jenkins/configure-jenkins.sh               # plugins, admin user, pipeline job, GitHub webhook
#   infrastructure/jenkins/configure-jenkins.sh --build       # start a pipeline build (default parameters)
#   infrastructure/jenkins/configure-jenkins.sh --build DEPLOY_TO_EKS=true   # ... with parameters
#   infrastructure/jenkins/configure-jenkins.sh --password    # print the Jenkins admin password
#
# Settings: GITHUB_USER (config/project.env), GIT_BRANCH (default: current branch), gh CLI for the webhook.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
require_aws
mkdir -p "$WORK_DIR"

NAME="${PROJECT_NAME}-jenkins"
REPO_URL="https://github.com/${GITHUB_USER}/StreamingApp.git"
BRANCH="${GIT_BRANCH:-$(git rev-parse --abbrev-ref HEAD)}"

INSTANCE_ID="$(aws ec2 describe-instances --filters "Name=tag:Name,Values=$NAME" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)"
[ "$INSTANCE_ID" != "None" ] && [ -n "$INSTANCE_ID" ] || die "No running instance named $NAME. Run infrastructure/jenkins/launch-ec2.sh first."
PUBLIC_DNS="$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" --query 'Reservations[0].Instances[0].PublicDnsName' --output text)"
JENKINS_URL="http://${PUBLIC_DNS}:8080/"

# Run shell commands on the instance and print their output. Usage: ssm_run <timeout-seconds> <command>...
ssm_run() {
  local timeout="$1" params="$WORK_DIR/ssm-params.json" id status
  shift
  {
    printf '{"executionTimeout":["%s"],"commands":[' "$timeout"
    local first=1 c
    for c in "$@"; do
      [ $first = 1 ] || printf ','
      first=0
      printf '"%s"' "$(printf '%s' "$c" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    done
    printf ']}'
  } > "$params"
  id="$(aws ssm send-command --instance-ids "$INSTANCE_ID" --document-name AWS-RunShellScript \
    --comment "$PROJECT_NAME jenkins" --parameters "file://$params" --query Command.CommandId --output text)"
  rm -f "$params"
  for _ in $(seq 1 $((timeout / 10 + 6))); do
    sleep 10
    status="$(aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCE_ID" --query Status --output text 2>/dev/null || echo Pending)"
    case "$status" in Pending|InProgress|Delayed) continue ;; *) break ;; esac
  done
  aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCE_ID" --query StandardOutputContent --output text
  [ "$status" = "Success" ] || { aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCE_ID" \
    --query StandardErrorContent --output text | tail -n 20 >&2; die "Remote command ended with status $status"; }
}

log "Waiting for the instance to register with Systems Manager"
for _ in $(seq 1 30); do
  [ "$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
      --query 'length(InstanceInformationList)' --output text)" = "1" ] && break
  sleep 10
done

case "${1:-}" in
  --password)
    ssm_run 60 "cat /root/jenkins-admin-password 2>/dev/null || cat /var/lib/jenkins/secrets/initialAdminPassword"
    exit 0 ;;
  --build)
    shift
    build_params=""
    for p in "$@"; do
      [[ "$p" =~ ^[A-Z_]+=[A-Za-z0-9._/-]*$ ]] || die "Build parameters look like NAME=value, got: $p"
      build_params="$build_params -p $p"
    done
    ssm_run 120 \
      "set -e" \
      "curl -fsS -o /tmp/jenkins-cli.jar http://localhost:8080/jnlpJars/jenkins-cli.jar" \
      "java -jar /tmp/jenkins-cli.jar -s http://localhost:8080/ -http -auth admin:\$(cat /root/jenkins-admin-password) build streamingapp$build_params 2>&1" \
      "echo BUILD QUEUED"
    ok "Build queued: ${JENKINS_URL}job/streamingapp/"
    exit 0 ;;
esac

log "Configuring Jenkins on $INSTANCE_ID (plugins, pipeline job for $REPO_URL @ $BRANCH) - takes 3-10 minutes"
script_b64="$(base64 -w0 infrastructure/jenkins/jenkins-bootstrap.sh)"
ssm_run 1500 \
  "echo $script_b64 | base64 -d > /tmp/jenkins-bootstrap.sh" \
  "bash /tmp/jenkins-bootstrap.sh '$REPO_URL' '$BRANCH' '$JENKINS_URL' > /tmp/jenkins-bootstrap.log 2>&1; rc=\$?" \
  "tail -n 15 /tmp/jenkins-bootstrap.log; exit \$rc"

# GitHub webhook (needs the gh CLI logged in as the repository owner)
HOOK_URL="${JENKINS_URL}github-webhook/"
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  existing="$(gh api "repos/${GITHUB_USER}/StreamingApp/hooks" --jq ".[] | select(.config.url == \"$HOOK_URL\") | .id")"
  if [ -n "$existing" ]; then
    log "GitHub webhook already exists (id $existing)"
  else
    gh api "repos/${GITHUB_USER}/StreamingApp/hooks" -f name=web -F active=true -f 'events[]=push' \
      -f "config[url]=$HOOK_URL" -f 'config[content_type]=json' -f 'config[insecure_ssl]=0' --jq .id >/dev/null
    ok "GitHub webhook created: $HOOK_URL (push events)"
  fi
else
  warn "gh CLI not logged in - add the webhook by hand: GitHub > Settings > Webhooks > $HOOK_URL (application/json, push)"
fi

ok "Jenkins is configured."
cat <<EOF

  Jenkins URL    : $JENKINS_URL
  Pipeline job   : ${JENKINS_URL}job/streamingapp/
  Login          : admin / password from: infrastructure/jenkins/configure-jenkins.sh --password
                   (change it: top-right user menu > Security)
  First build    : infrastructure/jenkins/configure-jenkins.sh --build
                   (the first run registers the parameters and the GitHub push trigger)
  Deploy access  : infrastructure/eks/grant-jenkins-access.sh
EOF
