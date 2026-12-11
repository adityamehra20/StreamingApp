# Test plan and results

Every result in this file comes from a command that was actually run. Where a test has not been
run, it says **Not Executed**. Nothing here is simulated.

**Status values:** Pass, Fail, Not Executed, Blocked.

## Where things stand

| Environment | What it is | State |
| --- | --- | --- |
| Local gateway stack | The five production images, MongoDB with authentication, Redis, two chat replicas, behind an Nginx gateway that applies the Ingress routes (`docker-compose.gateway.yml`) | Tested 2026-12-11 (UTC) |
| Local kind cluster | Kubernetes v1.37 in Docker, the Helm chart with `values-local.yaml`, Traefik as Ingress controller | Tested 2026-12-11 (UTC) |
| AWS: ECR and S3 | Five repositories with images, media bucket | Created and verified 2026-12-11 (UTC) |
| AWS: EKS, ALB, Jenkins, CloudWatch, ChatOps | The final environment | **Not created yet** |

The local environments are pre-validation. They prove the images, the chart, the routing and the
scaling behaviour, but they are **not** a substitute for the EKS run. Differences that only EKS can
confirm: the Application Load Balancer and its readiness gates, EBS-backed storage, EKS Pod
Identity and S3, and CloudWatch.

Raw outputs: [evidence/text/](evidence/text/).

## Test cases

For each test: objective, procedure, expected result, actual result, status, evidence, corrective
action. "Local" is the pre-validation result; "EKS" is the final result to be filled in after the
AWS run.

### TC-01 All five images build

| | |
| --- | --- |
| Objective | Each service has a working Dockerfile and builds cleanly |
| Procedure | `bash scripts/build-images.sh` |
| Expected | Five images tagged `1.0.0`, exit code 0 |
| Actual | Five images built on Docker 29.7 (Node 24, Nginx 1.30): `streaming-auth`, `streaming-stream`, `streaming-admin`, `streaming-chat`, `streaming-frontend`. `streaming-auth:1.0.1` built as well. Image checks (`scripts/test-images.sh`): backends run as uid 1000, no `.env` or video files inside, Nginx configuration valid |
| Status | **Pass** (workstation). Jenkins build: Not Executed |
| Evidence | Screenshot `01-docker-images.png`; Jenkins console for the pipeline build |
| Corrective action | None |

### TC-02 Images published to Amazon ECR

| | |
| --- | --- |
| Objective | One ECR repository per component, each holding the versioned image |
| Procedure | `bash infrastructure/ecr/create-repos.sh`, `bash scripts/push-ecr.sh`, `bash scripts/push-ecr.sh --tag 1.0.1 --service auth` |
| Expected | Five repositories; tag `1.0.0` in each; `1.0.1` in `streaming-auth` |
| Actual | Five repositories created in `ap-south-1` with scan on push and a lifecycle policy. `aws ecr describe-images` reports `1.0.0` in all five (pushed 2026-12-11 19:34 UTC) and `1.0.1` in `streaming-auth`. Compressed sizes: about 68 MB per backend, 29 MB frontend |
| Status | **Pass** |
| Evidence | [evidence/text/02-ecr-repositories.txt](evidence/text/02-ecr-repositories.txt), `02-ecr-images-*.txt`; screenshot `02-ecr-repositories.png` |
| Corrective action | First attempt failed at `docker login` (Windows Credential Manager rejects the long ECR token). `push-ecr.sh` now falls back to a temporary Docker config. Fixed and re-run |

Note: `streaming-auth:1.0.1` is a rebuild of the same source with a new version label. It
demonstrates the rollout mechanics; it does not contain a functional change.

### TC-03 Images published to Docker Hub

| | |
| --- | --- |
| Objective | Five public Docker Hub repositories with `1.0.x` tags (assignment guide deliverable) |
| Procedure | `docker login`, `bash scripts/push-dockerhub.sh` |
| Expected | Five links of the form `https://hub.docker.com/r/<user>/streaming-<service>/tags` |
| Actual | Not run: needs the Docker Hub account |
| Status | **Not Executed** |
| Evidence | Screenshot `03-dockerhub-images.png`; links in the README |
| Corrective action | START-HERE step 6 |

### TC-04 Jenkins pipeline runs

| | |
| --- | --- |
| Objective | A commit triggers the pipeline, which builds, tests and publishes the images |
| Procedure | Push a commit; watch the job on the EC2 Jenkins |
| Expected | All stages green; new tag `1.0.<build>` in ECR |
| Actual | Pipeline not run. The Jenkinsfile validates in the declarative linter of Jenkins 2.580.3 LTS (local container), and the linter rejects a deliberately broken copy. Each script the stages call was run by hand |
| Status | **Not Executed** (syntax check: Pass) |
| Evidence | Screenshots `04-jenkins-pipeline.png`, `04-jenkins-webhook.png` |
| Corrective action | START-HERE step 14 |

### TC-05 EKS cluster is operational

| | |
| --- | --- |
| Objective | The cluster exists and its nodes are Ready |
| Procedure | `bash infrastructure/eks/create-cluster.sh`, `kubectl get nodes` |
| Expected | Cluster `ACTIVE`, three nodes `Ready` |
| Actual | Not created. The eksctl definition validates against the eksctl 0.234 configuration schema |
| Status | **Not Executed** |
| Evidence | Screenshots `05-eks-cluster.png`, `06-nodes.png` |
| Corrective action | START-HERE step 9 |

### TC-06 All pods Running and Ready

| | |
| --- | --- |
| Objective | Every Deployment is at its desired replica count |
| Procedure | `kubectl -n streamingapp get pods` |
| Expected | 12 pods, all `1/1 Running`, no restarts |
| Actual | Local kind: 12 pods `1/1 Running`, 0 restarts after `helm install` (2 x auth, streaming, admin, chat, frontend; `mongo-0`; `redis`) |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | [evidence/text/local-kind-cluster-state.txt](evidence/text/local-kind-cluster-state.txt); screenshot `07-pods-svc-ingress.png` |
| Corrective action | None |

### TC-07 Services resolve inside the cluster

| | |
| --- | --- |
| Objective | Pods reach each other through Kubernetes DNS |
| Procedure | `helm test streamingapp -n streamingapp` (a pod requests every service's health endpoint by Service name); backends connect to `mongo.streamingapp.svc` |
| Expected | Test phase `Succeeded`; backends log a successful MongoDB connection |
| Actual | Local kind: phase `Succeeded`; all backends connected to MongoDB; chat connected to Redis |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Screenshot `08-helm-release.png` (include the `helm test` output) |
| Corrective action | None |

### TC-08 Ingress routes

| | |
| --- | --- |
| Objective | All five paths resolve to the right service through one host; WebSocket upgrades work; CORS is enforced |
| Procedure | `bash scripts/smoke-test.sh` (checks TC-08a to TC-08f) |
| Expected | `/api/auth`, `/api/streaming`, `/api/admin`, `/api/chat` answer from their own service; `/socket.io` returns HTTP 101; a foreign origin is rejected |
| Actual | Local gateway and local kind (Traefik Ingress): all six checks pass |
| Status | Local: **Pass**. EKS (ALB): **Not Executed** |
| Evidence | [evidence/text/local-kind-smoke-test.txt](evidence/text/local-kind-smoke-test.txt), [local-gateway-smoke-test.txt](evidence/text/local-gateway-smoke-test.txt) |
| Corrective action | None |

### TC-09 Frontend loads

| | |
| --- | --- |
| Objective | The React app is served at `/`, survives a refresh on a client-side route, and its bundle loads |
| Procedure | `scripts/smoke-test.sh` (TC-09a to TC-09c); open the URL in a browser |
| Expected | HTTP 200 for `/`, `/browse` and the JavaScript bundle |
| Actual | Local gateway and kind: pass. Browser check: Not Executed |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Screenshot `09-frontend.png` |
| Corrective action | None |

### TC-10 A new user can register

| | |
| --- | --- |
| Objective | Registration through the public entry point creates an account |
| Procedure | `scripts/smoke-test.sh` (TC-10); register in the browser |
| Expected | HTTP 201, `"success": true` |
| Actual | Local gateway and kind: HTTP 201 |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Screenshot `10-register.png` |
| Corrective action | None |

### TC-11 Login returns a valid JWT

| | |
| --- | --- |
| Objective | Login issues a token that the other services accept |
| Procedure | `scripts/smoke-test.sh` (TC-11a to TC-11d) |
| Expected | HTTP 200 with a three-part token; `/api/auth/verify` 200; admin API 403 for a normal user (token verified, role refused); chat history 200 |
| Actual | Local gateway and kind: all four pass |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Screenshot `10-login.png` |
| Corrective action | None |

### TC-12 Admin uploads a video and a thumbnail

| | |
| --- | --- |
| Objective | An admin can upload through the dashboard; the files land in S3 |
| Procedure | Promote an account (`scripts/make-admin.sh`), upload in the browser; or run `scripts/smoke-test.sh` with `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `SAMPLE_VIDEO`, `SAMPLE_THUMB` |
| Expected | Upload succeeds; objects under `videos/` and `thumbnails/` in the bucket |
| Actual | Not run: needs pods with S3 access. The bucket exists and is empty |
| Status | **Not Executed** |
| Evidence | Screenshot `11-upload.png` |
| Corrective action | START-HERE step 11 |

### TC-13 Uploaded content appears in the catalogue

| | |
| --- | --- |
| Objective | The new video is listed on the browse page |
| Procedure | Open Browse; or `scripts/smoke-test.sh` (TC-13) |
| Expected | The video and its thumbnail are shown |
| Actual | Not run (depends on TC-12) |
| Status | **Not Executed** |
| Evidence | Screenshot `12-catalogue.png` |
| Corrective action | START-HERE step 11 |

### TC-14 Video playback

| | |
| --- | --- |
| Objective | The uploaded video streams from S3 through `streamingService` |
| Procedure | Play it in the browser; or `scripts/smoke-test.sh` (TC-14: range request returns 206, thumbnail 200) |
| Expected | The video plays; HTTP 206 responses |
| Actual | Not run (depends on TC-12) |
| Status | **Not Executed** |
| Evidence | Screenshot `12-playback.png` |
| Corrective action | START-HERE step 11 |

### TC-15 Live chat between two clients

| | |
| --- | --- |
| Objective | A message sent by one client reaches another client in the same room, with two chat replicas |
| Procedure | `scripts/smoke-test.sh` (TC-15: eight rounds, two fresh WebSocket clients per round); two browser tabs |
| Expected | 8 of 8 rounds delivered |
| Actual | Local gateway (2 replicas + Redis): 8 of 8. Local kind (2 replicas + Redis): 8 of 8. Control run on kind with Redis disabled: 2 of 8, which confirms the adapter is what makes it work. Browser check with two tabs: Not Executed |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Screenshot `13-chat-two-tabs.png` |
| Corrective action | None |

### TC-16 Streaming service scales to four replicas

| | |
| --- | --- |
| Objective | `kubectl scale deploy/streaming --replicas=4` results in four Ready pods |
| Procedure | `bash scripts/scale-test.sh` (phase "scale") |
| Expected | 4/4 Ready; no failed requests |
| Actual | Local kind: 4/4 Ready (was 2); 100 probe requests in this phase, 0 failed |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | [evidence/text/local-kind-scale-test.txt](evidence/text/local-kind-scale-test.txt); screenshot `14-scale-4-replicas.png` |
| Corrective action | None |

### TC-17 Rolling update

| | |
| --- | --- |
| Objective | `helm upgrade --set services.auth.tag=1.0.1` replaces the auth pods one by one |
| Procedure | `bash scripts/scale-test.sh` (phase "update"; `--rollback` adds a Helm rollback) |
| Expected | `kubectl rollout status deploy/auth` succeeds; image is `streaming-auth:1.0.1` |
| Actual | Local kind: rollout complete, image `streaming-auth:1.0.1`; rollback to `1.0.0` also complete |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Same report; screenshot `15-rolling-update.png` |
| Corrective action | None |

### TC-18 Availability measured during changes

| | |
| --- | --- |
| Objective | Scaling, the rolling update and pod replacement cause no failed requests |
| Procedure | `scripts/scale-test.sh` probes one endpoint of every service continuously and counts failures per phase |
| Expected | 0 failed requests outside the deliberate MongoDB restart |
| Actual | Local kind: 0 of 610 requests failed across baseline, scale, update, rollback and self-heal. During the deliberate MongoDB restart one streaming request timed out (expected for a single database instance) |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Same report |
| Corrective action | An earlier run reported every request as failed. Cause: a bug in the probe (Windows `curl` exits with an error on `-o /dev/null` in Git Bash although the request succeeded). Fixed; the script now also refuses to continue unless the baseline is clean |

Local traffic went through `kubectl port-forward` and Traefik on a single-node cluster. The ALB
adds target registration and deregistration, which is exactly what the readiness gates and the
`preStop` delay are for. That behaviour is only proven by the EKS run.

### TC-19 Deleted pod is recreated

| | |
| --- | --- |
| Objective | The Deployment self-heals without user impact |
| Procedure | `scripts/scale-test.sh` (phase "selfheal": deletes one streaming pod) |
| Expected | Replacement Ready; desired count restored; no failed requests |
| Actual | Local kind: replacement Ready after 12 s; 0 of 110 requests failed in this phase |
| Status | Local: **Pass**. EKS: **Not Executed** |
| Evidence | Same report; screenshot `16-self-healing.png` |
| Corrective action | None |

### TC-20 MongoDB data persists across a pod restart

| | |
| --- | --- |
| Objective | Data survives the deletion of `mongo-0` |
| Procedure | `scripts/scale-test.sh --mongo`: registers a user, deletes `mongo-0`, logs in as that user |
| Expected | Login succeeds after the restart |
| Actual | Local kind (local-path volume): login succeeded after the restart |
| Status | Local: **Pass**. EKS (EBS gp3 volume): **Not Executed** |
| Evidence | Same report |
| Corrective action | None |

### TC-21 CloudWatch receives metrics

| | |
| --- | --- |
| Objective | Cluster, node and pod metrics arrive in the `ContainerInsights` namespace |
| Procedure | `bash infrastructure/cloudwatch/setup-monitoring.sh`; checks in [monitoring.md](monitoring.md#verify-that-monitoring-works) |
| Expected | Metrics listed for the cluster; dashboard shows data |
| Actual | Not run |
| Status | **Not Executed** |
| Evidence | Screenshot `17-cloudwatch-dashboard.png` |
| Corrective action | START-HERE step 13 |

### TC-22 CloudWatch receives application logs

| | |
| --- | --- |
| Objective | Container logs arrive in `/aws/containerinsights/<cluster>/application` |
| Procedure | Open the log group; `aws logs tail ...` |
| Expected | Log lines from the application pods; retention 7 days |
| Actual | Not run |
| Status | **Not Executed** |
| Evidence | Screenshot `18-cloudwatch-logs.png` |
| Corrective action | START-HERE step 13 |

### TC-23 CloudWatch alarms are configured

| | |
| --- | --- |
| Objective | The alarms exist and can notify |
| Procedure | `aws cloudwatch describe-alarms --alarm-name-prefix streamingapp-`; `set-alarm-state` test |
| Expected | Alarms listed; test notification received |
| Actual | Not run |
| Status | **Not Executed** |
| Evidence | Screenshot `19-cloudwatch-alarms.png` |
| Corrective action | START-HERE step 13 |

### TC-24 ChatOps notifications (optional)

| | |
| --- | --- |
| Objective | Pipeline success and failure messages reach the chat channel |
| Procedure | `bash infrastructure/chatops/setup-chatops.sh --slack`, then `--test` |
| Expected | Two messages in the channel |
| Actual | Not deployed. Template passes `cfn-lint` 1.63; the Lambda handler formatted and "delivered" three sample messages in an offline test with stubbed SSM and webhook |
| Status | **Not Executed** (static checks: Pass) |
| Evidence | Screenshot `20-chatops-notification.png` |
| Corrective action | START-HERE step 15 |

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
| eksctl cluster definition | eksctl 0.234 JSON schema | Pass; an unknown field is rejected |
| Jenkinsfile | Declarative linter, Jenkins 2.580.3 LTS | Pass; a broken copy is rejected |
| ChatOps template | `cfn-lint` 1.63 | Pass |
| CloudWatch dashboard and IAM policy documents | JSON parse after placeholder substitution | Pass |

## Summary

| Status | Tests |
| --- | --- |
| Pass (final) | TC-01 (workstation build), TC-02 |
| Pass locally, EKS run pending | TC-06, 07, 08, 09, 10, 11, 15, 16, 17, 18, 19, 20 |
| Not Executed | TC-03, 04, 05, 12, 13, 14, 21, 22, 23, 24 |
| Fail | none |
| Blocked | none |

## Recording the EKS results

After the deployment:

```bash
REPORT_FILE=docs/evidence/text/eks-smoke-test.txt bash scripts/smoke-test.sh
bash scripts/scale-test.sh --mongo          # writes docs/evidence/text/scale-test-<time>.txt
bash scripts/collect-evidence.sh
```

Then replace each "EKS: Not Executed" above with the real outcome and date, including any
failure. A failed test with an honest corrective action is worth more than an unverified pass.
