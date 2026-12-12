# StreamingApp on Amazon EKS

1. Project Overview

This fork deploys the [StreamingApp](https://github.com/UnpredictablePrashant/StreamingApp) MERN
application (four Node.js services and a React frontend) to Amazon EKS:

- Dockerfiles for all five services, images in Amazon ECR (one repository per service)
- Jenkins on EC2 builds and pushes images on configured GitHub push triggers, and deploys on request
- One Helm chart installs the whole stack behind an Application Load Balancer (ALB) Ingress
- MongoDB on a persistent EBS volume, media in a private S3 bucket
- CloudWatch Container Insights for metrics, logs and alarms

Tested on AWS `ap-south-1`

Application URL used in testing: http://k8s-streamin-streamin-ec1ff2e0b5-1706534793.ap-south-1.elb.amazonaws.com.
The address may change if the Ingress is recreated; current availability has not been verified.

2. Architecture

```mermaid
flowchart LR
  user([Browser]) --> alb["Application Load Balancer<br/>(Ingress)"]
  subgraph eks["Amazon EKS - namespace streamingapp"]
    fe["frontend x2"]
    auth["auth x2"]
    stream["streaming x2"]
    admin["admin x2"]
    chat["chat x2"]
    mongo[("MongoDB<br/>StatefulSet + EBS gp3")]
    redis[("Redis")]
  end
  alb -->|"/"| fe
  alb -->|"/api/auth"| auth
  alb -->|"/api/streaming"| stream
  alb -->|"/api/admin"| admin
  alb -->|"/api/chat, /socket.io"| chat
  auth & stream & admin & chat --> mongo
  chat <--> redis
  admin -->|upload| s3[("S3 bucket")]
  stream -->|playback| s3
  eks -.->|metrics, logs| cw["CloudWatch"]
```

CI/CD flow: `git push` → GitHub webhook → Jenkins on EC2 → build and test 5 images → push to ECR →
Helm lint → (optional) `helm upgrade` on EKS → rollout check and smoke test.

3. Application Services

| Service | Port | Purpose | Ingress path |
| --- | ---: | --- | --- |
| authService | 3001 | Register, login, JWT | `/api/auth` |
| streamingService | 3002 | Catalogue, video playback from S3 | `/api/streaming` |
| adminService | 3003 | Video upload and management (admin only) | `/api/admin` |
| chatService | 3004 | Live chat (Socket.IO) | `/api/chat`, `/socket.io` |
| frontend | 80 | React app served by Nginx | `/` |
| MongoDB 7.0 | 27017 | Shared database (StatefulSet, 5 GiB PVC) | internal |
| Redis 8.4 | 6379 | Shares chat messages between the two chat replicas | internal |

Changes to the original application (kept small, the app was not rewritten):

- `authService` also serves its routes under `/api/auth` so the Ingress needs no path rewrites.
- `chatService` uses an optional Redis adapter (`REDIS_URL`) so chat works with two replicas.
- `streamingService` builds same-origin thumbnail URLs when `STREAMING_PUBLIC_URL=/`.
- MongoDB connection strings are masked in logs; the SMTP login moved from source code to environment variables.
- Dockerfiles: Node 24, `npm ci`, non-root user, `tini`; frontend gets `nginx.conf` with SPA fallback and `/healthz`.

4. Docker and Image Registries

| Component | Dockerfile | Build context | Image |
| --- | --- | --- | --- |
| auth | `backend/authService/Dockerfile` | `backend/authService` | `streaming-auth` |
| streaming | `backend/streamingService/Dockerfile` | `backend` | `streaming-stream` |
| admin | `backend/adminService/Dockerfile` | `backend` | `streaming-admin` |
| chat | `backend/chatService/Dockerfile` | `backend` | `streaming-chat` |
| frontend | `frontend/Dockerfile` (multi-stage Node → Nginx) | `frontend` | `streaming-frontend` |

```bash
bash infrastructure/ecr/create-repos.sh   # five private ECR repositories, scan on push
bash scripts/build-images.sh              # build all five (tag 1.0.0)
bash scripts/test-images.sh               # image checks + local stack smoke test
bash scripts/push-ecr.sh                  # login, tag, push, verify
```

**Amazon ECR** (`<account-id>.dkr.ecr.ap-south-1.amazonaws.com/streaming-*`): tags `1.0.0`
(workstation), `1.0.10`, `1.0.12`, `1.0.13` (Jenkins) in all five repositories. `1.0.13` runs on EKS.

**Docker Hub: pending.** Not published yet. To complete it:

```bash
docker login -u <dockerhub-user>               # access token as password
DOCKERHUB_USER=<dockerhub-user> bash scripts/push-dockerhub.sh
```

Then add the five links here (`https://hub.docker.com/r/<dockerhub-user>/streaming-<service>/tags`).

5. Jenkins Pipeline

[Jenkinsfile](Jenkinsfile) stages: Checkout → Validate environment → Code checks → Build images →
Validate images → ECR login → Tag images → Push to ECR → Push to Docker Hub (optional) →
Helm lint and template → Deploy to EKS (optional) → Verify deployment.

- Jenkins 2.580.3 on an EC2 `t3.medium` (`infrastructure/jenkins/launch-ec2.sh`, `configure-jenkins.sh`).
- Trigger: GitHub webhook (`http://<jenkins>:8080/github-webhook/`), with SCM polling as a fallback.
- AWS access through the EC2 instance role; no keys are stored in Jenkins or in the repository.
- Image tag: `1.0.<build number>`. Deployment only runs when `DEPLOY_TO_EKS` is ticked.

| Build | Trigger | Result |
| --- | --- | --- |
| #10 | manual | SUCCESS, images `1.0.10` pushed to ECR |
| #11 | manual, deploy | FAILURE in Validate images (local gateway chat test); fixed in commit `78e85a7` |
| #12 | **GitHub push** | SUCCESS, images `1.0.12` pushed to ECR |
| #13 | manual, `DEPLOY_TO_EKS=true` | SUCCESS, EKS rolled out to `1.0.13` |

Academic Jenkins: a login issue was reported; a pipeline run there remains unverified.

6. EKS and Helm Deployment

Cluster `streamingapp-eks`: Kubernetes 1.36, 3 × `t3.medium`, created with eksctl. Add-ons: VPC CNI,
CoreDNS, kube-proxy, Pod Identity agent, EBS CSI driver, metrics-server, CloudWatch Observability,
AWS Load Balancer Controller 3.7.1.

```bash
cp config/project.env.example config/project.env    # project settings, no secrets
bash infrastructure/s3/create-bucket.sh             # private, encrypted media bucket
bash infrastructure/eks/create-cluster.sh           # eksctl cluster (15-20 min)
bash infrastructure/eks/install-addons.sh           # ALB controller, S3 pod role, gp3 StorageClass
bash scripts/create-secrets.sh                      # random JWT secret and MongoDB password
bash scripts/deploy.sh                              # helm upgrade --install, waits for the ALB
```

The core Helm command in `deploy.sh` (it also sets the region and image tag, then upgrades once more with
the ALB address as the allowed CORS origin):

```bash
helm upgrade --install streamingapp helm/streamingapp -n streamingapp --create-namespace \
  -f helm/streamingapp/values-eks.yaml -f helm/streamingapp/values-ecr.yaml \
  --set global.imageRegistry=<account-id>.dkr.ecr.ap-south-1.amazonaws.com \
  --set config.s3Bucket=<bucket> --set config.publicUrl=http://<alb-dns-name> --wait --timeout 10m
```

Check the deployment and open the app:

```bash
kubectl get pods,svc,ingress -A
helm test streamingapp -n streamingapp
kubectl -n streamingapp get ingress streamingapp    # ADDRESS = application URL (http://)
bash scripts/make-admin.sh you@example.com          # promote a registered user to admin
```

The chart is in [helm/streamingapp](helm/streamingapp). Plain manifests generated from it are in
[kubernetes/](kubernetes/README.md). Pods get S3 access through EKS Pod Identity, so no AWS keys are
stored in the Secret. Full setup instructions: [deployment guide](docs/deployment-guide.md).

7. Scaling and Rolling Updates

Every Deployment uses `maxUnavailable: 0`, `maxSurge: 1`, readiness probes, a `preStop` delay and ALB
readiness gates, so pods are only replaced once the new pod receives traffic.

```bash
kubectl -n streamingapp scale deploy/streaming --replicas=4
helm upgrade streamingapp helm/streamingapp -n streamingapp --reuse-values --set services.auth.tag=1.0.12
kubectl -n streamingapp rollout status deploy/auth
helm rollback streamingapp -n streamingapp
kubectl -n streamingapp delete pod <streaming-pod>   # self-healing
```

`bash scripts/scale-test.sh --rollback --mongo` runs these steps while probing every service through the ALB:

| Step | Result |
| --- | --- |
| Scale streaming 2 → 4 | 4/4 Ready, 0 failed requests |
| Rolling update auth `1.0.13` → `1.0.12` | rollout complete, 0 failed |
| Helm rollback | auth back on `1.0.13` (revision 5) |
| Delete a streaming pod | replacement Ready after 18 s, 0 failed |
| Restart MongoDB | data kept on EBS; 2 of 9 streaming requests failed during the restart (single instance) |
| **Total during scale, update, rollback, self-heal** | **0 of 995 requests failed** |

8. CloudWatch Monitoring and Logging

`bash infrastructure/cloudwatch/setup-monitoring.sh` installs the CloudWatch Observability add-on and creates:

- **Metrics:** Container Insights for the cluster, nodes, pods and services.
- **Logs:** all container output in `/aws/containerinsights/streamingapp-eks/application` (7-day retention).
- **Alarms (22):** node CPU, memory, disk, failed nodes, no running pods, restarts and memory per service,
  application error count, ALB 5xx. All 22 were `OK` after setup. Alarm topic: SNS `streamingapp-alarms`.
- **Dashboard:** `streamingapp-overview`.

The error metric filter was checked with three deliberate CORS errors: `ApplicationErrorCount` reported 3.

9. Testing and Results

```bash
bash scripts/ci-checks.sh        # shell/JS syntax, compose files, secret scan
bash scripts/validate-chart.sh   # helm lint + kubeconform for 6 value combinations
bash scripts/smoke-test.sh       # end-to-end checks through the Ingress
bash scripts/scale-test.sh       # scaling, rolling update, self-healing with availability
```

| Area | Result |
| --- | --- |
| Five images build (workstation and Jenkins) | Pass |
| ECR push, Jenkins webhook build, Jenkins deploy | Pass (builds #12, #13) |
| 12 pods Running and Ready, `helm test` | Pass |
| Smoke test through the ALB: routes, WebSocket, CORS, register, login, JWT, upload to S3, catalogue, playback, chat across replicas | 18 of 18 pass |
| Scaling, rolling update, rollback, self-healing | Pass, 0 of 995 requests failed |
| MongoDB data after pod restart | Pass |
| CloudWatch metrics, logs, alarms, error metric | Pass |
| Docker Hub publishing | **Not executed** |
| ChatOps (optional) | Not executed |

Details for all 24 test cases: [docs/test-results.md](docs/test-results.md). Raw command output:
[docs/evidence/text/](docs/evidence/text/) (AWS account ID masked).

10. Screenshots

Folder: [docs/evidence/screenshots/](docs/evidence/screenshots/). Browser and Jenkins images are
screenshots. Terminal images are rendered from the saved output in `docs/evidence/text/` (each one
names its source file).

| Evidence | File |
| --- | --- |
| Fork of the original repository | `github-fork.png` |
| Jenkins stage view (builds #10-#13) | `jenkins-pipeline.png` |
| Jenkins build #13 deploying to EKS | `jenkins-deploy-build.png` |
| Jenkins build #12 started by GitHub push | `jenkins-webhook-trigger.png` |
| EKS worker nodes | `eks-nodes.png` |
| `kubectl get pods,svc,ingress -A` | `kubernetes-pods.png` |
| Application namespace (deployments, PVC, PDB) | `kubernetes-namespace.png` |
| Helm release, history and test | `helm-deployment.png` |
| Smoke test through the ALB | `smoke-test.png` |
| Register and login | `application-register.png`, `application-login.png` |
| Video upload and admin list | `video-upload.png`, `video-management.png` |
| Video playback | `video-playback.png` |
| Live chat in two browser windows | `live-chat.png` |
| Scaling and rolling update with availability | `scaling-rolling-update.png` |
| CloudWatch alarms (CLI) | `cloudwatch-alarms.png` |
| AWS console: CloudWatch and EKS | `Cloud Watch.png`, `Cloud Watch Container Insights.png`, `Cloud Watch Alarms.png`, `StreamingApp on EKS.png` |
| AWS console: EC2, ECR and S3 | `EC2 Instances.png`, `EC2  Security Groups.png`, `EC2 Auto Scaling.png`, `ECR.png`, `S3.png` |
| AWS console: EKS | `EKS.png`, `EKS clusters.png`, `EKS Compute.png`, `EKS Resourses.png` |
| Jenkins | `Jenkins.png`, `Jeniks stages.png`, `Jenkins CI CD.png`, `Jenkins Console.png` |
| Docker and terminal | `Docker Images.png`, `Terminal Output.png` |
| Application | `Streaming URL.png`, `Login.png`, `Webpage_Browse.png`, `Webpage_Registration success.png`, `Admin page.png` |
| SNS subscription confirmation request | `AWS Notification - Subscription Confirmation.png` |

11. Production Improvements

Use separate namespaces for environments, enable TLS for the Ingress, and configure and test HPA
for changing traffic. The current deployment uses the `streamingapp` namespace and HTTP; HPA is optional.
