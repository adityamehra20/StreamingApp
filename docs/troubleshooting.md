# Troubleshooting

Start with the three commands that explain most problems:

```bash
kubectl -n streamingapp get pods                      # which pod is unhealthy
kubectl -n streamingapp describe pod <pod>            # why (read the Events at the bottom)
kubectl -n streamingapp logs <pod> --previous         # what the process said before it stopped
```

## Local tooling (Windows)

| Symptom | Cause and fix |
| --- | --- |
| `Your session has expired. Please reauthenticate using 'aws login'` | The command-line session is separate from the browser console. Run `aws login` in a terminal and approve in the browser |
| `error storing credentials ... The stub received bad data` during `docker login` to ECR | The Windows Credential Manager cannot hold the long ECR token. `scripts/push-ecr.sh` detects this and uses a temporary Docker config for the push. For a manual push, use the script |
| `bash: ./scripts/x.sh: Permission denied` | Run scripts as `bash scripts/x.sh` |
| `$'\r': command not found` | A script was saved with Windows line endings. `git checkout -- scripts` restores them (`.gitattributes` enforces LF) |
| A path such as `/aws/containerinsights/...` turns into `C:/Program Files/Git/aws/...` | Git Bash path conversion. Run `export MSYS_NO_PATHCONV=1` first. The project scripts do this already |
| `curl` reports exit code 23 with `-o /dev/null` in Git Bash | Same cause. Use `-o NUL` in Git Bash, or the project scripts |
| `failed to connect to the docker API` | Docker Desktop is not running |
| `helm: command not found`, `eksctl: command not found` | Add the tools folder to `PATH` (START-HERE step 1) |
| eksctl cannot find credentials although `aws sts get-caller-identity` works | `eval "$(aws configure export-credentials --format env)"` exports the session for tools that do not read it themselves |

## Images

| Symptom | Cause and fix |
| --- | --- |
| `ImagePullBackOff` / `ErrImagePull` | `kubectl describe pod` shows the image name. Wrong registry or tag: check `aws ecr describe-images --repository-name streaming-auth`. Placeholder still in the name: pass `--set global.imageRegistry=...` or use `scripts/deploy.sh` |
| `no matching manifest for linux/amd64` | The image was built on an ARM machine without `--platform linux/amd64`. `scripts/build-images.sh` always sets it |
| Frontend calls `http://localhost:3001` in the browser | The image was built with the development build arguments (`docker compose build`). Build with `scripts/build-images.sh`, which uses the same-origin defaults |
| `npm ci` fails with "lock file out of sync" | `package.json` was changed without updating `package-lock.json`. Run `npm install --package-lock-only` in that service |

## Pods

| Symptom | Cause and fix |
| --- | --- |
| `Init:0/1` for a long time | The init container is waiting for MongoDB (or Redis). Check `kubectl -n streamingapp get pod mongo-0` |
| `mongo-0` is `Pending` | The volume claim is not bound: `kubectl -n streamingapp describe pvc data-mongo-0`. On EKS the `gp3` StorageClass or the EBS CSI add-on is missing (`infrastructure/eks/install-addons.sh`) |
| `CreateContainerConfigError` | The Secret `streamingapp-secrets` does not exist or lacks a key. Run `scripts/create-secrets.sh` |
| `CrashLoopBackOff` with `MongoServerError: Authentication failed` | The Secret was recreated after MongoDB had been initialised with a different password. Either restore the old Secret, or delete the data and start clean: `scripts/cleanup.sh --app`, then `create-secrets.sh` and `deploy.sh` |
| `CrashLoopBackOff` in chat with `Failed to initialise Redis adapter` | Redis is not reachable: `kubectl -n streamingapp get pods -l app.kubernetes.io/component=redis` |
| `OOMKilled` | Raise `services.<name>.resources.limits.memory` |
| Pods stay `Pending`, events say `Too many pods` or `Insufficient cpu` | The nodes are full. A `t3.medium` holds 17 pods. Scale the node group: `eksctl scale nodegroup --cluster streamingapp-eks --name app-nodes --nodes 4` |
| Pod is `Running` but `0/1` and has a readiness gate | The ALB has not marked the target healthy yet. See the load balancer section |
| A pod behind the ALB has no readiness gate (`READINESS GATES <none>`) | The gate is only injected into pods created after the ALB target groups exist, so pods from the very first `helm install` have none (seen on this project's EKS run for the frontend). Any rollout fixes it: `kubectl -n streamingapp rollout restart deploy/frontend` |

## Ingress and load balancer

| Symptom | Cause and fix |
| --- | --- |
| Ingress has no `ADDRESS` after several minutes | `kubectl -n kube-system logs deploy/aws-load-balancer-controller --tail 50`. Usual causes: the controller is not installed, its Pod Identity association is missing, or the subnets lack the `kubernetes.io/role/elb` tag (eksctl sets it) |
| Address exists but the browser times out | A new ALB needs 2 to 3 minutes. Then check the target groups in EC2 > Target Groups |
| `503 Service Temporarily Unavailable` | No healthy target. The health check path is wrong or the pods are not Ready: `kubectl -n streamingapp get svc auth-svc -o yaml` must show the `healthcheck-path` annotation |
| `404` from the ALB | No rule matched; check `kubectl -n streamingapp describe ingress streamingapp` |
| API paths return the React page | The path rules are out of order; `/` must be the last entry in `ingress.paths` |
| Refreshing `/browse` returns 404 | The frontend image is old (no SPA fallback). Rebuild and redeploy the frontend |

## Application behaviour

| Symptom | Cause and fix |
| --- | --- |
| Login or register fails; the API answers HTTP 500 and the pod log says `Not allowed by CORS` | `CLIENT_URLS` does not contain the address in the browser bar. `kubectl -n streamingapp get configmap streamingapp-config -o jsonpath='{.data.CLIENT_URLS}'`. Run `scripts/deploy.sh` again, or `helm upgrade ... --reuse-values --set config.publicUrl=http://<address>` |
| It works on the ALB name but not on my own domain | Same cause. Deploy with `PUBLIC_URL=https://your.domain` |
| Admin menu is missing | The account is not an admin: `scripts/make-admin.sh <email>`, then log out and in again (the role is inside the token) |
| Upload fails with `AWS_S3_BUCKET is not configured` | `config.s3Bucket` is empty; `scripts/deploy.sh` sets it from `config/project.env` |
| Upload fails with `AccessDenied` or `Could not load credentials` | The pod has no IAM role: `eksctl get podidentityassociation --cluster streamingapp-eks --region ap-south-1` must list `streamingapp/streamingapp`. Re-run `install-addons.sh`, then restart the pods: `kubectl -n streamingapp rollout restart deploy/admin deploy/streaming` |
| Upload of a large file is cut off | Files are staged in a 2 GiB temporary volume in the admin pod; raise `services.admin.extraVolumes[0].emptyDir.sizeLimit` |
| Video does not play, thumbnail is broken | `kubectl -n streamingapp logs deploy/streaming --tail 50`. Usually S3 permissions (above) or the object is missing in the bucket |
| Chat shows "connecting" forever | Browser console: a failed WebSocket to `/socket.io/`. Run `scripts/smoke-test.sh`; TC-08e checks the upgrade. Behind another proxy, WebSocket upgrades must be allowed |
| Chat messages reach only some viewers | Redis is disabled or down while chat has more than one replica. The output of `kubectl -n streamingapp logs deploy/chat` must contain "Redis adapter enabled" |
| Chat stops after a deployment | The page reconnected but did not rejoin its room (known limitation). Close and reopen the chat panel |
| Forgot password does nothing | Known limitation: the application has no e-mail delivery |

## Rollouts

| Symptom | Cause and fix |
| --- | --- |
| `kubectl rollout status` hangs | The new pods never become Ready. `kubectl -n streamingapp get pods`, then `describe` the new pod. The old pods keep serving because of `maxUnavailable: 0` |
| The new tag does not exist | `ImagePullBackOff` on the new pod. Publish the image, or roll back: `helm rollback streamingapp -n streamingapp` |
| `helm upgrade` fails with `another operation is in progress` | A previous Helm run was interrupted: `helm rollback streamingapp -n streamingapp` |
| Replica count jumped back after `helm upgrade` | The release values still say 2. Pass `--set services.streaming.replicas=4` with the upgrade |
| `kubectl scale` is undone within seconds | An HPA manages that Deployment. Deploy without `--hpa` for the manual demonstration |
| `scale-test.sh` stops with "Baseline is not clean" | The probe could not reach the application before any change was made. Fix the deployment (or the URL) first; nothing was modified |
| Local stack or Jenkins "Validate images": chat test fails with `websocket error (Unexpected server response: 502)` | Nginx in the local gateway took both chat replicas out of rotation while they were starting. Fixed in `infrastructure/local/gateway.conf` (`max_fails=0`); update your checkout |

## Jenkins

See [jenkins-setup.md](jenkins-setup.md#troubleshooting).

## Monitoring

See [monitoring.md](monitoring.md#operational-troubleshooting).

## Cleanup problems

| Symptom | Cause and fix |
| --- | --- |
| `eksctl delete cluster` fails on the VPC | A load balancer or its security group still exists in the VPC. Delete leftover load balancers in EC2 > Load Balancers (name starts with `k8s-`), then run the command again |
| A CloudFormation stack is `DELETE_FAILED` | Open the stack's Events tab to see which resource is blocking, remove it by hand, then delete the stack again |
| Volumes in state `available` after cleanup | A persistent volume that was not released. Delete it in EC2 > Volumes after checking the `kubernetes.io/created-for/pvc/name` tag |
