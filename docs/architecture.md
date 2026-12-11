# Architecture

## Overview

StreamingApp is five stateless services in front of one MongoDB database, with media in Amazon S3.
On EKS every service is a Deployment with two replicas behind a ClusterIP Service. One Ingress,
implemented by an AWS Application Load Balancer, is the only way in from the internet.

Diagrams: see the [README](../README.md#architecture).

| Component | Kubernetes object | Replicas | Exposed as |
| --- | --- | ---: | --- |
| frontend | Deployment `frontend` | 2 | Service `frontend-svc:80` |
| authService | Deployment `auth` | 2 | Service `auth-svc:3001` |
| streamingService | Deployment `streaming` | 2 (4 in the scaling demo) | Service `streaming-svc:3002` |
| adminService | Deployment `admin` | 2 | Service `admin-svc:3003` |
| chatService | Deployment `chat` | 2 | Service `chat-svc:3004` |
| MongoDB | StatefulSet `mongo` + PVC `data-mongo-0` | 1 | headless Service `mongo` (`mongo.streamingapp.svc`) |
| Redis | Deployment `redis` | 1 | Service `redis:6379` |

Deployment and Service names are the ones the assignment guide uses in its commands
(`kubectl scale deploy/streaming`, `kubectl rollout status deploy/auth`, `auth-svc`, ...).

## What the repository inspection found

The design is based on the application code, not on assumptions. The points that mattered:

| Finding in the code | Consequence |
| --- | --- |
| Auth routes are mounted at `/api` (`/api/login`, `/api/register`), not `/api/auth` | Added an alias mount so `/api/auth/*` works without Ingress rewrites |
| Health endpoints differ: `/health` (auth), `/api/health` (streaming, admin, chat); the frontend had none | Probe path is a per-service value; Nginx got `/healthz` |
| The React app bakes API URLs in at build time and defaulted to `http://localhost:300x` | Build arguments now default to same-origin paths, so one image works on any host |
| Nginx had no fallback to `index.html` | Added `frontend/nginx.conf`; refreshing `/browse` no longer returns 404 |
| Chat keeps Socket.IO rooms in process memory; the client uses the WebSocket transport only | Two replicas cannot see each other's messages; added an optional Redis adapter. No sticky sessions needed |
| Every backend checks the browser `Origin` against `CLIENT_URLS`, also for same-origin POSTs | The public URL must be configured; `scripts/deploy.sh` sets it once the load balancer exists |
| Uploads go browser -> adminService (multer, temp file) -> S3; playback and thumbnails go S3 -> streamingService -> browser | The bucket can be fully private; admin pods need a writable temp directory |
| `s3Client` uses static keys only if both are set, otherwise the SDK default chain | EKS Pod Identity works without code changes |
| Backends call `process.exit(1)` when MongoDB is unreachable at start | An init container waits for MongoDB, so pods do not crash-loop during the first install |
| The three Dockerfiles that build from `backend/` ignored their `.dockerignore` (it must be in the context root) | A 15 MB sample video and any local `.env` were copied into the images; added `backend/.dockerignore` |
| `CMD ["npm","run","start"]` as PID 1, root user, Node 18 (end of life) | `tini` + `node index.js`, non-root user, Node 24 |
| `authService` contained an SMTP user and password in source | Moved to environment variables |
| No endpoint creates an admin user | `scripts/make-admin.sh` promotes an account in MongoDB |

## Changes to the application

The application was not rewritten. These are all the source changes:

| File | Change | Why |
| --- | --- | --- |
| `backend/authService/index.js` | Mount the existing user routes at `/api/auth` as well as `/api` | Path-based Ingress routing without rewrites; old paths still work |
| `backend/streamingService/util/s3.js` | `STREAMING_PUBLIC_URL=/` now yields same-origin thumbnail URLs; unset keeps the old default | Thumbnails work on any Ingress host |
| `backend/chatService/index.js`, `package.json`, `package-lock.json` | Optional Socket.IO Redis adapter when `REDIS_URL` is set | Chat across several replicas; without the variable behaviour is unchanged |
| `backend/*/db.js`, `backend/authService/util/conn.js` | Mask credentials when logging the MongoDB URI | No passwords in CloudWatch Logs |
| `backend/authService/controllers/user.controller.js` | SMTP settings from environment variables | No credentials in source or images |
| Five `Dockerfile`s | Node 24, `npm ci`, `tini`, non-root user (backends); Nginx 1.30, SPA config, same-origin build defaults (frontend) | Supported base images, reproducible installs, clean shutdown, correct routing |
| `backend/.dockerignore`, `frontend/nginx.conf` | New files | See findings above |

`docker-compose.yml` is untouched and still starts the original one-port-per-service setup.

## Request routing

One host, six path rules, evaluated from most to least specific:

| Path | Backend | Notes |
| --- | --- | --- |
| `/api/auth` | `auth-svc:3001` | `POST /api/auth/register`, `POST /api/auth/login`, `GET /api/auth/verify` |
| `/api/streaming` | `streaming-svc:3002` | Catalogue, `stream/<id>` (HTTP 206 range responses), `thumbnails/*` |
| `/api/admin` | `admin-svc:3003` | Uploads (multipart), catalogue management; admin JWT required |
| `/api/chat` | `chat-svc:3004` | Chat history (REST) |
| `/socket.io` | `chat-svc:3004` | Socket.IO WebSocket upgrade |
| `/` | `frontend-svc:80` | Static files; unknown paths fall back to `index.html` |

No path is rewritten. The browser calls same-origin URLs, so there is no cross-origin traffic and
only one origin has to be allowed in `CLIENT_URLS`.

**Ingress controller.** The guide suggests ingress-nginx as an example. That project was retired in
March 2026 and no longer receives security fixes, so the EKS deployment uses the AWS Load Balancer
Controller, which AWS maintains. The Ingress object itself is standard (`networking.k8s.io/v1`);
only the class name and annotations are AWS-specific and they live in `values-eks.yaml`. The same
chart was tested with Traefik on a local cluster.

**Load balancer settings** (`helm/streamingapp/values-eks.yaml`):

- `target-type: ip` - pods are registered directly, so the ALB follows scaling and rollouts.
- Per-service health check path (annotation on each Service, generated from `healthPath`). The ALB
  default `/` would return 404 on the API services.
- Idle timeout 300 s for WebSocket connections and uploads. The ALB has no request body limit.
- Deregistration delay 30 s.

## Zero-downtime rollouts

A rollout only stays invisible to users if a pod receives traffic exactly while it can serve it.

| Mechanism | Setting | Effect |
| --- | --- | --- |
| Surge, never shrink | `maxUnavailable: 0`, `maxSurge: 1` | An old pod is removed only after its replacement is Ready |
| Startup and readiness probes | HTTP GET on the health path | No traffic before the process listens |
| Init container | waits for MongoDB (and Redis for chat) | Backends do not start, crash and restart |
| ALB pod readiness gate | namespace label `elbv2.k8s.aws/pod-readiness-gate-inject=enabled` | A new pod counts as Ready only when the ALB reports its target healthy |
| `preStop` sleep 15 s, grace period 45 s | on every application container | A terminating pod keeps serving while the ALB deregisters it |
| `tini` as PID 1 | Dockerfiles | SIGTERM reaches Node immediately after the `preStop` delay |
| `minReadySeconds: 5` | Deployments | A pod must stay Ready briefly before the rollout continues |
| PodDisruptionBudget `minAvailable: 1` | per service | Node drains cannot take a service to zero |
| Topology spread | per Deployment | Replicas prefer different nodes |

`scripts/scale-test.sh` measures the outcome with a continuous probe rather than trusting the
configuration.

## Chat with more than one replica

Socket.IO keeps room membership in the memory of the process that accepted the connection. With
two chat pods, two viewers of the same video can land on different pods and never see each other's
messages. Session affinity does not fix this, because it only pins one client to one pod.

The smallest correct fix is a shared adapter. `chatService` now attaches
`@socket.io/redis-adapter` when `REDIS_URL` is set, and the chart runs one small Redis pod. Redis
holds no data that matters (pub/sub only), so it runs without persistence.

Measured on the local kind cluster with two chat replicas, eight rounds of "client A sends, client
B must receive", fresh connections each round:

| Configuration | Rounds delivered |
| --- | --- |
| Redis adapter enabled | 8 of 8 |
| Redis disabled (`redis.enabled=false`) | 2 of 8 |

To run chat without Redis, set `redis.enabled=false` **and** `services.chat.replicas=1`.

## Data

**MongoDB** runs as a StatefulSet with one replica and a `volumeClaimTemplate` (5 GiB). On EKS the
claim is bound by the EBS CSI driver to an encrypted gp3 volume (`infrastructure/eks/storageclass-gp3.yaml`,
`WaitForFirstConsumer`, so the volume is created in the node's availability zone). Authentication is
on; the root user is created from the Secret on first start. A pod restart keeps the data
(verified on kind). The headless Service gives the stable name `mongo.<namespace>.svc`.

**Amazon S3** stores videos and thumbnails. The bucket blocks public access and is encrypted.
Pods of the `streamingapp` service account receive an IAM role through EKS Pod Identity with
`GetObject`, `PutObject`, `DeleteObject` on the bucket's objects and `ListBucket` on the bucket.

## Configuration and secrets

| Object | Content | Created by |
| --- | --- | --- |
| ConfigMap `streamingapp-config` | `CLIENT_URLS`, `AWS_REGION`, `AWS_S3_BUCKET`, `JWT_EXPIRES_IN`, `MONGO_HOST`, `MONGO_PORT`, `MONGO_DB`, `<SERVICE>_PORT` | Helm chart |
| Secret `streamingapp-secrets` | `JWT_SECRET`, `MONGO_ROOT_USERNAME`, `MONGO_ROOT_PASSWORD` | `scripts/create-secrets.sh` on EKS; the chart itself on local clusters (random values, kept across upgrades) |

Each backend loads both with `envFrom`, takes `PORT` from its ConfigMap key and builds `MONGO_URI`
from the host in the ConfigMap and the credentials in the Secret. A change to the ConfigMap changes
a checksum annotation on the pods, which triggers a rolling restart.

The guide lists `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` as Secret keys. On EKS they are
deliberately absent: an IAM role bound to the service account is safer than long-lived keys. The
chart still accepts the two keys (`secret.awsAccessKeyId`, `secret.awsSecretAccessKey`) for
clusters that have no pod roles, such as Minikube.

## Helm chart design

- `values.yaml` has a `defaults` block and one entry per service under `services`. A service only
  states what differs (image, port, health path). `--set services.auth.tag=1.0.1` and
  `--set services.streaming.replicas=4` work exactly as in the guide.
- One Deployment template and one Service template (`templates/_workload.tpl`) render all five
  services. The per-service files (`auth-deployment.yaml`, `auth-service.yaml`, ...) are one line
  each, which keeps the layout from the guide without five copies of the same YAML.
- Nothing environment-specific is hardcoded in `templates/`: images, tags, replicas, ports,
  resources, probes, strategy, storage, Ingress class, host, paths, annotations and TLS all come
  from values.
- Environment files: `values-eks.yaml`, `values-ecr.yaml`, `values-dockerhub.yaml`,
  `values-local.yaml`, `values-hpa.yaml`, `values-tls.example.yaml`.
- The registry files contain a placeholder, and the chart refuses to render while it is still
  there. A forgotten `--set global.imageRegistry=...` fails immediately instead of producing pods
  that cannot pull.
- `helm test` runs a pod that calls every service's health endpoint inside the cluster.

## AWS infrastructure

| Resource | Choice | Reason |
| --- | --- | --- |
| Region | `ap-south-1` | Closest region; the application's Compose file already defaults to it |
| Cluster | EKS 1.36, created with eksctl | In standard support until August 2027; matches the installed kubectl |
| Nodes | Managed node group, 3 x `t3.medium`, min 2, max 4 | A `t3.medium` holds 17 pods; system add-ons, monitoring agents and up to 15 application pods need three nodes |
| Network | New VPC, public subnets, no NAT gateway | A NAT gateway would be the second-largest cost and adds nothing for a demo |
| Storage | EBS CSI driver add-on, gp3 | Current-generation volumes, encrypted |
| Pod permissions | EKS Pod Identity | No OIDC provider, no keys in Secrets |
| Ingress | AWS Load Balancer Controller | Maintained by AWS; ingress-nginx is retired |
| Metrics for HPA | `metrics-server` add-on | Needed by the optional autoscalers |
| Observability | CloudWatch Observability add-on | One add-on for metrics and logs |
| Jenkins | `t3.medium` EC2, instance role, Session Manager | 4 GB RAM for image builds; no SSH key or open SSH port |

## Deviations from the reference documents

| Reference says | This project does | Reason |
| --- | --- | --- |
| Guide: push images to Docker Hub | ECR is primary, Docker Hub is published as well | The graded project requires ECR; the guide's rubric checks Docker Hub |
| Guide: ingress-nginx (as an example) | AWS Load Balancer Controller | ingress-nginx was retired in March 2026 |
| Guide: Secret holds AWS keys | Pod Identity; keys optional | Avoids long-lived credentials |
| Guide: reuse the Dockerfiles | Reused and corrected | Base image end of life, root user, signal handling, missing SPA fallback, ignored `.dockerignore` |
| Guide: ConfigMap holds `PORT` | ConfigMap holds one `<SERVICE>_PORT` key per service, mapped to `PORT` | Four services with four ports share one ConfigMap |
| Guide: enable TLS with cert-manager or stay on HTTP | HTTP by default; ACM-based HTTPS documented and templated | No domain is available; the ALB takes certificates from ACM, not from a Secret |
| Not in either document | Redis | Needed for correct chat with two replicas |
| Graded project: academic Jenkins and Jenkins on EC2 | One Jenkinsfile for both | See [jenkins-setup.md](jenkins-setup.md) |
