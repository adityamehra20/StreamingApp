# Requirements traceability matrix

Sources:

- **GP** = *Graded Project: Orchestration and Scaling* (3 pages). Primary for infrastructure.
- **AG** = *StreamingApp Container Orchestration Assignment Guide* (12 slides). Technical
  requirements and evaluation rubric.

Status values:

- **Done** - implemented and verified in the target environment (AWS: ECR, EKS, ALB, Jenkins on
  EC2, CloudWatch - run on 2026-12-11 UTC).
- **Built, AWS run pending** - implemented and statically checked; not run on AWS.
- **Manual** - can only be done by the account owner.

Test IDs refer to [test-results.md](test-results.md). Screenshot names refer to
[evidence/README.md](evidence/README.md).

## Graded Project PDF

| # | Requirement | Source | Implementation | Files | Validation | Evidence | Status |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| G1 | Fork the repository | GP p.1, Step 1 | Fork `adityamehra20/StreamingApp` exists and is public | - | `gh repo view` shows the parent | `00-github-fork.png` | Done |
| G2 | Keep the fork in sync with upstream | GP p.1, Step 1 | `upstream` remote; sync commands in START-HERE step 17 | `START-HERE.md` | Fork was 0 commits behind upstream on 2026-12-11 | `00-github-fork.png` | Done (repeat before submitting) |
| G3 | Dockerfile for the frontend | GP p.2, Step 2a | Multi-stage Node 24 build, Nginx 1.30 runtime, SPA fallback, health endpoint | `frontend/Dockerfile`, `frontend/nginx.conf` | TC-01, TC-09 | `09-frontend.png` | Done |
| G4 | Dockerfile for each backend service | GP p.2, Step 2a | Existing Dockerfiles reused and corrected (Node 24, `npm ci`, non-root, `tini`) | `backend/*/Dockerfile`, `backend/.dockerignore` | TC-01 | `04-jenkins-pipeline.png` | Done |
| G5 | Build an image for every component | GP p.2, Step 2b | `scripts/build-images.sh` (workstation and Jenkins) | `scripts/build-images.sh` | TC-01 | `04-jenkins-builds.txt` | Done |
| G6 | One ECR repository per component | GP p.2, Step 2b | Five private repositories, scan on push, lifecycle policy | `infrastructure/ecr/` | TC-02 | `evidence/text/02-ecr-*.txt`; `02-ecr-repositories.png` (console) | Done |
| G7 | Push each image to its repository | GP p.2, Step 2b | `scripts/push-ecr.sh`; Jenkins stage "Push to ECR" | `scripts/push-ecr.sh`, `Jenkinsfile` | TC-02 | same | Done |
| G8 | Install and configure the AWS CLI | GP p.2, Step 3 | AWS CLI v2 with `aws login`; region `ap-south-1` | `START-HERE.md` step 2, `docs/deployment-guide.md` | `aws sts get-caller-identity` | `00-aws-cli.png` | Done |
| G9 | Install Jenkins on an EC2 instance | GP p.2, Step 4a | Scripted launch and installation (Jenkins 2.580.3, Java 21), instance role, no SSH | `infrastructure/jenkins/` | Builds #10-#13 ran on it | `04-jenkins-pipeline.png`; `04-jenkins-ec2.png` (console) | Done |
| G10 | Jenkins plugins and credentials | GP p.2, Step 4a | Plugins installed by `configure-jenkins.sh`; AWS through the instance role (no stored keys); Docker Hub credential documented | `infrastructure/jenkins/configure-jenkins.sh`, `docs/jenkins-setup.md` | Pipeline runs | `04-jenkins-pipeline.png` | Done (Docker Hub credential: Manual) |
| G11 | Pipeline builds and pushes each image to ECR | GP p.2, Step 4b | Declarative pipeline, 13 stages; optional deploy to EKS | `Jenkinsfile`, `scripts/` | TC-04 (builds #12, #13) | `04-jenkins-pipeline.png`, `04-jenkins-pipeline-build13-deploy.png` | Done |
| G12 | Pipeline triggers on new commits | GP p.2, Step 4b | GitHub webhook + `githubPush()`, `pollSCM` fallback | `Jenkinsfile`, `configure-jenkins.sh` | Build #12 "Started by GitHub push" | `04-jenkins-webhook-build.png`, `04-jenkins-webhook.txt` | Done |
| G13 | Use the provided academic Jenkins | GP p.1 | Same Jenkinsfile, validation-only run without stored AWS keys | `docs/jenkins-setup.md` Part B | Job result on that server | `04-jenkins-academic.png` | Manual |
| G14 | Create an EKS cluster with eksctl | GP p.2, Step 5a | eksctl definition: managed node group, add-ons, Pod Identity | `infrastructure/eks/` | TC-05 | `06-nodes.png`, `05-eks-*.txt`; `05-eks-cluster.png` (console) | Done |
| G15 | Package the stack as a Helm chart | GP p.2, Step 5b | Chart `streamingapp` | `helm/streamingapp/` | TC-06, TC-07 | `08-helm-release.png` | Done |
| G16 | Deploy with `helm install` / `helm upgrade` | GP p.2, Step 5b | `scripts/deploy.sh`; Jenkins "Deploy to EKS"; raw Helm commands in the README | `scripts/deploy.sh`, `Jenkinsfile` | TC-06, TC-17 | `08-helm-release.png` | Done |
| G17 | CloudWatch metrics and alarms | GP p.3, Step 6a | CloudWatch Observability add-on, 22 alarms, dashboard, error metric | `infrastructure/cloudwatch/` | TC-21, TC-23 | `19-cloudwatch-alarms-cli.png`; `17-`, `19-` (console) | Done (alarm e-mail: confirm subscription) |
| G18 | Centralized logging in CloudWatch Logs | GP p.3, Step 6b | Fluent Bit to `/aws/containerinsights/<cluster>/application`, 7-day retention | `infrastructure/cloudwatch/setup-monitoring.sh` | TC-22 | `17-cloudwatch-log-groups.txt`; `18-cloudwatch-logs.png` (console) | Done |
| G19 | Architecture documentation with diagrams | GP p.3, Step 7 | Mermaid diagrams: system, pipeline, Kubernetes objects, ChatOps | `README.md`, `docs/architecture.md` | Renders on GitHub | - | Done |
| G20 | Step-by-step deployment process | GP p.3, Step 7 | Beginner guide and reference guide | `START-HERE.md`, `docs/deployment-guide.md` | Followed during the AWS run | - | Done |
| G21 | Configuration details and scripts | GP p.3, Step 7 | Configuration tables; every script documented in its header | `README.md`, `scripts/`, `infrastructure/` | `scripts/ci-checks.sh` | - | Done |
| G22 | Documentation in the GitHub repository | GP p.3, Step 7 | `docs/` | - | Pushed to the fork (branch `feature/eks-orchestration`) | - | Done (merge to `main`: Manual) |
| G23 | Frontend and backend functional and reachable | GP p.3, Step 8 | Smoke test and browser walkthrough through the ALB | `scripts/smoke-test.sh` | TC-08 to TC-15 (18 of 18) | `09-` to `13-` | Done |
| G24 | Deployment stays healthy under scaling | GP p.3, Step 8 | Measured availability during scaling, update, rollback, pod loss | `scripts/scale-test.sh` | TC-16 to TC-20 (0 of 995 failed) | `14-16-scale-update-selfheal.png` | Done |
| G25 | SNS topics for deployment events (bonus) | GP p.3, Bonus | `streamingapp-deploy-success`, `streamingapp-deploy-failure` | `infrastructure/chatops/` | TC-24 | `20-chatops-notification.png` | Built, AWS run pending |
| G26 | Messaging integration (bonus) | GP p.3, Bonus | Lambda forwarder to Slack or Telegram; Jenkins publishes | `infrastructure/chatops/`, `scripts/notify.sh`, `Jenkinsfile` | TC-24 | same | Built, AWS run pending |
| G27 | Project complete and tested end to end | GP p.3, Submission 1 | Test plan with 24 cases | `docs/test-results.md` | 22 pass; Docker Hub and ChatOps not executed | - | Done except TC-03, TC-24 |
| G28 | Push code, charts, pipeline, docs | GP p.3, Submission 2 | Git commits on the fork | - | `git log`, GitHub | - | Done on the branch (merge: Manual) |
| G29 | File with the repository link | GP p.3, Submission 3 | Template | `docs/submission/submission.txt` | - | - | Manual |
| G30 | Upload via Vlearn | GP p.3, Submission 4 | - | - | - | - | Manual |

## Assignment guide

| # | Requirement | Source | Implementation | Files | Validation | Evidence | Status |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| A1 | Build one image per service, reusing the Dockerfiles | AG p.5, Task 1 | Same build contexts as the guide's commands | `scripts/build-images.sh` | TC-01 | `04-jenkins-pipeline.png` | Done |
| A2 | Frontend multi-stage build with a slim final stage | AG p.5 | Node build stage, `nginx:1.30-alpine` runtime (about 29 MB compressed) | `frontend/Dockerfile` | TC-01 | same | Done |
| A3 | Tag `<user>/streaming-<service>:1.0.0` | AG p.5 | Repository names `streaming-auth`, `-stream`, `-admin`, `-chat`, `-frontend` | `scripts/push-dockerhub.sh` | TC-03 | `03-dockerhub-images.png` | Built, account needed |
| A4 | Push all five images to Docker Hub | AG p.5, p.11 | `scripts/push-dockerhub.sh` | same | TC-03 | same, README links | Manual |
| A5 | Five Deployments referencing image and tag | AG p.6, Task 2 | One Deployment per service | `helm/streamingapp/templates/*-deployment.yaml`, `kubernetes/deployments/` | TC-06 | `07-pods-svc-ingress.png` | Done |
| A6 | ClusterIP Services | AG p.6 | `auth-svc`, `streaming-svc`, `admin-svc`, `chat-svc`, `frontend-svc` | `templates/*-service.yaml`, `kubernetes/services/` | TC-07 | same | Done |
| A7 | ConfigMap: `PORT`, `CLIENT_URLS`, `AWS_REGION`, MongoDB host | AG p.6 | `streamingapp-config` | `templates/configmap.yaml` | CORS check TC-08f on EKS | - | Done |
| A8 | Secret: `JWT_SECRET`, AWS keys | AG p.6 | `streamingapp-secrets` with JWT and MongoDB credentials; AWS by Pod Identity instead of keys | `templates/secret.yaml`, `scripts/create-secrets.sh` | TC-11, TC-12 | - | Done |
| A9 | MongoDB StatefulSet with PVC, exposed as `mongo.<ns>.svc` | AG p.3, p.6 | StatefulSet, `volumeClaimTemplates` (EBS gp3), headless Service `mongo` | `templates/mongo-*.yaml` | TC-20 | `07b-app-namespace.png` (PVC) | Done |
| A10 | Readiness and liveness probes on each Deployment | AG p.6 | Startup, readiness and liveness probes on the HTTP port; ALB readiness gates | `templates/_workload.tpl` | TC-06, TC-18 | `07b-app-namespace.png` | Done |
| A11 | Helm chart layout: `Chart.yaml`, `values.yaml`, `templates/` | AG p.7, Task 3 | Layout as in the guide, plus helpers, NOTES, HPA, PDB, test | `helm/streamingapp/` | `helm lint`, `helm test` | `08-helm-release.png` | Done |
| A12 | `values.yaml`: `services.<name>.image/tag/replicas/port`, `mongo.storageSize`, `ingress.host` | AG p.7 | Same keys | `helm/streamingapp/values.yaml` | `--set services.auth.tag=...` used in TC-17 | - | Done |
| A13 | Fully templated, no hardcoded values in `templates/` | AG p.12 | All environment values come from values files; six combinations rendered | `helm/streamingapp/` | `scripts/validate-chart.sh` | - | Done |
| A14 | One host, five destinations, routed by path | AG p.8, Task 4 | Ingress (ALB) with `/`, `/api/auth`, `/api/streaming`, `/api/admin`, `/api/chat`, `/socket.io` | `templates/ingress.yaml` | TC-08 | `07-pods-svc-ingress.png`, `09-smoke-test-eks.png` | Done |
| A15 | WebSocket traffic to chat | AG p.8 | `/socket.io` to `chat-svc`; ALB idle timeout 300 s | `values.yaml`, `values-eks.yaml` | TC-08e, TC-15 | `13-chat-two-tabs.png` | Done |
| A16 | TLS through cert-manager, or HTTP for local clusters | AG p.8 | HTTP on the ALB; ACM-based HTTPS values file; `spec.tls` supported | `values-tls.example.yaml`, `docs/deployment-guide.md` | Template renders | - | Built (needs a domain to enable) |
| A17 | `helm install streamingapp ./streamingapp` | AG p.9, Task 5 | `scripts/deploy.sh` (install, then upgrade with the ALB address) | - | Installed on EKS | `08-helm-release.png` | Done |
| A18 | `kubectl scale deploy/streaming --replicas=4` | AG p.9 | Run by `scripts/scale-test.sh` | `scripts/scale-test.sh` | TC-16 | `14-16-scale-update-selfheal.png` | Done |
| A19 | `helm upgrade ... --set services.auth.tag=<new>` | AG p.9 | Run by `scripts/scale-test.sh` (EKS: `1.0.13` to `1.0.12`, then rollback) and by Jenkins (`1.0.0` to `1.0.13`) | same | TC-17 | same, `08-helm-release.png` | Done |
| A20 | `kubectl rollout status deploy/auth` | AG p.9 | Same script | same | TC-17 | same | Done |
| A21 | `maxUnavailable: 0`, `maxSurge: 1` on every Deployment | AG p.9 | Chart default for all five | `values.yaml` (`defaults.strategy`) | TC-18 (0 failed requests) | - | Done |
| A22 | All pods Running and Ready | AG p.10, Task 6 | - | - | TC-06 | `07-pods-svc-ingress.png` | Done |
| A23 | Register and log in, receive a JWT | AG p.10 | - | `scripts/smoke-test.sh` | TC-10, TC-11 | `10-register.png`, `10-login.png` | Done |
| A24 | Upload through the admin dashboard | AG p.10 | Admin promotion script; S3 through Pod Identity | `scripts/make-admin.sh` | TC-12 | `11a-upload-form.png`, `11-upload.png` | Done |
| A25 | Playback from the browse page | AG p.10 | - | - | TC-13, TC-14 | `12-catalogue.png`, `12-playback.png` | Done |
| A26 | Chat broadcast between two tabs | AG p.10 | Redis adapter for two replicas | `backend/chatService/index.js`, `templates/redis.yaml` | TC-15 | `13-chat-two-tabs.png` | Done |
| A27 | Survives a pod restart | AG p.10 | - | `scripts/scale-test.sh` | TC-19, TC-20 | `14-16-scale-update-selfheal.png` | Done |
| A28 | Public repository with the chart | AG p.11 | Fork is public; work on branch `feature/eks-orchestration` | - | - | `00-github-fork.png` | Done (merge to `main`: Manual) |
| A29 | Docker Hub links for all five images | AG p.11 | Table in the README, to be filled in | `README.md` | TC-03 | - | Manual |
| A30 | README with install steps and how to reach the app | AG p.11 | Sections "Deploy to EKS with Helm", "Reach the application" | `README.md` | - | - | Done |
| A31 | Screenshot of `kubectl get pods,svc,ingress -A` | AG p.11 | Captured output rendered as an image | `docs/evidence/text/07-pods-svc-ingress-all.txt` | - | `07-pods-svc-ingress.png` | Done |
| A32 | Screenshots: login, upload, chat in two tabs | AG p.11 | Browser walkthrough on the ALB (Microsoft Edge) | - | - | `10-`, `11-`, `13-` | Done |
| A33 | Paragraph on production changes (namespaces, TLS, HPA) | AG p.11 | Section "What I would change for production" | `README.md` | - | - | Done |

## Rubric coverage

| Criterion | Weight | Covered by | Position |
| --- | ---: | --- | --- |
| Containerization | 20 % | G3-G7, A1-A4 | Images build (workstation and Jenkins) and are in ECR. Docker Hub push is the open item |
| Kubernetes manifests | 20 % | A5-A10 | Complete; running on EKS |
| Helm chart | 20 % | G15, G16, A11-A13 | Complete; installed, upgraded, rolled back and `helm test` on EKS |
| Ingress routing | 15 % | A14-A16 | Complete; all paths and WebSocket verified through the ALB |
| Scaling and updates | 15 % | G24, A17-A21 | Demonstrated on EKS with measured availability (0 of 995 failed) |
| Verification | 10 % | G23, A22-A27 | 18 of 18 smoke checks on EKS; browser screenshots of every step |

Requirements outside the rubric:

| Area | Requirements | Position |
| --- | --- | --- |
| Jenkins CI/CD | G9-G13 | Done on EC2 (webhook build #12, deploy build #13); academic Jenkins: Manual |
| Amazon ECR | G6, G7 | Done |
| Amazon EKS | G14 | Done |
| Monitoring | G17 | Done (confirm the alarm e-mail subscription) |
| Logging | G18 | Done |
| ChatOps (optional) | G25, G26 | Written and statically checked; not deployed |
