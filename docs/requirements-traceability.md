# Requirements traceability matrix

Sources:

- **GP** = *Graded Project: Orchestration and Scaling* (3 pages). Primary for infrastructure.
- **AG** = *StreamingApp Container Orchestration Assignment Guide* (12 slides). Technical
  requirements and evaluation rubric.

Status values:

- **Done** - implemented and verified in the target environment.
- **Built, verified locally** - implemented; verified on the workstation, the local gateway stack
  or the local kind cluster; the EKS run is still to do.
- **Built, AWS run pending** - implemented and statically checked; needs the AWS account.
- **Manual** - can only be done by the account owner.

Test IDs refer to [test-results.md](test-results.md). Screenshot names refer to
[evidence/README.md](evidence/README.md).

## Graded Project PDF

| # | Requirement | Source | Implementation | Files | Validation | Evidence | Status |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| G1 | Fork the repository | GP p.1, Step 1 | Fork `adityamehra20/StreamingApp` exists and is public | - | `gh repo view` shows the parent | `00-github-fork.png` | Done |
| G2 | Keep the fork in sync with upstream | GP p.1, Step 1 | `upstream` remote; sync commands in START-HERE step 17 | `START-HERE.md` | Fork was 0 commits behind upstream on 2026-12-11 | `00-github-fork.png` | Done (repeat before submitting) |
| G3 | Dockerfile for the frontend | GP p.2, Step 2a | Multi-stage Node 24 build, Nginx 1.30 runtime, SPA fallback, health endpoint | `frontend/Dockerfile`, `frontend/nginx.conf` | TC-01, TC-09 | `01-docker-images.png` | Built, verified locally |
| G4 | Dockerfile for each backend service | GP p.2, Step 2a | Existing Dockerfiles reused and corrected (Node 24, `npm ci`, non-root, `tini`) | `backend/*/Dockerfile`, `backend/.dockerignore` | TC-01 | `01-docker-images.png` | Built, verified locally |
| G5 | Build an image for every component | GP p.2, Step 2b | `scripts/build-images.sh` | `scripts/build-images.sh` | TC-01 | `01-docker-images.png` | Done (workstation) |
| G6 | One ECR repository per component | GP p.2, Step 2b | Five private repositories, scan on push, lifecycle policy | `infrastructure/ecr/` | TC-02 | `02-ecr-repositories.png`, `evidence/text/02-ecr-*.txt` | Done |
| G7 | Push each image to its repository | GP p.2, Step 2b | `scripts/push-ecr.sh` (login, tag, push, verify) | `scripts/push-ecr.sh` | TC-02 | same | Done |
| G8 | Install and configure the AWS CLI | GP p.2, Step 3 | AWS CLI v2 with `aws login`; region `ap-south-1` | `START-HERE.md` step 2, `docs/deployment-guide.md` | `aws sts get-caller-identity` | `00-aws-cli.png` | Done |
| G9 | Install Jenkins on an EC2 instance | GP p.2, Step 4a | Scripted launch and installation, instance role, no SSH | `infrastructure/jenkins/` | Jenkins UI reachable | `04-jenkins-ec2.png` | Built, AWS run pending |
| G10 | Jenkins plugins and credentials | GP p.2, Step 4a | Suggested plugins; AWS by instance role; Docker Hub credential | `docs/jenkins-setup.md` | Pipeline run | `04-jenkins-credentials.png` | Manual |
| G11 | Pipeline builds and pushes each image to ECR | GP p.2, Step 4b | Declarative pipeline, 13 stages | `Jenkinsfile`, `scripts/` | TC-04 | `04-jenkins-pipeline.png` | Built, AWS run pending (linter: pass) |
| G12 | Pipeline triggers on new commits | GP p.2, Step 4b | `githubPush()` webhook trigger plus `pollSCM` fallback | `Jenkinsfile` | Push a commit, a build starts | `04-jenkins-webhook.png` | Built, AWS run pending |
| G13 | Use the provided academic Jenkins | GP p.1 | Same Jenkinsfile, validation-only run without stored AWS keys | `docs/jenkins-setup.md` Part B | Job result on that server | `04-jenkins-academic.png` | Manual |
| G14 | Create an EKS cluster with eksctl | GP p.2, Step 5a | eksctl definition: managed node group, add-ons, Pod Identity | `infrastructure/eks/` | TC-05 | `05-eks-cluster.png`, `06-nodes.png` | Built, AWS run pending (schema: pass) |
| G15 | Package the stack as a Helm chart | GP p.2, Step 5b | Chart `streamingapp` | `helm/streamingapp/` | Static validation, TC-06 | `08-helm-release.png` | Built, verified locally |
| G16 | Deploy with `helm install` / `helm upgrade` | GP p.2, Step 5b | `scripts/deploy.sh`; raw Helm commands in the README | `scripts/deploy.sh` | TC-06, TC-17 | `08-helm-release.png` | Built, verified locally |
| G17 | CloudWatch metrics and alarms | GP p.3, Step 6a | CloudWatch Observability add-on, alarms, dashboard | `infrastructure/cloudwatch/` | TC-21, TC-23 | `17-...`, `19-...` | Built, AWS run pending |
| G18 | Centralized logging in CloudWatch Logs | GP p.3, Step 6b | Fluent Bit to `/aws/containerinsights/<cluster>/application`, 7-day retention | `infrastructure/cloudwatch/setup-monitoring.sh` | TC-22 | `18-cloudwatch-logs.png` | Built, AWS run pending |
| G19 | Architecture documentation with diagrams | GP p.3, Step 7 | Mermaid diagrams: system, pipeline, Kubernetes objects, ChatOps | `README.md`, `docs/architecture.md` | Renders on GitHub | - | Done |
| G20 | Step-by-step deployment process | GP p.3, Step 7 | Beginner guide and reference guide | `START-HERE.md`, `docs/deployment-guide.md` | Followed during the AWS run | - | Done |
| G21 | Configuration details and scripts | GP p.3, Step 7 | Configuration tables; every script documented in its header | `README.md`, `scripts/`, `infrastructure/` | `scripts/ci-checks.sh` | - | Done |
| G22 | Documentation in the GitHub repository | GP p.3, Step 7 | `docs/` | - | Pushed to the fork | - | Manual (push) |
| G23 | Frontend and backend functional and reachable | GP p.3, Step 8 | Smoke test through the public entry point | `scripts/smoke-test.sh` | TC-08 to TC-15 | `09-...` to `13-...` | Built, verified locally |
| G24 | Deployment stays healthy under scaling | GP p.3, Step 8 | Measured availability during scaling, update, pod loss | `scripts/scale-test.sh` | TC-16 to TC-20 | `14-...` to `16-...` | Built, verified locally |
| G25 | SNS topics for deployment events (bonus) | GP p.3, Bonus | `streamingapp-deploy-success`, `streamingapp-deploy-failure` | `infrastructure/chatops/` | TC-24 | `20-chatops-notification.png` | Built, AWS run pending |
| G26 | Messaging integration (bonus) | GP p.3, Bonus | Lambda forwarder to Slack or Telegram; Jenkins publishes | `infrastructure/chatops/`, `scripts/notify.sh`, `Jenkinsfile` | TC-24 | same | Built, AWS run pending |
| G27 | Project complete and tested end to end | GP p.3, Submission 1 | Test plan with 24 cases | `docs/test-results.md` | - | - | In progress |
| G28 | Push code, charts, pipeline, docs | GP p.3, Submission 2 | Git commits on the fork | - | `git log`, GitHub | - | Manual (push) |
| G29 | File with the repository link | GP p.3, Submission 3 | Template | `docs/submission/submission.txt` | - | - | Manual |
| G30 | Upload via Vlearn | GP p.3, Submission 4 | - | - | - | - | Manual |

## Assignment guide

| # | Requirement | Source | Implementation | Files | Validation | Evidence | Status |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| A1 | Build one image per service, reusing the Dockerfiles | AG p.5, Task 1 | Same build contexts as the guide's commands | `scripts/build-images.sh` | TC-01 | `01-docker-images.png` | Done (workstation) |
| A2 | Frontend multi-stage build with a slim final stage | AG p.5 | Node build stage, `nginx:1.30-alpine` runtime (about 29 MB compressed) | `frontend/Dockerfile` | TC-01 | same | Done |
| A3 | Tag `<user>/streaming-<service>:1.0.0` | AG p.5 | Repository names `streaming-auth`, `-stream`, `-admin`, `-chat`, `-frontend` | `scripts/push-dockerhub.sh` | TC-03 | `03-dockerhub-images.png` | Built, account needed |
| A4 | Push all five images to Docker Hub | AG p.5, p.11 | `scripts/push-dockerhub.sh` | same | TC-03 | same, README links | Manual |
| A5 | Five Deployments referencing image and tag | AG p.6, Task 2 | One Deployment per service | `helm/streamingapp/templates/*-deployment.yaml`, `kubernetes/deployments/` | TC-06 | `07-pods-svc-ingress.png` | Built, verified locally |
| A6 | ClusterIP Services | AG p.6 | `auth-svc`, `streaming-svc`, `admin-svc`, `chat-svc`, `frontend-svc` | `templates/*-service.yaml`, `kubernetes/services/` | TC-07 | same | Built, verified locally |
| A7 | ConfigMap: `PORT`, `CLIENT_URLS`, `AWS_REGION`, MongoDB host | AG p.6 | `streamingapp-config` | `templates/configmap.yaml` | Pod environment checked on kind | - | Built, verified locally |
| A8 | Secret: `JWT_SECRET`, AWS keys | AG p.6 | `streamingapp-secrets` with JWT and MongoDB credentials; AWS keys optional, Pod Identity preferred | `templates/secret.yaml`, `scripts/create-secrets.sh` | TC-11 | - | Built, verified locally |
| A9 | MongoDB StatefulSet with PVC, exposed as `mongo.<ns>.svc` | AG p.3, p.6 | StatefulSet, `volumeClaimTemplates`, headless Service `mongo` | `templates/mongo-*.yaml` | TC-20 | `07-...` (PVC) | Built, verified locally |
| A10 | Readiness and liveness probes on each Deployment | AG p.6 | Startup, readiness and liveness probes on the HTTP port | `templates/_workload.tpl` | TC-06 | `kubectl describe` output | Built, verified locally |
| A11 | Helm chart layout: `Chart.yaml`, `values.yaml`, `templates/` | AG p.7, Task 3 | Layout as in the guide, plus helpers, NOTES, HPA, PDB, test | `helm/streamingapp/` | `helm lint` | - | Done |
| A12 | `values.yaml`: `services.<name>.image/tag/replicas/port`, `mongo.storageSize`, `ingress.host` | AG p.7 | Same keys | `helm/streamingapp/values.yaml` | `--set services.auth.tag=1.0.1` works | - | Done |
| A13 | Fully templated, no hardcoded values in `templates/` | AG p.12 | All environment values come from values files; six combinations rendered | `helm/streamingapp/` | `scripts/validate-chart.sh` | - | Done |
| A14 | One host, five destinations, routed by path | AG p.8, Task 4 | Ingress with `/`, `/api/auth`, `/api/streaming`, `/api/admin`, `/api/chat`, `/socket.io` | `templates/ingress.yaml` | TC-08 | `07-...` | Built, verified locally |
| A15 | WebSocket traffic to chat | AG p.8 | `/socket.io` to `chat-svc`; ALB idle timeout 300 s | `values.yaml`, `values-eks.yaml` | TC-08e, TC-15 | `13-chat-two-tabs.png` | Built, verified locally |
| A16 | TLS through cert-manager, or HTTP for local clusters | AG p.8 | HTTP by default; ACM-based HTTPS values file; `spec.tls` supported | `values-tls.example.yaml`, `docs/deployment-guide.md` | Template renders | - | Built (needs a domain to enable) |
| A17 | `helm install streamingapp ./streamingapp` | AG p.9, Task 5 | Works as written on a local cluster; `scripts/deploy.sh` on EKS | - | Installed on kind | `08-helm-release.png` | Built, verified locally |
| A18 | `kubectl scale deploy/streaming --replicas=4` | AG p.9 | Run by `scripts/scale-test.sh` | `scripts/scale-test.sh` | TC-16 | `14-scale-4-replicas.png` | Built, verified locally |
| A19 | `helm upgrade ... --set services.auth.tag=1.0.1` | AG p.9 | Run by `scripts/scale-test.sh`; image `1.0.1` is in ECR | same | TC-17 | `15-rolling-update.png` | Built, verified locally |
| A20 | `kubectl rollout status deploy/auth` | AG p.9 | Same script | same | TC-17 | same | Built, verified locally |
| A21 | `maxUnavailable: 0`, `maxSurge: 1` on every Deployment | AG p.9 | Chart default for all five | `values.yaml` (`defaults.strategy`) | Rendered manifests | - | Done |
| A22 | All pods Running and Ready | AG p.10, Task 6 | - | - | TC-06 | `07-...` | Built, verified locally |
| A23 | Register and log in, receive a JWT | AG p.10 | - | `scripts/smoke-test.sh` | TC-10, TC-11 | `10-...` | Built, verified locally |
| A24 | Upload through the admin dashboard | AG p.10 | Admin promotion script; S3 through Pod Identity | `scripts/make-admin.sh` | TC-12 | `11-upload.png` | AWS run pending |
| A25 | Playback from the browse page | AG p.10 | - | - | TC-13, TC-14 | `12-...` | AWS run pending |
| A26 | Chat broadcast between two tabs | AG p.10 | Redis adapter for two replicas | `backend/chatService/index.js`, `templates/redis.yaml` | TC-15 | `13-chat-two-tabs.png` | Built, verified locally |
| A27 | Survives a pod restart | AG p.10 | - | `scripts/scale-test.sh` | TC-19 | `16-self-healing.png` | Built, verified locally |
| A28 | Public repository with the chart | AG p.11 | Fork is public | - | - | - | Manual (push) |
| A29 | Docker Hub links for all five images | AG p.11 | Table in the README, to be filled in | `README.md` | TC-03 | - | Manual |
| A30 | README with install steps and how to reach the app | AG p.11 | Sections "Deploy to EKS with Helm", "Reach the application" | `README.md` | - | - | Done |
| A31 | Screenshot of `kubectl get pods,svc,ingress -A` | AG p.11 | - | - | - | `07-pods-svc-ingress.png` | Manual |
| A32 | Screenshots: login, upload, chat in two tabs | AG p.11 | - | - | - | `10-`, `11-`, `13-` | Manual |
| A33 | Paragraph on production changes (namespaces, TLS, HPA) | AG p.11 | Section "What I would change for production" | `README.md` | - | - | Done |

## Rubric coverage

| Criterion | Weight | Covered by | Position today |
| --- | ---: | --- | --- |
| Containerization | 20 % | G3-G7, A1-A4 | Images build and are in ECR. Docker Hub push is the open item |
| Kubernetes manifests | 20 % | A5-A10 | Complete; verified on a local cluster |
| Helm chart | 20 % | G15, G16, A11-A13 | Complete; lint and schema validation pass |
| Ingress routing | 15 % | A14-A16 | Complete; all paths verified through a local Ingress; ALB run pending |
| Scaling and updates | 15 % | G24, A17-A21 | Scripted and measured locally; must be demonstrated live on EKS |
| Verification | 10 % | G23, A22-A27 | Smoke tests pass locally; upload and playback need EKS and S3 |

Requirements outside the rubric, tracked separately:

| Area | Requirements | Position today |
| --- | --- | --- |
| Jenkins CI | G9-G13 | Pipeline written and linted; not yet run |
| Amazon ECR | G6, G7 | Done |
| Amazon EKS | G14 | Definition written and schema-checked; not yet created |
| Monitoring | G17 | Written; not yet run |
| Logging | G18 | Written; not yet run |
| ChatOps (optional) | G25, G26 | Written and statically checked; not yet deployed |
