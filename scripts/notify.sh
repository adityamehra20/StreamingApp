#!/usr/bin/env bash
# Publish a pipeline / deployment event to the SNS topics created by infrastructure/chatops
# (optional ChatOps integration). Never fails the caller: a missing topic only prints a warning.
#
#   scripts/notify.sh success "Subject" "Message"
#   scripts/notify.sh failure "Subject" "Message"

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
load_config

STATUS="${1:-}"
SUBJECT="${2:-StreamingApp pipeline}"
MESSAGE="${3:-No details}"
case "$STATUS" in success|failure) ;; *) die "Usage: scripts/notify.sh success|failure <subject> <message>" ;; esac

if ! command -v aws >/dev/null 2>&1; then warn "aws CLI not found - notification skipped"; exit 0; fi
account="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text 2>/dev/null || true)}"
if [ -z "$account" ]; then warn "No AWS credentials - notification skipped"; exit 0; fi

topic="arn:aws:sns:${AWS_REGION}:${account}:${PROJECT_NAME}-deploy-${STATUS}"
# SNS subjects are limited to 100 ASCII characters
if aws sns publish --topic-arn "$topic" --subject "$(printf '%s' "$SUBJECT" | cut -c1-100)" --message "$MESSAGE" >/dev/null 2>&1; then
  ok "Notification sent to ${PROJECT_NAME}-deploy-${STATUS}"
else
  warn "Could not publish to ${PROJECT_NAME}-deploy-${STATUS} (ChatOps is optional; run infrastructure/chatops/setup-chatops.sh to enable it)"
fi
exit 0