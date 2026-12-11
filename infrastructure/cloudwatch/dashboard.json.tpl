{
  "widgets": [
    {
      "type": "text", "x": 0, "y": 0, "width": 24, "height": 2,
      "properties": { "markdown": "# StreamingApp on EKS\nCluster **${CLUSTER_NAME}** - namespace **${NAMESPACE}** - metrics from Container Insights, logs from Fluent Bit (`${APP_LOG_GROUP}`)." }
    },
    {
      "type": "metric", "x": 0, "y": 2, "width": 8, "height": 6,
      "properties": {
        "title": "Nodes: CPU and memory utilization (%)", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Average", "period": 300,
        "yAxis": { "left": { "min": 0, "max": 100 } },
        "metrics": [
          [ "ContainerInsights", "node_cpu_utilization", "ClusterName", "${CLUSTER_NAME}", { "label": "CPU" } ],
          [ ".", "node_memory_utilization", ".", ".", { "label": "Memory" } ],
          [ ".", "node_filesystem_utilization", ".", ".", { "label": "Disk" } ]
        ]
      }
    },
    {
      "type": "metric", "x": 8, "y": 2, "width": 8, "height": 6,
      "properties": {
        "title": "Cluster: nodes and failed nodes", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Maximum", "period": 300,
        "metrics": [
          [ "ContainerInsights", "cluster_node_count", "ClusterName", "${CLUSTER_NAME}", { "label": "Nodes" } ],
          [ ".", "cluster_failed_node_count", ".", ".", { "label": "Failed nodes" } ]
        ]
      }
    },
    {
      "type": "metric", "x": 16, "y": 2, "width": 8, "height": 6,
      "properties": {
        "title": "Running pods per service", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Average", "period": 60,
        "metrics": [
          [ "ContainerInsights", "service_number_of_running_pods", "ClusterName", "${CLUSTER_NAME}", "Namespace", "${NAMESPACE}", "Service", "auth-svc", { "label": "auth" } ],
          [ "...", "streaming-svc", { "label": "streaming" } ],
          [ "...", "admin-svc", { "label": "admin" } ],
          [ "...", "chat-svc", { "label": "chat" } ],
          [ "...", "frontend-svc", { "label": "frontend" } ]
        ]
      }
    },
    {
      "type": "metric", "x": 0, "y": 8, "width": 8, "height": 6,
      "properties": {
        "title": "Pods: CPU utilization (% of node)", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Average", "period": 300,
        "metrics": [
          [ "ContainerInsights", "pod_cpu_utilization", "ClusterName", "${CLUSTER_NAME}", "Namespace", "${NAMESPACE}", "PodName", "auth" ],
          [ "...", "streaming" ],
          [ "...", "admin" ],
          [ "...", "chat" ],
          [ "...", "frontend" ],
          [ "...", "mongo" ]
        ]
      }
    },
    {
      "type": "metric", "x": 8, "y": 8, "width": 8, "height": 6,
      "properties": {
        "title": "Pods: memory utilization (% of node)", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Average", "period": 300,
        "metrics": [
          [ "ContainerInsights", "pod_memory_utilization", "ClusterName", "${CLUSTER_NAME}", "Namespace", "${NAMESPACE}", "PodName", "auth" ],
          [ "...", "streaming" ],
          [ "...", "admin" ],
          [ "...", "chat" ],
          [ "...", "frontend" ],
          [ "...", "mongo" ]
        ]
      }
    },
    {
      "type": "metric", "x": 16, "y": 8, "width": 8, "height": 6,
      "properties": {
        "title": "Container restarts", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Sum", "period": 300,
        "metrics": [
          [ "ContainerInsights", "pod_number_of_container_restarts", "ClusterName", "${CLUSTER_NAME}", "Namespace", "${NAMESPACE}", "PodName", "auth" ],
          [ "...", "streaming" ],
          [ "...", "admin" ],
          [ "...", "chat" ],
          [ "...", "frontend" ],
          [ "...", "mongo" ]
        ]
      }
    },
    {
      "type": "metric", "x": 0, "y": 14, "width": 8, "height": 6,
      "properties": {
        "title": "Load balancer: requests and 5xx", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Sum", "period": 60,
        "metrics": [
          [ "AWS/ApplicationELB", "RequestCount", "LoadBalancer", "${ALB_DIMENSION}", { "label": "Requests" } ],
          [ ".", "HTTPCode_Target_5XX_Count", ".", ".", { "label": "Service 5xx" } ],
          [ ".", "HTTPCode_ELB_5XX_Count", ".", ".", { "label": "Load balancer 5xx" } ]
        ]
      }
    },
    {
      "type": "metric", "x": 8, "y": 14, "width": 8, "height": 6,
      "properties": {
        "title": "Load balancer: target response time (s)", "region": "${AWS_REGION}", "view": "timeSeries", "period": 60,
        "metrics": [
          [ "AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", "${ALB_DIMENSION}", { "stat": "Average", "label": "Average" } ],
          [ "...", { "stat": "p95", "label": "p95" } ]
        ]
      }
    },
    {
      "type": "metric", "x": 16, "y": 14, "width": 8, "height": 6,
      "properties": {
        "title": "Application error lines (from logs)", "region": "${AWS_REGION}", "view": "timeSeries", "stat": "Sum", "period": 300,
        "metrics": [ [ "StreamingApp", "ApplicationErrorCount" ] ]
      }
    },
    {
      "type": "log", "x": 0, "y": 20, "width": 24, "height": 8,
      "properties": {
        "title": "Latest application log lines", "region": "${AWS_REGION}", "view": "table",
        "query": "SOURCE '${APP_LOG_GROUP}' | fields @timestamp, kubernetes.pod_name, log | filter kubernetes.namespace_name = '${NAMESPACE}' | sort @timestamp desc | limit 50"
      }
    }
  ]
}