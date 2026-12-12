# Deployment guide

Step-by-step setup of the whole project. Run every command from the repository root in a Bash shell
(Git Bash on Windows: `bash scripts/<name>.sh`). Settings come from `config/project.env`.

## 1. Tools and settings

| Tool | Version used |
| --- | --- |
| Git, Git Bash | 2.53 |
| Docker Desktop | 29.x |
| AWS CLI v2 | 2.35 |
| kubectl | 1.36 |
| Helm | 3.22 |
| eksctl | 0.234 |
| Node.js (chat test only) | 24 |

```bash
cp config/project.env.example config/project.env   # git-ignored, holds no secrets
aws login                                          # or: aws configure
aws sts get-caller-identity
aws configure set region ap-south-1
```

Scripts that create billable resources ask for confirmation (`ASSUME_YES=1` skips it).
EKS, the ALB, CloudWatch and Jenkins together cost roughly 10-11 USD per day while running.

## 2. IAM

No access keys are created or stored. Every runtime identity has its own narrow role.

| Identity | Type | Permissions | Defined in |
| --- | --- | --- | --- |
| App pods (`streamingapp` service account) | EKS Pod Identity role | Get/Put/Delete objects and List on the media bucket only | `infrastructure/iam/app-s3-policy.json.tpl` |
| AWS Load Balancer Controller | EKS Pod Identity role | Controller's published policy | `infrastructure/eks/install-addons.sh` |
| EBS CSI driver, VPC CNI | EKS Pod Identity roles | AWS managed policies | `infrastructure/eks/cluster.yaml.tpl` |
| CloudWatch agent, Fluent Bit | EKS Pod Identity role | `CloudWatchAgentServerPolicy` | `infrastructure/cloudwatch/setup-monitoring.sh` |
| Jenkins on EC2 | EC2 instance profile | Push/pull `streaming-*` ECR repos, `eks:DescribeCluster`, `sns:Publish` on `streamingapp-deploy-*`, Session Manager | `infrastructure/iam/jenkins-ci-policy.json.tpl`, `infrastructure/jenkins/launch-ec2.sh` |
| Jenkins in the cluster | EKS access entry | Edit rights in namespace `streamingapp` only | `infrastructure/eks/grant-jenkins-access.sh` |

## 3. Images: build, ECR, Docker Hub

```bash
bash infrastructure/ecr/create-repos.sh   # 5 private repos, scan on push, lifecycle policy
bash scripts/build-images.sh              # tag from IMAGE_TAG (1.0.0); --tag / --service to narrow
bash scripts/test-images.sh               # non-root, no secrets, nginx config, local stack smoke test
bash scripts/push-ecr.sh                  # login, tag, push, verify
```

Docker Hub (pending): set `DOCKERHUB_USER` in `config/project.env`, then

```bash
docker login -u <dockerhub-user>          # password = access token (Read & Write)
bash scripts/push-dockerhub.sh            # prints the five repository links
bash scripts/render-manifests.sh          # puts the user name into kubernetes/
```

Local test without AWS: `docker compose -f docker-compose.gateway.yml up -d` runs the five images
behind an Nginx gateway that mirrors the Ingress routes (`http://localhost:8080`).
`docker-compose.yml` is the original one-port-per-service setup.

## 4. S3 bucket and EKS cluster

```bash
bash infrastructure/s3/create-bucket.sh             # private, encrypted streamingapp-media-<account>-<region>
bash infrastructure/eks/create-cluster.sh --plan    # show what will be created
bash infrastructure/eks/create-cluster.sh           # 15-20 minutes
kubectl get nodes -o wide                           # 3 nodes Ready
```

The cluster: new VPC with public subnets (no NAT gateway), Kubernetes 1.36, managed node group
3 × `t3.medium`, add-ons vpc-cni, kube-proxy, coredns, eks-pod-identity-agent, aws-ebs-csi-driver,
metrics-server. Reconnect later with
`aws eks update-kubeconfig --name streamingapp-eks --region ap-south-1`.

```bash
bash infrastructure/eks/install-addons.sh           # ALB controller, S3 pod role, gp3 StorageClass, namespace
kubectl -n kube-system get deployment aws-load-balancer-controller   # 2/2
```

## 5. Deploy with Helm

```bash
bash scripts/create-secrets.sh    # JWT secret + MongoDB password; never overwrites an existing Secret
bash scripts/deploy.sh            # helm upgrade --install, wait for the ALB, set publicUrl, wait for /healthz
```

`deploy.sh` options: `--tag 1.0.7`, `--hpa`, `--tls`, `--dry-run`. With `IMAGE_SOURCE=dockerhub`
in `config/project.env` it pulls from Docker Hub instead of ECR.

Why two Helm runs: the backends only accept browser requests from the public URL (CORS), and the
ALB address is not known before the first install.

Verify:

```bash
kubectl -n streamingapp get pods,svc,ingress,pvc   # 12 pods 1/1 Running, PVC Bound
helm test streamingapp -n streamingapp             # Phase: Succeeded
bash scripts/smoke-test.sh                         # Failed checks: 0
```

Admin account and upload test:

```bash
bash scripts/make-admin.sh you@example.com          # register in the browser first, then log in again
ADMIN_EMAIL=you@example.com ADMIN_PASSWORD='...' \
SAMPLE_VIDEO=C:/path/small.mp4 SAMPLE_THUMB=C:/path/thumb.jpg bash scripts/smoke-test.sh
```

Values files in `helm/streamingapp/`: `values.yaml` (defaults), `values-eks.yaml` (ALB Ingress, gp3),
`values-ecr.yaml` / `values-dockerhub.yaml` (registry), `values-hpa.yaml` (autoscaling),
`values-local.yaml` (kind/minikube), `values-tls.example.yaml` (HTTPS with an ACM certificate).

## 6. Scaling, rolling update, rollback

```bash
kubectl -n streamingapp scale deploy/streaming --replicas=4
kubectl -n streamingapp rollout status deploy/streaming

helm upgrade streamingapp helm/streamingapp -n streamingapp --reuse-values \
  --set services.auth.tag=1.0.12 --set services.streaming.replicas=4
kubectl -n streamingapp rollout status deploy/auth
kubectl -n streamingapp rollout history deploy/auth

helm history streamingapp -n streamingapp
helm rollback streamingapp -n streamingapp

kubectl -n streamingapp delete pod <streaming-pod>
kubectl -n streamingapp get pods -w
```

`bash scripts/scale-test.sh --rollback --mongo` runs the same steps with an availability probe and
writes a report to `docs/evidence/text/`. Keep the HPA off during this test, because it overrides
`kubectl scale`.

## 7. Jenkins on EC2

```bash
bash infrastructure/jenkins/launch-ec2.sh            # t3.medium Ubuntu 24.04, instance role, port 8080, no SSH
bash infrastructure/jenkins/configure-jenkins.sh     # plugins, pipeline job, GitHub webhook (over SSM, needs gh CLI)
bash infrastructure/jenkins/configure-jenkins.sh --password
bash infrastructure/eks/grant-jenkins-access.sh      # allow deploys to namespace streamingapp
bash infrastructure/jenkins/configure-jenkins.sh --build
```

- Plugins used: Pipeline, Git, GitHub (`githubPush()`), Credentials Binding.
- Job `streamingapp`: Pipeline script from SCM, this repository, script path `Jenkinsfile`. It is
  configured for the branch that was checked out when `configure-jenkins.sh` ran
  (`feature/eks-orchestration` for the recorded builds). Check the live job's branch before pushing.
- Webhook: `http://<jenkins-public-dns>:8080/github-webhook/`, push events, `application/json`.
- GitHub plugin and Pipeline plugin are required; SCM polling runs every five minutes as a fallback.
- Recorded EC2 results: build #12 passed after a GitHub push; build #13 passed and deployed to EKS.
- Build numbers start at 10, so Jenkins tags (`1.0.<build>`) never overwrite the manual `1.0.0`.
- Docker Hub publishing needs a Jenkins "Username with password" credential `dockerhub-credentials`
  (access token as password) and the `PUSH_TO_DOCKERHUB` parameter.

| Parameter | Default | Meaning |
| --- | --- | --- |
| `IMAGE_TAG` | empty | Empty = `1.0.<build number>` |
| `RUN_STACK_TEST` | on | Run the images behind the local gateway and smoke test them |
| `PUSH_TO_ECR` | on | Publish to ECR |
| `PUSH_TO_DOCKERHUB` | off | Publish to Docker Hub |
| `DEPLOY_TO_EKS` | off | Helm upgrade on the cluster, then verify |
| `AWS_CREDENTIALS_ID` | empty | Empty = EC2 instance role |

**Academic Jenkins (shared):** a login issue was reported and a run remains unverified. When access
is available, create your own Pipeline job from SCM using this repository, `*/main`, and
`Jenkinsfile`. Do not change global settings or store AWS keys on the shared server. Without AWS
access, ECR stages are skipped and the pipeline marks the build UNSTABLE; check the actual result.

## 8. CloudWatch monitoring and logging

```bash
bash infrastructure/cloudwatch/setup-monitoring.sh   # run after the app is deployed (ALB alarms need the ALB)
```

| Data | Where |
| --- | --- |
| Cluster, node, pod, service metrics | CloudWatch > Container Insights, namespace `ContainerInsights` |
| Container logs | Log group `/aws/containerinsights/streamingapp-eks/application` (7 days) |
| ALB requests and errors | Metrics `AWS/ApplicationELB` |
| Application error count | Metric `StreamingApp/ApplicationErrorCount` (log metric filter) |
| Dashboard | CloudWatch > Dashboards > `streamingapp-overview` |

Alarms (all named `streamingapp-*`, sent to SNS topic `streamingapp-alarms`, e-mail if
`ALERT_EMAIL` is set): node CPU / memory / disk above 80 %, failed node, no running pods per
service, more than 3 restarts in 5 minutes, memory above 90 % of the limit, more than 20 error log
lines in 5 minutes, more than 10 ALB 5xx in 5 minutes.
Email notifications require confirming the SNS subscription. The saved email shows a confirmation
request, not proof that the subscription was confirmed.

Check:

```bash
kubectl -n amazon-cloudwatch get pods                 # cloudwatch-agent and fluent-bit Running
aws cloudwatch describe-alarms --alarm-name-prefix streamingapp- \
  --query 'MetricAlarms[].[AlarmName,StateValue]' --output table
MSYS_NO_PATHCONV=1 aws logs tail /aws/containerinsights/streamingapp-eks/application --since 10m
```

Logs Insights query for errors:

```
fields @timestamp, kubernetes.pod_name, log
| filter kubernetes.namespace_name = "streamingapp" and log like /(?i)error/
| sort @timestamp desc | limit 50
```

## 9. Evidence

```bash
bash scripts/collect-evidence.sh   # ECR, S3, EKS, pods, Helm, CloudWatch listings -> docs/evidence/text/
```

Account IDs are masked in the saved text output. Review screenshots for account and personal
information before sharing them.

## 10. Troubleshooting

| Symptom | Fix |
| --- | --- |
| `ImagePullBackOff` | Wrong registry or tag: `aws ecr describe-images --repository-name streaming-auth`; deploy with `scripts/deploy.sh` |
| Ingress has no ADDRESS | `kubectl -n kube-system logs deploy/aws-load-balancer-controller --tail 50`; re-run `install-addons.sh` |
| Browser times out on a new ALB | Wait 2-3 minutes |
| Login fails, API returns 500 `Not allowed by CORS` | `config.publicUrl` is not the browser address: run `scripts/deploy.sh` again |
| `CreateContainerConfigError` | Secret missing: `scripts/create-secrets.sh` |
| Mongo `Authentication failed` after recreating the Secret | Password is fixed at first init: restore the old Secret or `cleanup.sh --app` and redeploy |
| Upload `AccessDenied` | Pod Identity association missing: re-run `install-addons.sh`, then `kubectl -n streamingapp rollout restart deploy/admin deploy/streaming` |
| Admin menu missing | `scripts/make-admin.sh <email>`, then log out and in |
| Jenkins `permission denied ... docker.sock` | `sudo systemctl restart jenkins` on the instance |
| Jenkins deploy `forbidden` | `infrastructure/eks/grant-jenkins-access.sh` |
| `$'\r': command not found` | Script has Windows line endings: `git checkout -- scripts` |
| Path like `/aws/...` becomes `C:/Program Files/Git/aws/...` | `export MSYS_NO_PATHCONV=1` (the scripts do this) |

## 11. Cleanup

```bash
bash scripts/cleanup.sh           # list what exists, delete nothing
bash scripts/cleanup.sh --all     # delete everything after typing yes
```

Parts: `--app`, `--monitoring`, `--jenkins`, `--cluster`, `--registry`, `--bucket`. The application
is removed before the cluster; otherwise the ALB is orphaned and keeps costing money.
