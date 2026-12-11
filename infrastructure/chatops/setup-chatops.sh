#!/usr/bin/env bash
# OPTIONAL bonus: ChatOps notifications. Independent of the core project - if it is not set up,
# the pipeline still works and scripts/notify.sh only prints a warning.
#
# Creates (CloudFormation stack <project>-chatops):
#   SNS topic <project>-deploy-success     pipeline / deployment succeeded
#   SNS topic <project>-deploy-failure     pipeline / deployment failed
#   Lambda    <project>-chatops-notifier   forwards both topics (and CloudWatch alarms) to chat
#
#   infrastructure/chatops/setup-chatops.sh --slack       # asks for the Slack incoming-webhook URL
#   infrastructure/chatops/setup-chatops.sh --telegram    # asks for the bot token and chat id
#   infrastructure/chatops/setup-chatops.sh --email you@example.com   # e-mail instead of / as well as chat
#   infrastructure/chatops/setup-chatops.sh --test        # publish one test message to each topic
#
# The webhook URL / bot token is typed at a hidden prompt and stored as an encrypted SSM parameter.
# It is never written to the repository, to shell history, or to Jenkins.
# Cost: SNS, Lambda and SSM standard parameters stay inside the free tier at this volume.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
require_aws

STACK="${PROJECT_NAME}-chatops"
EMAIL=""
ASK_SLACK=0
ASK_TELEGRAM=0
TEST_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --slack)    ASK_SLACK=1; shift ;;
    --telegram) ASK_TELEGRAM=1; shift ;;
    --email)    EMAIL="$2"; shift 2 ;;
    --test)     TEST_ONLY=1; shift ;;
    *) die "Unknown option: $1" ;;
  esac
done

put_secret() { # parameter name, prompt
  local value
  read -r -s -p "$2: " value; echo
  [ -n "$value" ] || die "Nothing entered."
  aws ssm put-parameter --name "$1" --type SecureString --overwrite --value "$value" \
    --description "StreamingApp ChatOps credential" >/dev/null
  ok "Stored $1 (encrypted)"
}

if [ "$TEST_ONLY" -eq 0 ]; then
  if [ "$ASK_SLACK" -eq 1 ]; then
    put_secret "/${PROJECT_NAME}/chatops/slack-webhook-url" "Paste the Slack incoming webhook URL (input hidden)"
  fi
  if [ "$ASK_TELEGRAM" -eq 1 ]; then
    put_secret "/${PROJECT_NAME}/chatops/telegram-bot-token" "Paste the Telegram bot token (input hidden)"
    put_secret "/${PROJECT_NAME}/chatops/telegram-chat-id" "Enter the Telegram chat id (input hidden)"
  fi

  ALARM_TOPIC_ARN="$(aws sns list-topics --query "Topics[?ends_with(TopicArn, ':${PROJECT_NAME}-alarms')].TopicArn | [0]" --output text 2>/dev/null || true)"
  [ "$ALARM_TOPIC_ARN" != "None" ] || ALARM_TOPIC_ARN=""

  log "Deploying CloudFormation stack $STACK"
  aws cloudformation deploy --stack-name "$STACK" \
    --template-file infrastructure/chatops/chatops.yaml \
    --capabilities CAPABILITY_NAMED_IAM \
    --no-fail-on-empty-changeset \
    --parameter-overrides "ProjectName=$PROJECT_NAME" "AlarmTopicArn=$ALARM_TOPIC_ARN" "NotificationEmail=$EMAIL" \
    --tags "Project=$PROJECT_NAME"
  [ -z "$EMAIL" ] || log "Confirm the two subscription e-mails that AWS sent to $EMAIL"
  [ -n "$ALARM_TOPIC_ARN" ] || log "No alarm topic found yet - run this script again after setup-monitoring.sh to forward alarms too"
fi

log "Publishing test messages"
bash scripts/notify.sh success "StreamingApp ChatOps test (success)" "Test message from setup-chatops.sh. If you can read this in your channel, success notifications work."
bash scripts/notify.sh failure "StreamingApp ChatOps test (failure)" "Test message from setup-chatops.sh. If you can read this in your channel, failure notifications work."

cat <<EOF

  Check your Slack / Telegram channel (or inbox) for two messages.
  Nothing arrived? Look at the function log:
    aws logs tail /aws/lambda/${PROJECT_NAME}-chatops-notifier --since 10m
EOF