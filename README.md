# StreamingApp on Amazon EKS

Graded Project: **Orchestration and Scaling** (Hero Vired, DevOps track).

This repository takes the [StreamingApp](https://github.com/UnpredictablePrashant/StreamingApp) MERN
application, containerizes its five services, ships the images through a Jenkins pipeline to
Amazon ECR (and Docker Hub), and deploys them to Amazon EKS with a Helm chart, an Application Load
Balancer Ingress, persistent MongoDB storage, CloudWatch monitoring and logging, and optional
ChatOps notifications.

> **New here? Open [START-HERE.md](START-HERE.md).** It walks through every manual step in order.

## Current status

| Area | Status |
| --- | --- |
| Application changes, Dockerfiles, Helm chart, manifests, scripts, Jenkinsfile, documentation | Written and committed |
| Local validation (Docker Compose gateway stack, kind cluster, linters) | Executed, results in [docs/test-results.md](docs/test-results.md) |
| Amazon ECR: five repositories | **Done**: `1.0.0` from the workstation, `1.0.10`/`1.0.12`/`1.0.13` from Jenkins |
| Amazon S3 media bucket | **Done**: private, encrypted, written by the pods through EKS Pod Identity |
| Amazon EKS + ALB Ingress (Kubernetes 1.36, 3 nodes) | **Done**: 12 pods Running, `helm test` Succeeded, smoke test 18 of 18 through the ALB |
| Scaling, rolling update, rollback, self-healing on EKS | **Done**: 0 of 995 probe requests failed |
| Jenkins on EC2 | **Done**: build #12 started by a GitHub push; build #13 deployed `1.0.13` to EKS |
| CloudWatch metrics, logs, alarms | **Done**: 22 alarms OK; error metric verified |
| Docker Hub images | **Not executed** (needs the Docker Hub account) |
| ChatOps (optional bonus) | **Not deployed** |

Tested on 2026-12-11 (UTC). Evidence: [docs/evidence/](docs/evidence/README.md).

Nothing in this repository claims a result that was not actually produced. Every test in
[docs/test-results.md](docs/test-results.md) is marked Pass, Fail, Not Executed or Blocked.

## Contents

1. [Objectives](#objectives)
2. [Technology stack](#technology-stack)
3. [Architecture](#architecture)
4. [Services](#services)
5. [Repository layout](#repository-layout)
6. [Prerequisites](#prerequisites)
7. [Configuration](#configuration)
8. [Run locally](#run-locally)
9. [AWS setup](#aws-setup)
10. [Images: build and publish](#images-build-and-publish)
11. [Jenkins pipeline](#jenkins-pipeline)
12. [Deploy to EKS with Helm](#deploy-to-eks-with-helm)
13. [Reach the application](#reach-the-application)
14. [Scaling and rolling updates](#scaling-and-rolling-updates)
15. [Monitoring and logging](#monitoring-and-logging)
16. [Testing](#testing)
17. [Security](#security)
18. [Known limitations](#known-limitations)
19. [Troubleshooting](#troubleshooting)
20. [Cleanup](#cleanup)
21. [What I would change for production](#what-i-would-change-for-production)
22. [Conclusion](#conclusion)
23. [Credits and license](#credits-and-license)

## Objectives

- Containerize a multi-service application and version its images (`1.0.x`).
- Publish the images to a dedicated Amazon ECR repository per component, and to Docker Hub.
- Build and publish automatically from Jenkins on every commit.
- Run the stack on Amazon EKS from a single Helm chart, behind one external entry point.
- Scale and update without downtime, and measure that instead of assuming it.
- Collect metrics and logs centrally in CloudWatch and raise alarms.
- Document the system so that someone else can reproduce it.

## Technology stack

| Layer | Technology |
| --- | --- |
| Application | Node.js 24 (Express, Socket.IO), React 18 served by Nginx 1.30, MongoDB 7.0, Redis 8.4 |
| Containers | Docker, Docker Compose |
| Registries | Amazon ECR (primary), Docker Hub |
| CI/CD | Jenkins LTS (declarative pipeline, GitHub webhook) |
| Orchestration | Amazon EKS (Kubernetes 1.36), eksctl, Helm 3 |
| Ingress | AWS Load Balancer Controller 3.7.1 (Application Load Balancer) |
| Storage | Amazon EBS gp3 through the EBS CSI driver (MongoDB), Amazon S3 (media) |
| Identity | EKS Pod Identity for pods, EC2 instance role for Jenkins |
| Observability | Amazon CloudWatch Observability add-on (Container Insights, Fluent Bit), alarms, dashboard |
| Notifications | Amazon SNS, AWS Lambda, Slack or Telegram (optional) |

## Architecture

### System

```mermaid
flowchart LR
  user([Browser]) -->|HTTP| alb["Application Load Balancer<br/>(created from the Ingress)"]

  subgraph eks["Amazon EKS - namespace streamingapp"]
    fe["frontend x2<br/>Nginx + React :80"]
    auth["auth x2 :3001"]
    stream["streaming x2 :3002"]
    admin["admin x2 :3003"]
    chat["chat x2 :3004"]
    mongo[("MongoDB StatefulSet<br/>gp3 EBS volume")]
    redis[("Redis<br/>Socket.IO pub/sub")]
  end

  alb -->|"/"| fe
  alb -->|"/api/auth"| auth
  alb -->|"/api/streaming"| stream
  alb -->|"/api/admin"| admin
  alb -->|"/api/chat and /socket.io"| chat

  auth --> mongo
  stream --> mongo
  admin --> mongo
  chat --> mongo
  chat <--> redis

  admin -->|upload| s3[("Amazon S3<br/>private bucket")]
  stream -->|range read| s3

  eks -. "metrics and logs" .-> cw["CloudWatch<br/>Container Insights, Logs, Alarms"]
  cw --> sns["SNS topics"]
  sns --> notify["Lambda -> Slack / Telegram"]
```

### CI/CD pipeline

```mermaid
flowchart LR
  push["git push"] --> gh["GitHub"]
  gh -->|webhook| j["Jenkins on EC2"]
  j --> c1["Checkout"] --> c2["Validate environment"] --> c3["Code checks"]
  c3 --> c4["Build 5 images"] --> c5["Validate images<br/>+ stack smoke test"]
  c5 --> c6["ECR login"] --> c7["Tag"] --> c8["Push to ECR"]
  c8 --> c9["Push to Docker Hub<br/>(optional)"] --> c10["Helm lint, template,<br/>schema validation"]
  c10 --> c11["Deploy to EKS<br/>(on request)"] --> c12["Verify rollout<br/>+ smoke test"]
  c12 --> c13["SNS notification<br/>success / failure"]
```

### Kubernetes objects

```mermaid
flowchart TB
  ing["Ingress streamingapp (class alb)"]
  ing --> fsvc["Service frontend-svc :80"] --> fdep["Deployment frontend"]
  ing --> asvc["Service auth-svc :3001"] --> adep["Deployment auth"]
  ing --> ssvc["Service streaming-svc :3002"] --> sdep["Deployment streaming"]
  ing --> msvc["Service admin-svc :3003"] --> mdep["Deployment admin"]
  ing --> csvc["Service chat-svc :3004"] --> cdep["Deployment chat"]

  cm["ConfigMap streamingapp-config"] -. envFrom .-> adep & sdep & mdep & cdep
  sec["Secret streamingapp-secrets"] -. envFrom .-> adep & sdep & mdep & cdep
  sa["ServiceAccount streamingapp<br/>(Pod Identity -> S3 role)"] -. used by .-> sdep & mdep

  adep & sdep & mdep & cdep --> mongosvc["Service mongo (headless)"] --> sts["StatefulSet mongo"] --> pvc["PVC data-mongo-0 (gp3)"]
  cdep --> rsvc["Service redis"] --> rdep["Deployment redis"]
  pdb["PodDisruptionBudgets"] -. protect .-> adep & sdep & mdep & cdep & fdep
```

More detail and the reasoning behind each choice: [docs/architecture.md](docs/architecture.md).

## Services

| Service | Port | Purpose | Health endpoint | Public path |
| --- | ---: | --- | --- | --- |
| `authService` | 3001 | Registration, login, JWT issuance | `/health` | `/api/auth` |
| `streamingService` | 3002 | Catalogue, S3 playback (HTTP range), thumbnails | `/api/health` | `/api/streaming` |
| `adminService` | 3003 | Upload and catalogue management (admin role) | `/api/health` | `/api/admin` |
| `chatService` | 3004 | Live chat (Socket.IO over WebSocket) and history | `/api/health` | `/api/chat`, `/socket.io` |
| `frontend` | 80 | React single-page app served by Nginx | `/healthz` | `/` |
| MongoDB | 27017 | Shared database | n/a | internal only |
| Redis | 6379 | Shares chat rooms between chat replicas | n/a | internal only |

All four backends verify the same JWT (`JWT_SECRET`), so a token issued by `authService` is
accepted by the others.

## Repository layout

```
StreamingApp/
├── backend/                      four Node.js services (authService, streamingService, adminService, chatService)
├── frontend/                     React app, Dockerfile, nginx.conf
├── Jenkinsfile                   CI/CD pipeline
├── docker-compose.yml            local development (one port per service)
├── docker-compose.gateway.yml    local "Kubernetes-like" stack behind one entry point
├── config/project.env.example    settings used by every script (no secrets)
├── helm/streamingapp/            Helm chart + values for EKS, ECR, Docker Hub, local, HPA, TLS
├── kubernetes/                   plain manifests, generated from the chart
├── infrastructure/
│   ├── ecr/  s3/  iam/           registries, bucket, IAM policy documents
│   ├── eks/                      eksctl cluster definition, add-ons, storage class
│   ├── cloudwatch/               monitoring setup, dashboard
│   ├── chatops/                  SNS + Lambda (CloudFormation)
│   ├── jenkins/                  Jenkins on EC2
│   └── local/                    gateway config for the local stack
├── scripts/                      build, push, deploy, test, scale, evidence, cleanup
├── docs/                         architecture, guides, test results, traceability, cost, evidence
├── START-HERE.md                 step-by-step guide for the manual work
└── README.md
```

## Prerequisites

| Tool | Used for | Version used here |
| --- | --- | --- |
| Git, Git Bash (Windows) or any Bash shell | cloning, running the scripts | Git 2.53 |
| Docker Desktop or Docker Engine | building and testing images | 29.x |
| AWS CLI v2 | all AWS operations | 2.35 |
| kubectl | talking to the cluster | 1.36 |
| Helm 3 | installing the chart | 3.22 |
| eksctl | creating the EKS cluster | 0.234 |
| Node.js (optional) | chat smoke test | 24 |
| An AWS account, a Docker Hub account, a GitHub account | | |

The scripts are Bash. On Windows run them from **Git Bash** in the repository root, for example
`bash scripts/deploy.sh`. [START-HERE.md](START-HERE.md) explains the tool installation.

## Configuration

### Project settings

```bash
cp config/project.env.example config/project.env    # git-ignored
```

| Variable | Default | Meaning |
| --- | --- | --- |
| `AWS_REGION` | `ap-south-1` | Region for ECR, EKS, S3, CloudWatch |
| `AWS_ACCOUNT_ID` | detected | Taken from the active AWS credentials when empty |
| `CLUSTER_NAME` | `streamingapp-eks` | EKS cluster name |
| `NAMESPACE` / `HELM_RELEASE` | `streamingapp` | Kubernetes namespace and Helm release |
| `K8S_VERSION` | `1.36` | EKS version |
| `NODE_INSTANCE_TYPE`, `NODE_COUNT`, `NODE_MIN`, `NODE_MAX` | `t3.medium`, 3, 2, 4 | Worker nodes |
| `IMAGE_TAG` | `1.0.0` | Image version |
| `IMAGE_SOURCE` | `ecr` | Registry the cluster pulls from: `ecr` or `dockerhub` |
| `DOCKERHUB_USER` | empty | Docker Hub user for the public images |
| `S3_BUCKET` | `streamingapp-media-<account>-<region>` | Media bucket |
| `ALERT_EMAIL` | empty | Receives CloudWatch alarm e-mails |

The file holds no credentials. AWS access comes from `aws login` / `aws configure` on a laptop and
from IAM roles on EC2 and EKS.

### Application environment

| Variable | Used by | Where it comes from on Kubernetes |
| --- | --- | --- |
| `PORT` | backends | ConfigMap key `<SERVICE>_PORT` |
| `MONGO_URI` | backends | Built in the pod from ConfigMap (`MONGO_HOST`, `MONGO_PORT`, `MONGO_DB`) and Secret (`MONGO_ROOT_USERNAME`, `MONGO_ROOT_PASSWORD`) |
| `JWT_SECRET` | backends | Secret |
| `JWT_EXPIRES_IN` | auth | ConfigMap |
| `CLIENT_URLS` | backends | ConfigMap; the public origin allowed by CORS |
| `AWS_REGION`, `AWS_S3_BUCKET` | streaming, admin | ConfigMap |
| AWS credentials | streaming, admin | EKS Pod Identity (no keys). `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` in the Secret are supported for clusters without pod roles |
| `STREAMING_PUBLIC_URL` | streaming | Deployment env, `/` for same-origin thumbnail URLs |
| `AWS_CDN_URL` | admin | Deployment env, `/api/streaming/thumbnails` |
| `REDIS_URL` | chat | Deployment env, `redis://redis:6379` |
| `REACT_APP_*` | frontend | Build arguments; default to same-origin paths (`/api/auth`, `/api`, ...) |

## Run locally

Two Compose files are provided.

**Development, one port per service** (unchanged upstream behaviour):

```bash
cp .env.example .env
docker compose up --build        # frontend on http://localhost:3000
```

**The same images that go to Kubernetes, behind one entry point.** An Nginx gateway applies the
Ingress routes, MongoDB runs with authentication and chat runs with two replicas and Redis:

```bash
bash scripts/build-images.sh                       # builds streaming-*:1.0.0
docker compose -f docker-compose.gateway.yml up -d
bash scripts/smoke-test.sh http://localhost:8080
docker compose -f docker-compose.gateway.yml down -v
```

`bash scripts/test-images.sh` runs the whole sequence (image checks, stack, smoke test, teardown).
S3 is not available locally, so upload and playback are skipped unless you provide a bucket and keys.

## AWS setup

| Step | Command | Creates |
| --- | --- | --- |
| Log in | `aws login` (or `aws configure`), then `aws sts get-caller-identity` | nothing |
| ECR | `bash infrastructure/ecr/create-repos.sh` | five private repositories, scan on push, lifecycle policy |
| S3 | `bash infrastructure/s3/create-bucket.sh` | private, encrypted bucket |
| EKS | `bash infrastructure/eks/create-cluster.sh --plan`, then without `--plan` | VPC, cluster, managed node group, add-ons |
| Add-ons | `bash infrastructure/eks/install-addons.sh` | AWS Load Balancer Controller, pod role for S3, gp3 StorageClass, namespace |
| Monitoring | `bash infrastructure/cloudwatch/setup-monitoring.sh` | CloudWatch add-on, log retention, alarms, dashboard |
| Jenkins | `bash infrastructure/jenkins/launch-ec2.sh` | EC2 instance with Jenkins and an instance role |
| ChatOps (optional) | `bash infrastructure/chatops/setup-chatops.sh --slack` | two SNS topics, Lambda |

Region `ap-south-1` (Mumbai) is the default: it is the closest region for this project and the one
the application's own Compose file defaults to. All scripts are idempotent and none of them stores
or prints credentials. IAM details: [docs/deployment-guide.md](docs/deployment-guide.md#iam).

**These commands create billable resources.** Read [docs/cost-estimate.md](docs/cost-estimate.md)
first; the scripts that cost money ask for confirmation.

## Images: build and publish

```bash
bash scripts/build-images.sh                 # all five, tag 1.0.0
bash scripts/test-images.sh                  # validate before publishing
bash scripts/push-ecr.sh                     # Amazon ECR
docker login -u <dockerhub-user>             # once, with an access token
bash scripts/push-dockerhub.sh               # Docker Hub
```

Build contexts follow the assignment guide: `authService` and `frontend` build from their own
folder, the other three from `backend/` with `-f backend/<service>/Dockerfile`.

### Amazon ECR references

```
<account-id>.dkr.ecr.ap-south-1.amazonaws.com/streaming-auth:1.0.13
<account-id>.dkr.ecr.ap-south-1.amazonaws.com/streaming-stream:1.0.13
<account-id>.dkr.ecr.ap-south-1.amazonaws.com/streaming-admin:1.0.13
<account-id>.dkr.ecr.ap-south-1.amazonaws.com/streaming-chat:1.0.13
<account-id>.dkr.ecr.ap-south-1.amazonaws.com/streaming-frontend:1.0.13
```

`1.0.13` is the version running on EKS (built and deployed by Jenkins build #13). Every repository
also holds `1.0.0` (first push from the workstation), `1.0.10` and `1.0.12`. The account ID is
masked here; `aws ecr describe-repositories` prints the full URIs.

### Docker Hub images

> Not published yet. After `scripts/push-dockerhub.sh` succeeds, replace `DOCKERHUB_USER` below
> with the real user name (the script prints the five links).

| Component | Image | Link |
| --- | --- | --- |
| auth | `DOCKERHUB_USER/streaming-auth:1.0.0` | `https://hub.docker.com/r/DOCKERHUB_USER/streaming-auth/tags` |
| streaming | `DOCKERHUB_USER/streaming-stream:1.0.0` | `https://hub.docker.com/r/DOCKERHUB_USER/streaming-stream/tags` |
| admin | `DOCKERHUB_USER/streaming-admin:1.0.0` | `https://hub.docker.com/r/DOCKERHUB_USER/streaming-admin/tags` |
| chat | `DOCKERHUB_USER/streaming-chat:1.0.0` | `https://hub.docker.com/r/DOCKERHUB_USER/streaming-chat/tags` |
| frontend | `DOCKERHUB_USER/streaming-frontend:1.0.0` | `https://hub.docker.com/r/DOCKERHUB_USER/streaming-frontend/tags` |

## Jenkins pipeline

The [Jenkinsfile](Jenkinsfile) runs these stages: Checkout, Validate environment, Code checks,
Build images, Validate images, ECR login, Tag images, Push to ECR, Push to Docker Hub (optional),
Helm lint and template, Deploy to EKS (on request), Verify deployment, and a success or failure
notification.

- Trigger: GitHub webhook (`<jenkins-url>/github-webhook/`), with SCM polling every five minutes as
  a fallback.
- Image tag: `1.0.<build number>` unless the `IMAGE_TAG` parameter is set.
- Credentials: none in the file. On the project's own EC2 Jenkins the instance role provides AWS
  access. Docker Hub uses a Jenkins "Username with password" credential.
- Two Jenkins instances are involved (the provided academic one and one installed on EC2). Both
  run this same Jenkinsfile; [docs/jenkins-setup.md](docs/jenkins-setup.md) explains the split.

## Deploy to EKS with Helm

The supported path, which fills in the account-specific values:

```bash
bash scripts/create-secrets.sh     # random JWT secret and MongoDB password, created once
bash scripts/deploy.sh             # helm upgrade --install, waits for the load balancer
```

The equivalent Helm commands, for reference:

```bash
REGISTRY=<account-id>.dkr.ecr.ap-south-1.amazonaws.com

# install
helm upgrade --install streamingapp helm/streamingapp \
  --namespace streamingapp --create-namespace \
  -f helm/streamingapp/values-eks.yaml -f helm/streamingapp/values-ecr.yaml \
  --set global.imageRegistry=$REGISTRY \
  --set config.s3Bucket=<bucket> \
  --set config.publicUrl=http://<load-balancer-dns-name> \
  --wait --timeout 10m

# upgrade one service to a new image version
helm upgrade streamingapp helm/streamingapp -n streamingapp --reuse-values \
  --set services.auth.tag=1.0.1
kubectl -n streamingapp rollout status deploy/auth

# history, rollback, uninstall
helm history streamingapp -n streamingapp
helm rollback streamingapp -n streamingapp
helm uninstall streamingapp -n streamingapp
```

To pull from Docker Hub instead, use `-f helm/streamingapp/values-dockerhub.yaml` and
`--set global.imageRegistry=docker.io/<dockerhub-user>` (or `IMAGE_SOURCE=dockerhub` in
`config/project.env`).

On a local cluster the chart also installs with no extra values:
`helm install streamingapp ./helm/streamingapp -n streamingapp --create-namespace`
(it then generates its own Secret).

## Reach the application

```bash
kubectl -n streamingapp get ingress streamingapp
```

Open `http://<ADDRESS>/` where `ADDRESS` is the load balancer DNS name. New load balancers need
two to three minutes before they answer.

| Path | Service | Port |
| --- | --- | ---: |
| `/` | `frontend-svc` | 80 |
| `/api/auth` | `auth-svc` | 3001 |
| `/api/streaming` | `streaming-svc` | 3002 |
| `/api/admin` | `admin-svc` | 3003 |
| `/api/chat`, `/socket.io` | `chat-svc` | 3004 |

Without a domain name the application is served over plain HTTP on the load balancer name. With a
domain, HTTPS is a values file away: [docs/deployment-guide.md](docs/deployment-guide.md#tls).

To use the admin dashboard, register an account in the app and promote it:

```bash
bash scripts/make-admin.sh you@example.com     # then log out and log in again
```

## Scaling and rolling updates

```bash
# publish a second version of the auth image
bash scripts/build-images.sh --tag 1.0.1 --service auth
bash scripts/push-ecr.sh     --tag 1.0.1 --service auth

# scale streaming to 4, roll auth to 1.0.1, delete a pod, restart MongoDB - with availability measured
bash scripts/scale-test.sh --mongo
```

`scale-test.sh` runs the assignment's commands (`kubectl scale deploy/streaming --replicas=4`,
`helm upgrade ... --set services.auth.tag=1.0.1`, `kubectl rollout status deploy/auth`,
`kubectl delete pod ...`) while a probe requests every service through the public entry point. The
report lists requests and failures per phase and service.

Every Deployment uses `maxUnavailable: 0` and `maxSurge: 1`, a readiness probe, a `preStop` delay
and (on EKS) ALB pod readiness gates. Optional autoscaling: `bash scripts/deploy.sh --hpa`. Keep it
off during the manual scaling demonstration, because an autoscaler immediately overrides
`kubectl scale`.

## Monitoring and logging

`bash infrastructure/cloudwatch/setup-monitoring.sh` installs the Amazon CloudWatch Observability
add-on and configures:

- **Metrics**: Container Insights for cluster, nodes, pods and containers (CPU, memory, restarts).
- **Logs**: every container's stdout/stderr in `/aws/containerinsights/<cluster>/application`,
  retained for 7 days.
- **Alarms**: node CPU, memory and disk, failed nodes, no running pods per service, container
  restarts, memory near the limit, application error lines, load balancer 5xx.
- **Dashboard**: `streamingapp-overview`.

How to read them and how to verify the setup: [docs/monitoring.md](docs/monitoring.md).

## Testing

| What | Command |
| --- | --- |
| Static checks | `bash scripts/ci-checks.sh` |
| Image and stack test | `bash scripts/test-images.sh` |
| Chart validation | `bash scripts/validate-chart.sh` |
| In-cluster health | `helm test streamingapp -n streamingapp` |
| End-to-end smoke test | `bash scripts/smoke-test.sh` |
| Scaling, update, self-healing | `bash scripts/scale-test.sh --mongo` |

Summary of the results recorded so far (details and the full 24-test plan in
[docs/test-results.md](docs/test-results.md)):

| Scope | Result |
| --- | --- |
| Five images build (workstation and Jenkins on EC2) | Pass |
| Static checks, chart lint, schema validation for six value combinations | Pass |
| Images published to Amazon ECR | Pass |
| Jenkins: webhook-triggered build, deploy build to EKS | Pass (builds #12, #13; #11 failed, cause fixed) |
| EKS: 12 pods Running and Ready, `helm test` | Pass |
| Smoke test through the ALB (routes, WebSocket, CORS, register, login, JWT, upload to S3, catalogue, playback, chat across replicas) | 18 pass, 0 fail |
| Scale to 4, rolling update, Helm rollback, self-healing on EKS | Pass, 0 of 995 probe requests failed |
| MongoDB data after a pod restart (EBS gp3) | Pass |
| CloudWatch metrics, application logs, alarms, error metric | Pass |
| Docker Hub, ChatOps | Not executed |

## Security

- No credentials in the repository, the images, the Jenkinsfile or the Helm values. `ci-checks.sh`
  scans tracked files for access keys, private keys and webhook URLs on every build.
- Pods get S3 access from an IAM role through EKS Pod Identity, limited to the one bucket.
- The S3 bucket blocks all public access; media is served through the application.
- The Kubernetes Secret is created by a script with random values, outside Helm and outside git.
- MongoDB requires authentication and is reachable only inside the cluster; connection strings are
  masked in the logs.
- Backend containers run as a non-root user with all capabilities dropped.
- Jenkins on EC2 has no SSH port, uses an instance role with a narrow policy, and may deploy to one
  namespace only.
- Upstream shipped an SMTP user name and password in `authService`; they are now read from the
  environment. The old values remain in the upstream git history and should be treated as leaked.

## Known limitations

- **HTTP only** until a domain and certificate are added.
- **MongoDB is a single replica.** Restarting it causes a short API outage (measured on EKS: 2 of
  9 streaming requests timed out during the restart).
- **Redis is a single instance without persistence.** It only carries live chat fan-out.
- **Chat reconnects.** When a chat pod is replaced, the browser reconnects but the page does not
  rejoin its room by itself (application behaviour, found by reading the code, not changed here).
  Reopening the chat panel restores it.
- **Forgot password** cannot be completed: the application has no working e-mail delivery, and in
  production mode it does not log the reset code.
- **Disallowed CORS origins receive HTTP 500** rather than 403 (application behaviour).
- **The frontend container starts as root** to bind port 80 (official Nginx image), with a reduced
  capability set.
- **Smoke-test users stay in the database**; the application has no delete-user endpoint.
- **Not executed**: Docker Hub publishing (needs the account), the optional ChatOps integration,
  the run on the academic Jenkins.
- Helm 3.22 was used. Helm 4 was not tested.

## Troubleshooting

Common failures and fixes (image pull errors, pods not Ready, load balancer not created, CORS
errors, upload failures, chat not connecting, Jenkins problems): [docs/troubleshooting.md](docs/troubleshooting.md).

## Cleanup

```bash
bash scripts/cleanup.sh            # lists what exists, deletes nothing
bash scripts/cleanup.sh --all      # removes everything after a typed confirmation
```

Remove the application before the cluster, otherwise the load balancer is orphaned and keeps
costing money; the script enforces that order. Keep the environment until the submission has been
evaluated if the assessor may want to see it running. See [docs/cost-estimate.md](docs/cost-estimate.md).

## What I would change for production

For a real production cluster I would separate environments into their own namespaces (or
clusters) with ResourceQuotas, NetworkPolicies and namespace-scoped RBAC, and keep worker nodes in
private subnets behind NAT gateways. I would serve the site over HTTPS only, with an ACM
certificate on the load balancer, HTTP redirected to 443, a custom domain in Route 53 and AWS WAF
in front. Horizontal Pod Autoscalers would be on for every stateless service, together with a
node autoscaler such as Karpenter, and resource requests would be tuned from observed usage.
MongoDB and Redis would move to managed, multi-AZ services (MongoDB Atlas or Amazon DocumentDB,
ElastiCache) with backups and point-in-time recovery. Secrets would come from AWS Secrets Manager
through the External Secrets Operator with rotation. Deployments would go through GitOps (Argo CD)
with image signing and vulnerability gates in the pipeline, and observability would add
distributed tracing, SLO-based alerting and longer log retention with archiving.

## Conclusion

The project delivers a reproducible path from source code to a running, monitored deployment:
Dockerfiles for five services, a Jenkins pipeline that builds, tests and publishes them, a Helm
chart that installs the whole stack with one command, and scripts that provision and remove the
AWS side. It has been run on AWS: the stack serves traffic through an Application Load Balancer on
Amazon EKS, Jenkins builds on every push and deploys on request, scaling and rolling updates were
measured with zero failed requests, and CloudWatch collects metrics, logs and alarms. Publishing
to Docker Hub and the optional ChatOps integration are the remaining items
([docs/test-results.md](docs/test-results.md)).

## Credits and license

The application is the work of the StreamingApp authors:
[UnpredictablePrashant/StreamingApp](https://github.com/UnpredictablePrashant/StreamingApp),
MIT License (see [LICENSE](LICENSE)). This fork adds the deployment tooling and documentation and
makes the small application changes listed in [docs/architecture.md](docs/architecture.md#changes-to-the-application).
