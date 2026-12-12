# Test plan and results

Every result in this file comes from a command that was actually run. Where a test has not been
run, it says **Not Executed**. Nothing here is simulated.

**Status values:** Pass, Fail, Not Executed, Blocked.

## Where things stand

| Environment | What it is | State |
| --- | --- | --- |
| Local gateway stack | The five production images, MongoDB with authentication, Redis, two chat replicas, behind an Nginx gateway that applies the Ingress routes (`docker-compose.gateway.yml`) | Tested 2026-12-11 (UTC) |
| Local kind cluster | Kubernetes v1.37 in Docker, the Helm chart with `values-local.yaml`, Traefik as Ingress controller | Tested 2026-12-11 (UTC), then deleted |
| AWS: ECR and S3 | Five repositories with images, media bucket | Created and verified 2026-12-11 (UTC) |
| **AWS: EKS + ALB** | Cluster `streamingapp-eks` (Kubernetes 1.36.7, 3 x t3.medium), AWS Load Balancer Controller 3.7.1, Helm release `streamingapp` | **Tested 2026-12-11 20:20-21:15 UTC** |
| **AWS: Jenkins on EC2** | Jenkins 2.580.3 on Ubuntu 24.04 (t3.medium), IAM instance role, GitHub webhook | **Builds #10-#13, 2026-12-11 UTC** |
| **AWS: CloudWatch** | Observability add-on (Container Insights + Fluent Bit), dashboard, 22 alarms, SNS topic | **Tested 2026-12-11 UTC** |
| AWS: ChatOps (optional) | SNS + Lambda + Slack/Telegram | Not deployed |

The public entry point during the test was the ALB
`k8s-streamin-streamin-ec1ff2e0b5-1706534793.ap-south-1.elb.amazonaws.com` (it changes if the
Ingress is recreated).

Raw outputs: [evidence/text/](evidence/text/). Screenshots: [evidence/screenshots/](evidence/screenshots/).

## Test cases

For each test: objective, procedure, expected result, actual result, status, evidence, corrective
action.

### TC-01 All five images build

| | |
| --- | --- |
| Objective | Each service has a working Dockerfile and builds cleanly |
| Procedure | `bash scripts/build-images.sh`; Jenkins stage "Build images" |
| Expected | Five images, exit code 0 |
| Actual | Workstation (Docker 29.7): five images `1.0.0`, plus `streaming-auth:1.0.1`. Jenkins on EC2: builds #10, #12 and #13 built all five images (`1.0.10`, `1.0.12`, `1.0.13`). Image checks (`scripts/test-images.sh`): backends run as uid 1000, no `.env` or video files inside, Nginx configuration valid |
| Status | **Pass** |
| Evidence | [04-jenkins-builds.txt](evidence/text/04-jenkins-builds.txt); screenshot `jenkins-pipeline.png` |
| Corrective action | None |

### TC-02 Images published to Amazon ECR

| | |
| --- | --- |
| Objective | One ECR repository per component, each holding the versioned image |
| Procedure | `bash infrastructure/ecr/create-repos.sh`, `bash scripts/push-ecr.sh`; Jenkins stage "Push to ECR" |
| Expected | Five repositories; versioned tags in each |
| Actual | Five repositories in `ap-south-1` with scan on push and a lifecycle policy. Tags `1.0.0` (workstation), `1.0.10`, `1.0.12`, `1.0.13` (Jenkins) in all five; `1.0.1` in `streaming-auth` |
| Status | **Pass** |
| Evidence | [02-ecr-repositories.txt](evidence/text/02-ecr-repositories.txt), `02-ecr-images-*.txt`; screenshot `ecr-repositories.png` (console, still to take) |
| Corrective action | First attempt failed at `docker login` (Windows Credential Manager rejects the long ECR token). `push-ecr.sh` now falls back to a temporary Docker config |

Note: `streaming-auth:1.0.1` is a rebuild of the same source with a new version label. The Jenkins
tags start at `1.0.10` because the job's build numbers start at 10, so they never overwrite the
hand-pushed tags (ECR tags are mutable).

### TC-03 Images published to Docker Hub

| | |
| --- | --- |
| Objective | Five public Docker Hub repositories with `1.0.x` tags (assignment guide deliverable) |
| Procedure | `docker login`, `bash scripts/push-dockerhub.sh` |
| Expected | Five links of the form `https://hub.docker.com/r/<user>/streaming-<service>/tags` |
| Actual | Not run: needs the Docker Hub account |
| Status | **Not Executed** |
| Evidence | Docker Hub links in the README (pending) |
| Corrective action | Publish with `scripts/push-dockerhub.sh` (README section 4) |

### TC-04 Jenkins pipeline: automatic trigger, build, publish, deploy

| | |
| --- | --- |
| Objective | A commit triggers the pipeline, which builds, tests and publishes the images; a parameterised run deploys to EKS |
| Procedure | `infrastructure/jenkins/launch-ec2.sh`, `configure-jenkins.sh` (plugins, job, webhook); push a commit; `configure-jenkins.sh --build DEPLOY_TO_EKS=true` |
| Expected | Build started "by GitHub push" with all stages green; deploy build updates the cluster to `1.0.<build>` |
| Actual | **#10** (manual, defaults): SUCCESS. **#11** (manual, deploy): FAILURE in "Validate images" - the local stack test delivered 7 of 8 chat rounds. **#12**: "Started by GitHub push by adityamehra20" (webhook delivery HTTP 200), SUCCESS, pushed `1.0.12`. **#13** (manual, `DEPLOY_TO_EKS=true`): SUCCESS - all stages including "Deploy to EKS" (1 min 44 s) and "Verify deployment"; every Deployment runs `1.0.13` afterwards (Helm revision 3) |
| Status | **Pass** |
| Evidence | [04-jenkins-builds.txt](evidence/text/04-jenkins-builds.txt), [04-jenkins-webhook.txt](evidence/text/04-jenkins-webhook.txt); screenshots `jenkins-pipeline.png`, `jenkins-deploy-build.png`, `jenkins-webhook-trigger.png` |
| Corrective action | #11: reproduced locally (3-10 of 12 rounds) and traced to the local Nginx gateway: its default `max_fails=1 / fail_timeout=10s` took both chat replicas out of rotation when the readiness probe hit them before they listened, so WebSocket upgrades got `502 no live upstreams`. Fixed with an explicit upstream using `max_fails=0` (commit `78e85a7`); 3 fresh stacks then delivered 60 of 60 rounds, and builds #12 and #13 passed. The chat test now prints the handshake cause. This affected only the local/CI gateway, not the Kubernetes Ingress |

### TC-05 EKS cluster is operational

| | |
| --- | --- |
| Objective | The cluster exists and its nodes are Ready |
| Procedure | `bash infrastructure/eks/create-cluster.sh`, `install-addons.sh`, `kubectl get nodes` |
| Expected | Cluster `ACTIVE`, three nodes `Ready` |
| Actual | `streamingapp-eks` ACTIVE, Kubernetes 1.36; three t3.medium nodes `Ready` (v1.36.7-eks, Amazon Linux 2023) in three availability zones; add-ons vpc-cni, kube-proxy, coredns, eks-pod-identity-agent, aws-ebs-csi-driver, metrics-server, amazon-cloudwatch-observability; AWS Load Balancer Controller 2/2. Creation took 15.5 minutes |
| Status | **Pass** |
| Evidence | [05-eks-cluster.txt](evidence/text/05-eks-cluster.txt), [05-eks-addons.txt](evidence/text/05-eks-addons.txt), [06-nodes.txt](evidence/text/06-nodes.txt); screenshots `eks-nodes.png`, `eks-cluster.png` (console, still to take) |
| Corrective action | None |

### TC-06 All pods Running and Ready

| | |
| --- | --- |
| Objective | Every Deployment is at its desired replica count |
| Procedure | `kubectl -n streamingapp get pods` |
| Expected | 12 pods, all `1/1 Running`, no restarts |
| Actual | EKS: 12 pods `1/1 Running`, 0 restarts, spread over the three nodes. Every pod behind the ALB (auth, streaming, admin, chat, frontend) carries its `target-health.elbv2.k8s.aws/...` readiness gate. (Local kind: same, without gates) |
| Status | **Pass** |
| Evidence | [07-pods-svc-ingress-all.txt](evidence/text/07-pods-svc-ingress-all.txt), [07-app-namespace.txt](evidence/text/07-app-namespace.txt); screenshots `kubernetes-pods.png`, `kubernetes-namespace.png` |
| Corrective action | Observation: the gate is injected only into pods created after the ALB target groups exist. The frontend pods from the very first install therefore had none until the next rollout (the Jenkins deploy, build #13) replaced them. Fix: `kubectl -n streamingapp rollout restart deploy/frontend` |

### TC-07 Services resolve inside the cluster

| | |
| --- | --- |
| Objective | Pods reach each other through Kubernetes DNS |
| Procedure | `helm test streamingapp -n streamingapp` (a pod requests every service's health endpoint by Service name) |
| Expected | Test phase `Succeeded` |
| Actual | EKS: `streamingapp-smoke-test` phase `Succeeded` (3 s). Backends connected to MongoDB; chat to Redis |
| Status | **Pass** |
| Evidence | [08-helm-release.txt](evidence/text/08-helm-release.txt); screenshot `helm-deployment.png` |
| Corrective action | None |

### TC-08 Ingress routes

| | |
| --- | --- |
| Objective | All five paths resolve to the right service through one host; WebSocket upgrades work; CORS is enforced |
| Procedure | `bash scripts/smoke-test.sh http://<alb>` (TC-08a to TC-08f) |
| Expected | `/api/auth`, `/api/streaming`, `/api/admin`, `/api/chat` answer from their own service; `/socket.io` returns HTTP 101; a foreign origin is rejected |
| Actual | EKS through the ALB: all six checks pass (101 Switching Protocols on `/socket.io`) |
| Status | **Pass** |
| Evidence | [09-smoke-test-eks.txt](evidence/text/09-smoke-test-eks.txt); screenshot `smoke-test.png` |
| Corrective action | None |

### TC-09 Frontend loads

| | |
| --- | --- |
| Objective | The React app is served at `/`, survives a refresh on a client-side route, and its bundle loads |
| Procedure | `scripts/smoke-test.sh` (TC-09a to TC-09c); open the URL in a browser (Microsoft Edge) |
| Expected | HTTP 200 for `/`, `/browse` and the JavaScript bundle; page renders |
| Actual | EKS: all three pass; the landing page renders in Edge |
| Status | **Pass** |
| Evidence | [09-smoke-test-eks.txt](evidence/text/09-smoke-test-eks.txt) (TC-09a to TC-09c); screenshot `application-login.png` |
| Corrective action | None |

### TC-10 A new user can register

| | |
| --- | --- |
| Objective | Registration through the public entry point creates an account |
| Procedure | `scripts/smoke-test.sh` (TC-10); register in the browser |
| Expected | HTTP 201; the app shows success |
| Actual | EKS: HTTP 201; in the browser the app redirects to Sign In with "Registration successful. Please sign in." |
| Status | **Pass** |
| Evidence | Screenshot `application-register.png` |
| Corrective action | None |

### TC-11 Login returns a valid JWT

| | |
| --- | --- |
| Objective | Login issues a token that the other services accept |
| Procedure | `scripts/smoke-test.sh` (TC-11a to TC-11d); log in in the browser |
| Expected | HTTP 200 with a three-part token; `/api/auth/verify` 200; admin API 403 for a normal user; chat history 200 |
| Actual | EKS: all four pass; in the browser the new user lands on Browse with name and e-mail in the header |
| Status | **Pass** |
| Evidence | Screenshot `application-login.png` |
| Corrective action | None |

### TC-12 Admin uploads a video and a thumbnail

| | |
| --- | --- |
| Objective | An admin can upload through the dashboard; the files land in S3 |
| Procedure | `scripts/make-admin.sh`; `scripts/smoke-test.sh` with `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `SAMPLE_VIDEO`, `SAMPLE_THUMB`; upload in the admin dashboard |
| Expected | Upload succeeds; objects under `videos/` and `thumbnails/` in the bucket |
| Actual | EKS: smoke test TC-12 passes (three runs). Upload through the dashboard form ("Test Pattern Demo", a 5-second generated test pattern, 527 KB) succeeded; the bucket holds `videos/...-sample.mp4` and `thumbnails/...-thumb.jpg`, written by the pods through EKS Pod Identity (no keys in the cluster) |
| Status | **Pass** |
| Evidence | [09-smoke-test-eks.txt](evidence/text/09-smoke-test-eks.txt); screenshots `video-upload.png`, `video-management.png` |
| Corrective action | The first smoke runs left the bucket empty: the smoke test deletes its sample afterwards by design. `KEEP_UPLOAD=1` keeps it |

### TC-13 Uploaded content appears in the catalogue

| | |
| --- | --- |
| Objective | The new video is listed on the browse page |
| Procedure | Open Browse; `scripts/smoke-test.sh` (TC-13) |
| Expected | The video and its thumbnail are shown |
| Actual | EKS: pass; the video is the featured title and in "Trending For You" with its thumbnail |
| Status | **Pass** |
| Evidence | Screenshot `application-login.png` (browse page with the uploaded video) |
| Corrective action | None |

### TC-14 Video playback

| | |
| --- | --- |
| Objective | The uploaded video streams from S3 through `streamingService` |
| Procedure | `scripts/smoke-test.sh` (TC-14: range request 206, thumbnail 200); play it in the browser |
| Expected | HTTP 206; the video plays |
| Actual | EKS: HTTP 206 and 200. In Edge the player reached 1.6 s of 5.0 s and was playing (`paused=false`) when the screenshot was taken |
| Status | **Pass** |
| Evidence | Screenshot `video-playback.png` |
| Corrective action | None |

### TC-15 Live chat between two clients

| | |
| --- | --- |
| Objective | A message sent by one client reaches another client in the same room, with two chat replicas |
| Procedure | `scripts/smoke-test.sh` (TC-15: eight rounds, two fresh WebSocket clients per round); two independent browser sessions on the same video |
| Expected | 8 of 8 rounds; both sessions see both users' messages |
| Actual | EKS: 8 of 8 rounds in every smoke-test run (five runs). Browser: a viewer and an admin in separate browser contexts exchanged three messages; each session shows all three with the sender names. (Local control run without Redis: 2 of 8, which shows the Redis adapter is what makes it work) |
| Status | **Pass** |
| Evidence | Screenshot `live-chat.png` |
| Corrective action | See TC-04 (local gateway only) |

### TC-16 Streaming service scales to four replicas

| | |
| --- | --- |
| Objective | `kubectl scale deploy/streaming --replicas=4` results in four Ready pods |
| Procedure | `bash scripts/scale-test.sh --new-tag 1.0.12 --rollback --mongo` (phase "scale") |
| Expected | 4/4 Ready; no failed requests |
| Actual | EKS: 4/4 Ready (was 2), new pods on two different nodes; 215 probe requests in this phase, 0 failed |
| Status | **Pass** |
| Evidence | [scale-test-20261212-022220.txt](evidence/text/scale-test-20261212-022220.txt); screenshot `scaling-rolling-update.png` |
| Corrective action | None |

### TC-17 Rolling update and rollback

| | |
| --- | --- |
| Objective | `helm upgrade --set services.auth.tag=<new>` replaces the auth pods one by one; `helm rollback` restores the previous version |
| Procedure | `scripts/scale-test.sh` (phases "update" and "rollback") |
| Expected | `rollout status` succeeds; image changes; rollback restores it |
| Actual | EKS: auth moved from `1.0.13` to `1.0.12` (the image built by webhook build #12), rollout complete; `helm rollback` returned it to `1.0.13` (Helm revision 5, "Rollback to 3"). The Jenkins deploy (build #13) was itself a rolling update from `1.0.0` to `1.0.13` |
| Status | **Pass** |
| Evidence | Same report; [08-helm-history.txt](evidence/text/08-helm-history.txt) |
| Corrective action | None |

### TC-18 Availability measured during changes

| | |
| --- | --- |
| Objective | Scaling, the rolling update, the rollback and pod replacement cause no failed requests |
| Procedure | `scripts/scale-test.sh` probes one endpoint of every service through the ALB in a loop and counts failures per phase |
| Expected | 0 failed requests outside the deliberate MongoDB restart |
| Actual | EKS: **0 of 995** requests failed across baseline, scale, update, rollback and self-heal (100.00 % for every service in every phase). During the deliberate MongoDB restart 2 of 9 streaming requests timed out (expected with a single database instance) |
| Status | **Pass** |
| Evidence | Same report |
| Corrective action | None on EKS. (Locally an early run reported false failures because of a probe bug with Windows `curl`; fixed before these runs) |

This confirms on the real ALB what was only assumed before: pod readiness gates, `maxUnavailable: 0`
and the `preStop` delay together give zero failed requests during rollouts.

### TC-19 Deleted pod is recreated

| | |
| --- | --- |
| Objective | The Deployment self-heals without user impact |
| Procedure | `scripts/scale-test.sh` (phase "selfheal": deletes one streaming pod) |
| Expected | Replacement Ready; desired count restored; no failed requests |
| Actual | EKS: replacement Ready after 18 s; 0 of 145 requests failed in this phase |
| Status | **Pass** |
| Evidence | Same report |
| Corrective action | None |

### TC-20 MongoDB data persists across a pod restart

| | |
| --- | --- |
| Objective | Data survives the deletion of `mongo-0` |
| Procedure | `scripts/scale-test.sh --mongo`: registers a user, deletes `mongo-0`, logs in as that user |
| Expected | Login succeeds after the restart |
| Actual | EKS (EBS gp3 volume through the EBS CSI driver): login succeeded after the restart |
| Status | **Pass** |
| Evidence | Same report |
| Corrective action | None |

### TC-21 CloudWatch receives metrics

| | |
| --- | --- |
| Objective | Cluster, node and pod metrics arrive in the `ContainerInsights` namespace |
| Procedure | `bash infrastructure/cloudwatch/setup-monitoring.sh`; alarm states |
| Expected | Metrics arrive; alarms leave `INSUFFICIENT_DATA` |
| Actual | Add-on ACTIVE (CloudWatch agent and Fluent Bit on all three nodes). All 22 alarms, which read Container Insights and ALB metrics, moved to `OK`, i.e. their metrics have data points |
| Status | **Pass** (CLI). Console screenshot: still to take |
| Evidence | [19-cloudwatch-alarms.txt](evidence/text/19-cloudwatch-alarms.txt); screenshot `cloudwatch-metrics.png` (console, still to take) |
| Corrective action | None |

### TC-22 CloudWatch receives application logs

| | |
| --- | --- |
| Objective | Container logs arrive in `/aws/containerinsights/<cluster>/application` |
| Procedure | `aws logs filter-log-events` with `{ $.kubernetes.namespace_name = "streamingapp" }` |
| Expected | Log lines from the application pods; retention 7 days |
| Actual | Four log groups with 7-day retention; application log lines from the `streamingapp` pods (JSON with `log` and `kubernetes.*` fields) |
| Status | **Pass** |
| Evidence | [17-cloudwatch-log-groups.txt](evidence/text/17-cloudwatch-log-groups.txt); screenshot `cloudwatch-logs.png` (console, still to take) |
| Corrective action | None |

### TC-23 CloudWatch alarms and the error metric

| | |
| --- | --- |
| Objective | The alarms exist; application errors are counted; notifications can be sent |
| Procedure | `describe-alarms`; three requests with a forbidden origin (each logs `Error: Not allowed by CORS`); read the metric |
| Expected | Alarms listed; the error metric counts 3 |
| Actual | 22 alarms, all `OK`. The metric filter matched the three error lines and `StreamingApp/ApplicationErrorCount` reported a sum of 3 - this verifies the filter's field names against real Fluent Bit records. E-mail delivery: the SNS subscription has not been confirmed yet, so no notification test |
| Status | **Pass** (alarms, metric filter). Notification delivery: **Not Executed** |
| Evidence | [19-cloudwatch-alarms.txt](evidence/text/19-cloudwatch-alarms.txt); screenshot `cloudwatch-alarms.png` |
| Corrective action | Confirm the subscription e-mail, then test with `aws cloudwatch set-alarm-state --alarm-name streamingapp-node-cpu-high --state-value ALARM --state-reason test` |

### TC-24 ChatOps notifications (optional)

| | |
| --- | --- |
| Objective | Pipeline success and failure messages reach the chat channel |
| Procedure | `bash infrastructure/chatops/setup-chatops.sh --slack`, then `--test` |
| Expected | Two messages in the channel |
| Actual | Not deployed. Template passes `cfn-lint` 1.63; Lambda handler tested offline. The pipeline's notify step ran in every build and correctly only warned that the topic does not exist |
| Status | **Not Executed** (static checks: Pass) |
| Evidence | None |
| Corrective action | None (optional bonus, not deployed) |

## Static validation (no cluster needed)

| Check | Tool | Result |
| --- | --- | --- |
| Shell syntax of all scripts | `bash -n` (`scripts/ci-checks.sh`) | Pass |
| JavaScript syntax of the backends | `node --check` | Pass |
| Compose files | `docker compose config` | Pass |
| Secret scan of tracked files | `git grep` patterns | Pass |
| Helm chart | `helm lint` (Helm 3.22.2), six value combinations | Pass |
| Rendered manifests | `kubeconform -strict`, Kubernetes 1.36.0 schemas | Pass: 19 to 28 objects per combination, 0 invalid |
| Registry placeholder guard | `helm template` with an unreplaced placeholder | Pass: rendering is refused |
| Plain manifests in `kubernetes/` | `kubeconform`; `kubectl apply --dry-run=server` on kind | Pass: 24 objects accepted |
| eksctl cluster definition | eksctl 0.234 JSON schema; real cluster creation | Pass |
| Jenkinsfile | Declarative linter (Jenkins 2.580.3); real runs on EC2 | Pass |
| Gateway configuration | `nginx -t` (nginx 1.30) | Pass |
| ChatOps template | `cfn-lint` 1.63 | Pass |

## Summary

| Status | Tests |
| --- | --- |
| Pass | TC-01, 02, 04, 05, 06, 07, 08, 09, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23 (notification delivery pending) |
| Not Executed | TC-03 (Docker Hub), TC-24 (ChatOps, optional) |
| Fail | none open (Jenkins build #11 failed; cause fixed, see TC-04) |
| Blocked | none |

## Re-running the checks

```bash
bash scripts/smoke-test.sh                       # against the current Ingress
bash scripts/scale-test.sh --rollback --mongo    # writes docs/evidence/text/scale-test-<time>.txt
bash scripts/collect-evidence.sh                 # refreshes docs/evidence/text/, masks the account ID
```
