# Monitoring and logging

Metrics and logs go to Amazon CloudWatch through the **Amazon CloudWatch Observability** EKS
add-on, which runs the CloudWatch agent and Fluent Bit on every node.

```bash
bash infrastructure/cloudwatch/setup-monitoring.sh
```

Run it once after the cluster exists, and once more after the application is deployed: the load
balancer alarm and widgets need the ALB that the Ingress creates.

> Status: the script and dashboard are written and syntax-checked. They have not been run against
> AWS yet, so the alarm thresholds and metric names below are still to be confirmed with real data
> (START-HERE step 13).

## What is collected

| Data | Source | Where in CloudWatch |
| --- | --- | --- |
| Cluster metrics: node count, failed nodes | CloudWatch agent | Metrics > `ContainerInsights`, dimension `ClusterName` |
| Node metrics: CPU, memory, disk, network | CloudWatch agent | `ContainerInsights`, `node_*` |
| Pod and container metrics: CPU, memory, restarts, running pods | CloudWatch agent | `ContainerInsights`, `pod_*`, `service_*` |
| Application logs (stdout and stderr of every container) | Fluent Bit | Log group `/aws/containerinsights/<cluster>/application` |
| Node system logs | Fluent Bit | `/aws/containerinsights/<cluster>/dataplane` and `/host` |
| Raw performance events | CloudWatch agent | `/aws/containerinsights/<cluster>/performance` |
| Load balancer: requests, errors, latency | AWS | Metrics > `AWS/ApplicationELB` |
| Application error count | Metric filter on the application log group | Metrics > `StreamingApp` > `ApplicationErrorCount` |

Log retention is 7 days on all four log groups (`LOG_RETENTION_DAYS` to change it). Without a
retention policy CloudWatch keeps logs forever and bills for the storage.

The agent gets its permissions (`CloudWatchAgentServerPolicy`) from an IAM role through EKS Pod
Identity, not from the node role.

## Alarms

All alarms are named `streamingapp-...` and notify the SNS topic `streamingapp-alarms`. Set
`ALERT_EMAIL` in `config/project.env` before running the script to receive them by e-mail (confirm
the subscription e-mail from AWS).

| Alarm | Condition |
| --- | --- |
| `node-cpu-high` | Average node CPU above 80 % for 10 minutes |
| `node-memory-high` | Average node memory above 80 % for 10 minutes |
| `node-disk-high` | Node file system above 80 % |
| `node-failed` | A worker node reports a failed condition |
| `<service>-no-running-pods` | No running pod behind `auth-svc`, `streaming-svc`, `admin-svc`, `chat-svc` or `frontend-svc` (missing data counts as breaching) |
| `<service>-restarts` | Containers of the service restarted more than 3 times in 5 minutes |
| `<service>-memory-near-limit` | Pods use more than 90 % of their memory limit for 10 minutes |
| `application-errors` | More than 20 log lines containing "error" in 5 minutes |
| `alb-5xx`, `alb-target-5xx` | More than 10 HTTP 5xx responses in 5 minutes from the load balancer or the services |

New alarms show `INSUFFICIENT_DATA` until the first data points arrive (a few minutes).

## Dashboard

`streamingapp-overview` (CloudWatch > Dashboards) shows node CPU, memory and disk; node count;
running pods per service; pod CPU and memory; container restarts; load balancer requests, errors
and response time; the application error count; and the latest application log lines.

## Using it

### Metrics

CloudWatch console > **Container Insights** > choose the cluster. Views: Clusters, Nodes,
Namespaces (`streamingapp`), Services, Pods. Or Metrics > All metrics > `ContainerInsights`.

From the command line:

```bash
kubectl top nodes
kubectl -n streamingapp top pods

aws cloudwatch list-metrics --namespace ContainerInsights \
  --dimensions Name=ClusterName,Value=streamingapp-eks --query 'Metrics[].MetricName' --output text | tr '\t' '\n' | sort -u
```

### Logs

Console: CloudWatch > Log groups > `/aws/containerinsights/streamingapp-eks/application`.
Each event is JSON with the container's line in `log` and the pod in `kubernetes.pod_name`.

Logs Insights query (select the application log group):

```
fields @timestamp, kubernetes.pod_name, log
| filter kubernetes.namespace_name = "streamingapp"
| filter log like /(?i)error/
| sort @timestamp desc
| limit 50
```

Command line:

```bash
aws logs tail /aws/containerinsights/streamingapp-eks/application --follow \
  --filter-pattern '{ $.kubernetes.namespace_name = "streamingapp" }'

kubectl -n streamingapp logs deploy/auth --tail 50      # straight from the cluster
```

In Git Bash, log group names that start with `/` are only passed correctly when path conversion
is off. The project scripts do this themselves; for commands typed by hand run
`export MSYS_NO_PATHCONV=1` first.

### Verify that monitoring works

| Check | Command or place | Expected |
| --- | --- | --- |
| Add-on is active | `aws eks describe-addon --cluster-name streamingapp-eks --addon-name amazon-cloudwatch-observability --query addon.status` | `"ACTIVE"` |
| Agents are running | `kubectl -n amazon-cloudwatch get pods` | One `cloudwatch-agent` and one `fluent-bit` pod per node, all `Running` |
| Metrics arrive | `aws cloudwatch list-metrics --namespace ContainerInsights --dimensions Name=ClusterName,Value=streamingapp-eks --query 'length(Metrics)'` | A number greater than 0 |
| Logs arrive | `aws logs describe-log-streams --log-group-name /aws/containerinsights/streamingapp-eks/application --max-items 5 --query 'logStreams[].logStreamName'` | Stream names containing pod names |
| Alarms exist | `aws cloudwatch describe-alarms --alarm-name-prefix streamingapp- --query 'MetricAlarms[].[AlarmName,StateValue]' --output table` | The alarms listed above |
| An alarm fires | `aws cloudwatch set-alarm-state --alarm-name streamingapp-node-cpu-high --state-value ALARM --state-reason "manual test"` | E-mail or chat notification; the alarm returns to its real state at the next evaluation |

A real alarm test: `kubectl -n streamingapp scale deploy/frontend --replicas=0`, wait about five
minutes for `streamingapp-frontend-no-running-pods`, then scale back to 2.

## What is not logged

- MongoDB connection strings are masked before they are logged (`mongodb://***:***@...`).
- `JWT_SECRET` and tokens are never logged by the services.
- The chat service logs the e-mail address of a user who connects or disconnects. Treat the
  application log group as personal data and keep its retention short.
- `adminService` and `chatService` log one line per HTTP request (method, path, status).

## Things to confirm on the first run

- `pod_number_of_container_restarts` is alarmed on the sum over five minutes. If the metric turns
  out to be a running total in your add-on version, the alarm will stay in ALARM after one
  restart; switch the statistic to `Maximum` with a suitable threshold in
  `setup-monitoring.sh`.
- The error metric filter expects Fluent Bit's JSON format with the fields `log` and
  `kubernetes.namespace_name`. If `ApplicationErrorCount` stays empty while errors are visible in
  the log group, open one log event and adjust the field names in the filter pattern.
- Add-on version 8 and later also enable Application Signals and an OTLP endpoint by default.
  Neither produces data, or cost, unless workloads are instrumented for them.

## Cost

Container Insights metrics and log ingestion are billed by volume. For this cluster size the
estimate is one to two US dollars per day; see [cost-estimate.md](cost-estimate.md). Removing it:
`bash scripts/cleanup.sh --monitoring`.

## Operational troubleshooting

| Symptom | Where to look |
| --- | --- |
| A pod is not Ready | `kubectl -n streamingapp describe pod <pod>` (events at the bottom), then `kubectl -n streamingapp logs <pod> --previous` |
| A service returns 5xx | Dashboard "Load balancer" widgets, then Logs Insights filtered on the pod name |
| Memory alarm | `kubectl -n streamingapp top pods`; raise `services.<name>.resources.limits.memory` |
| Node CPU alarm | `kubectl top nodes`; scale the node group (`eksctl scale nodegroup`) or reduce replicas |
| No metrics at all | Agent pods in `amazon-cloudwatch`; `kubectl -n amazon-cloudwatch logs ds/cloudwatch-agent`; Pod Identity association for `cloudwatch-agent` |

More: [troubleshooting.md](troubleshooting.md).
