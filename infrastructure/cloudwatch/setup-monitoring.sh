#!/usr/bin/env bash
# Set up CloudWatch for EKS: Observability add-on, log retention, SNS alarm topic, alarms, dashboard.
# Usage: infrastructure/cloudwatch/setup-monitoring.sh   (re-run after deploy to add ALB alarms)
# Billable: Container Insights metrics and log ingestion are charged by volume.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
need kubectl
require_aws

RETENTION_DAYS="${LOG_RETENTION_DAYS:-7}"
PREFIX="$PROJECT_NAME"
LOG_GROUP_BASE="/aws/containerinsights/$CLUSTER_NAME"
APP_LOG_GROUP="$LOG_GROUP_BASE/application"
ROLE_NAME="${CLUSTER_NAME}-cloudwatch-agent-role"
mkdir -p "$WORK_DIR"

# 1. Install CloudWatch add-on (with Pod Identity IAM role)
if ! aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  log "Creating IAM role $ROLE_NAME for the CloudWatch agent (EKS Pod Identity)"
  aws iam create-role --role-name "$ROLE_NAME" \
    --assume-role-policy-document file://infrastructure/iam/pod-identity-trust-policy.json \
    --tags "Key=Project,Value=$PROJECT_NAME" >/dev/null
fi
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy
ROLE_ARN="arn:aws:iam::${AWS_ACCOUNT_ID}:role/${ROLE_NAME}"

if aws eks describe-addon --cluster-name "$CLUSTER_NAME" --addon-name amazon-cloudwatch-observability >/dev/null 2>&1; then
  log "Add-on amazon-cloudwatch-observability is already installed"
else
  log "Installing the Amazon CloudWatch Observability add-on"
  # Retry: new IAM roles take a few seconds to propagate
  for attempt in 1 2 3 4 5; do
    if aws eks create-addon --cluster-name "$CLUSTER_NAME" --addon-name amazon-cloudwatch-observability \
         --pod-identity-associations "serviceAccount=cloudwatch-agent,roleArn=$ROLE_ARN" >/dev/null 2>"$WORK_DIR/addon.err"; then
      break
    fi
    [ "$attempt" -lt 5 ] || { cat "$WORK_DIR/addon.err" >&2; die "Could not create the add-on."; }
    sleep 10
  done
  rm -f "$WORK_DIR/addon.err"
fi
log "Waiting for the add-on to become ACTIVE"
aws eks wait addon-active --cluster-name "$CLUSTER_NAME" --addon-name amazon-cloudwatch-observability
kubectl -n amazon-cloudwatch get pods

# 2. Log groups and retention
for suffix in application dataplane host performance; do
  group="$LOG_GROUP_BASE/$suffix"
  aws logs create-log-group --log-group-name "$group" --tags "Project=$PROJECT_NAME" 2>/dev/null || true
  aws logs put-retention-policy --log-group-name "$group" --retention-in-days "$RETENTION_DAYS"
done
ok "Log groups under $LOG_GROUP_BASE keep data for $RETENTION_DAYS days"

# 3. SNS topic for alarms
ALARM_TOPIC_ARN="$(aws sns create-topic --name "${PREFIX}-alarms" --tags "Key=Project,Value=$PROJECT_NAME" --query TopicArn --output text)"
if [ -n "$ALERT_EMAIL" ]; then
  aws sns subscribe --topic-arn "$ALARM_TOPIC_ARN" --protocol email --notification-endpoint "$ALERT_EMAIL" >/dev/null
  log "Subscription request sent to $ALERT_EMAIL - confirm it from the e-mail AWS sends you"
fi

# 4. Metric filter counting app error log lines
aws logs put-metric-filter --log-group-name "$APP_LOG_GROUP" --filter-name "${PREFIX}-application-errors" \
  --filter-pattern "{ (\$.kubernetes.namespace_name = \"$NAMESPACE\") && (\$.log = \"*rror*\") }" \
  --metric-transformations "metricName=ApplicationErrorCount,metricNamespace=StreamingApp,metricValue=1,defaultValue=0"

# 5. CloudWatch alarms
alarm() { # name, description, namespace, metric, statistic, comparison, threshold, periods, missing-data, dimensions...
  local name="$1" description="$2" namespace="$3" metric="$4" stat="$5" comparison="$6" threshold="$7" periods="$8" missing="$9"
  shift 9
  aws cloudwatch put-metric-alarm --alarm-name "${PREFIX}-$name" --alarm-description "$description" \
    --namespace "$namespace" --metric-name "$metric" --statistic "$stat" --period 300 \
    --evaluation-periods "$periods" --datapoints-to-alarm "$periods" \
    --comparison-operator "$comparison" --threshold "$threshold" --treat-missing-data "$missing" \
    --alarm-actions "$ALARM_TOPIC_ARN" --ok-actions "$ALARM_TOPIC_ARN" \
    --dimensions "$@" --tags "Key=Project,Value=$PROJECT_NAME"
  log "alarm ${PREFIX}-$name"
}
CLUSTER_DIM="Name=ClusterName,Value=$CLUSTER_NAME"
NS_DIM="Name=Namespace,Value=$NAMESPACE"

alarm node-cpu-high "Average node CPU above 80% for 10 minutes" \
  ContainerInsights node_cpu_utilization Average GreaterThanThreshold 80 2 notBreaching "$CLUSTER_DIM"
alarm node-memory-high "Average node memory above 80% for 10 minutes" \
  ContainerInsights node_memory_utilization Average GreaterThanThreshold 80 2 notBreaching "$CLUSTER_DIM"
alarm node-disk-high "Node file system above 80%" \
  ContainerInsights node_filesystem_utilization Maximum GreaterThanThreshold 80 1 notBreaching "$CLUSTER_DIM"
alarm node-failed "At least one worker node reports a failed condition" \
  ContainerInsights cluster_failed_node_count Maximum GreaterThanThreshold 0 1 notBreaching "$CLUSTER_DIM"

for service in auth streaming admin chat frontend; do
  alarm "$service-no-running-pods" "No running pod behind the $service service" \
    ContainerInsights service_number_of_running_pods Minimum LessThanThreshold 1 1 breaching \
    "$CLUSTER_DIM" "$NS_DIM" "Name=Service,Value=${service}-svc"
  alarm "$service-restarts" "Containers of $service restarted more than 3 times in 5 minutes" \
    ContainerInsights pod_number_of_container_restarts Sum GreaterThanThreshold 3 1 notBreaching \
    "$CLUSTER_DIM" "$NS_DIM" "Name=PodName,Value=$service"
  alarm "$service-memory-near-limit" "$service pods use more than 90% of their memory limit" \
    ContainerInsights pod_memory_utilization_over_pod_limit Average GreaterThanThreshold 90 2 notBreaching \
    "$CLUSTER_DIM" "$NS_DIM" "Name=PodName,Value=$service"
done

aws cloudwatch put-metric-alarm --alarm-name "${PREFIX}-application-errors" \
  --alarm-description "More than 20 error lines in the application logs within 5 minutes" \
  --namespace StreamingApp --metric-name ApplicationErrorCount --statistic Sum --period 300 \
  --evaluation-periods 1 --datapoints-to-alarm 1 --comparison-operator GreaterThanThreshold --threshold 20 \
  --treat-missing-data notBreaching --alarm-actions "$ALARM_TOPIC_ARN" --ok-actions "$ALARM_TOPIC_ARN" \
  --tags "Key=Project,Value=$PROJECT_NAME"
log "alarm ${PREFIX}-application-errors"

# ALB alarms need the load balancer created by the Ingress
ALB_DIMENSION="not-deployed-yet"
host="$(ingress_host)"
if [ -n "$host" ]; then
  alb_arn="$(aws elbv2 describe-load-balancers --query "LoadBalancers[?DNSName=='$host'].LoadBalancerArn" --output text 2>/dev/null || true)"
  if [ -n "$alb_arn" ] && [ "$alb_arn" != "None" ]; then
    ALB_DIMENSION="${alb_arn#*:loadbalancer/}"
    alarm alb-5xx "The load balancer returned more than 10 HTTP 5xx responses in 5 minutes" \
      AWS/ApplicationELB HTTPCode_ELB_5XX_Count Sum GreaterThanThreshold 10 1 notBreaching \
      "Name=LoadBalancer,Value=$ALB_DIMENSION"
    alarm alb-target-5xx "The services returned more than 10 HTTP 5xx responses in 5 minutes" \
      AWS/ApplicationELB HTTPCode_Target_5XX_Count Sum GreaterThanThreshold 10 1 notBreaching \
      "Name=LoadBalancer,Value=$ALB_DIMENSION"
  fi
else
  warn "The application Ingress has no address yet - re-run this script after scripts/deploy.sh to add the load balancer alarm and widgets."
fi

# Create dashboard from template
content="$(cat infrastructure/cloudwatch/dashboard.json.tpl)"
content="${content//\$\{AWS_REGION\}/$AWS_REGION}"
content="${content//\$\{CLUSTER_NAME\}/$CLUSTER_NAME}"
content="${content//\$\{NAMESPACE\}/$NAMESPACE}"
content="${content//\$\{APP_LOG_GROUP\}/$APP_LOG_GROUP}"
content="${content//\$\{ALB_DIMENSION\}/$ALB_DIMENSION}"
printf '%s\n' "$content" > "$WORK_DIR/dashboard.json"
aws cloudwatch put-dashboard --dashboard-name "${PREFIX}-overview" --dashboard-body "file://$WORK_DIR/dashboard.json" >/dev/null
rm -f "$WORK_DIR/dashboard.json"

ok "Monitoring is configured."
cat <<EOF

  Dashboard : https://${AWS_REGION}.console.aws.amazon.com/cloudwatch/home?region=${AWS_REGION}#dashboards:name=${PREFIX}-overview
  Alarms    : https://${AWS_REGION}.console.aws.amazon.com/cloudwatch/home?region=${AWS_REGION}#alarmsV2:?search=${PREFIX}-
  App logs  : log group $APP_LOG_GROUP
  Tail logs : aws logs tail $APP_LOG_GROUP --follow --filter-pattern '{ \$.kubernetes.namespace_name = "$NAMESPACE" }'

  Metrics and logs appear a few minutes after the add-on starts. Alarms stay in
  INSUFFICIENT_DATA until the first data points arrive.
EOF