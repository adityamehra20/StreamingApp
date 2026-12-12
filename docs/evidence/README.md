# Evidence checklist

Evidence for the submission lives here:

- `docs/evidence/text/` - command outputs saved by `scripts/collect-evidence.sh`,
  `scripts/smoke-test.sh` and `scripts/scale-test.sh`. Real outputs, account ID masked.
- `docs/evidence/screenshots/` - screenshots you take by hand, using the file names below.

**Rules**

- Only real screenshots of your own environment. No mock-ups, no edited results.
- Before saving, check that the picture shows **no** passwords, access keys, tokens, webhook URLs
  or the Jenkins admin password. Crop or blur the 12-digit AWS account ID and your e-mail address
  if you do not want them public. The repository is public.
- Windows: **Win + Shift + S** selects an area; the Snipping Tool then lets you save it as PNG.
- Make the terminal wide enough that table columns do not wrap, and include the command you typed.

## Already captured as text

| File | Content |
| --- | --- |
| `text/02-ecr-repositories.txt`, `text/02-ecr-images-*.txt` | The five ECR repositories and their image tags |
| `text/03-s3-bucket*.txt` | Media bucket: public access block and encryption |
| `text/local-gateway-smoke-test.txt` | Smoke test against the local gateway stack |
| `text/local-kind-smoke-test.txt` | Smoke test through an Ingress on the local kind cluster |
| `text/local-kind-scale-test.txt` | Scaling, rolling update, rollback, self-healing and MongoDB restart on kind, with availability |
| `text/local-kind-cluster-state.txt` | Objects and Helm history of the local kind cluster |
| `text/04-jenkins-builds.txt`, `text/04-jenkins-webhook.txt` | Jenkins build list (build #12 "Started by GitHub push", #13 deployed `1.0.13`) and the GitHub webhook |
| `text/05-eks-cluster.txt`, `text/05-eks-addons.txt` | EKS cluster `streamingapp-eks` (Active) and its add-ons |
| `text/06-nodes.txt` | The three worker nodes, all `Ready` |
| `text/07-pods-svc-ingress-all.txt`, `text/07-app-namespace.txt` | `kubectl get pods,svc,ingress -A` and every object in the `streamingapp` namespace |
| `text/08-helm-release.txt`, `text/08-helm-history.txt` | Helm release and its revision history |
| `text/09-smoke-test-eks.txt` | Smoke test through the EKS Ingress (ALB) |
| `text/15-rollout-history-auth.txt` | Rollout history of the `auth` Deployment |
| `text/17-cloudwatch-log-groups.txt`, `text/19-cloudwatch-alarms.txt` | Container Insights log groups and the CloudWatch alarms |
| `text/scale-test-20261212-022220.txt` | Scaling, rolling update, rollback, self-healing and MongoDB restart on EKS, with availability |

The `local-*` files are pre-validation on a local cluster; all other files come from the EKS deployment.

## Screenshots to take

`[x]` = saved in `screenshots/`, `[~]` = partly done, `[ ]` = still to do. The AWS console shots need your own console login.

| # | File name (`screenshots/`) | When | What to show, and how |
| ---: | --- | --- | --- |
| 1 | `00-github-fork.png` | Any time | [x] Your fork's main page on GitHub, with "forked from UnpredictablePrashant/StreamingApp" under the name |
| - | `00-aws-cli.png` | START-HERE step 2 | [ ] Terminal: `aws --version` and `aws sts get-caller-identity --query Arn` (crop the account ID if you wish) |
| - | `01-docker-images.png` | Step 5 | [ ] Terminal: `docker images` showing the five `streaming-*` images with tag `1.0.0` |
| 2 | `02-ecr-repositories.png` | Step 7 | [ ] AWS console > **Elastic Container Registry** > Private registry > **Repositories**: the five `streaming-*` repositories. A second shot inside `streaming-auth` showing tags `1.0.0` and `1.0.1` is useful |
| 3 | `03-dockerhub-images.png` | Step 6 | [ ] hub.docker.com > **Repositories**: the five `streaming-*` repositories. Optionally one repository's **Tags** tab |
| 4 | `04-jenkins-pipeline.png` | Step 14 | [x] Saved, plus `04-jenkins-pipeline-build13-deploy.png` and `04-jenkins-build13-console.png` (build #13 deploying `1.0.13`). Jenkins > job `streamingapp` > a successful build > **Pipeline Overview** (or Stage View) with all stages green |
| - | `04-jenkins-webhook.png` | Step 14 | [~] Jenkins side saved as `04-jenkins-webhook-build.png` ("Started by GitHub push"); the GitHub **Recent Deliveries** shot is still to do. GitHub > fork > Settings > Webhooks > the webhook > **Recent Deliveries** with a green tick; and the Jenkins build page saying "Started by GitHub push" |
| - | `04-jenkins-ec2.png` | Step 14 | [ ] AWS console > EC2 > Instances: `streamingapp-jenkins` running |
| - | `04-jenkins-credentials.png` | Step 14 | [ ] Jenkins > Manage Jenkins > Credentials: the list with IDs only (never open a credential) |
| - | `04-jenkins-academic.png` | Step 14 | [ ] The academic Jenkins: your job's build result page |
| 5 | `05-eks-cluster.png` | Step 9 | [ ] AWS console > **EKS** > Clusters > `streamingapp-eks`: status Active, Kubernetes version. A second shot of the **Compute** tab (node group) and **Add-ons** tab is useful |
| 6 | `06-nodes.png` | Step 9 | [x] Terminal: `kubectl get nodes -o wide` with three nodes `Ready` |
| 7 | `07-pods-svc-ingress.png` | Step 10 | [x] Saved, plus `07b-app-namespace.png`. Terminal: `kubectl get pods,svc,ingress -A` (the exact command from the guide). Everything `Running`. If it does not fit, take two shots (`07a-`, `07b-`) |
| 8 | `08-helm-release.png` | Step 10 | [x] Terminal: `helm list -n streamingapp`, `helm history streamingapp -n streamingapp` and `helm test streamingapp -n streamingapp` |
| 9 | `09-frontend.png` | Step 11 | [x] Browser: the landing page, with the load balancer address visible in the address bar |
| 10 | `10-register.png`, `10-login.png` | Step 11 | [x] Browser: the success state after registering; then the browse page after logging in (your name or the profile menu visible) |
| 11 | `11-upload.png` | Step 11 | [x] Browser: admin dashboard showing "Video uploaded successfully!" or the video in the management list. Optional: S3 console showing the objects under `videos/` and `thumbnails/` |
| 12 | `12-catalogue.png`, `12-playback.png` | Step 11 | [x] Browser: the uploaded video on the browse page; then the player with the video playing (progress bar past 0:00) |
| 13 | `13-chat-two-tabs.png` | Step 11 | [x] Two browser windows side by side on the same video, the same chat messages visible in both. Use two different accounts (one in a private window) so the sender names differ |
| 14 | `14-scale-4-replicas.png` | Step 12 | [x] Covered by `14-16-scale-update-selfheal.png` (scale-test output on EKS). Terminal: `kubectl -n streamingapp get deploy streaming` showing `4/4`, and `kubectl -n streamingapp get pods -l app.kubernetes.io/component=streaming` with four `Running` pods |
| 15 | `15-rolling-update.png` | Step 12 | [x] Covered by `14-16-scale-update-selfheal.png` (scale-test output on EKS). Terminal: the `helm upgrade ... --set services.auth.tag=1.0.1` step, `kubectl -n streamingapp rollout status deploy/auth` ("successfully rolled out") and `kubectl -n streamingapp rollout history deploy/auth` |
| 16 | `16-self-healing.png` | Step 12 | [x] Covered by `14-16-scale-update-selfheal.png` (scale-test output on EKS). Terminal: the `kubectl delete pod` line followed by `kubectl get pods` showing the replacement with a small AGE. The availability table at the end of `scale-test.sh` is the strongest evidence; capture it as `16b-availability.png` |
| 17 | `17-cloudwatch-dashboard.png` | Step 13 | [ ] AWS console > CloudWatch > Dashboards > `streamingapp-overview` with data in the graphs (wait 10 to 15 minutes after setup). Optional: Container Insights > the cluster view |
| 18 | `18-cloudwatch-logs.png` | Step 13 | [ ] CloudWatch > Log groups > `/aws/containerinsights/streamingapp-eks/application` > a log stream of an application pod, or a Logs Insights query result |
| 19 | `19-cloudwatch-alarms.png` | Step 13 | [~] CLI view saved as `19-cloudwatch-alarms-cli.png`; the console shot is still to do. CloudWatch > Alarms > All alarms, filtered by `streamingapp-` |
| 20 | `20-chatops-notification.png` | Step 15 (optional) | [ ] The Slack or Telegram channel showing the success and failure messages; or the e-mail notification |

The numbers 1 to 20 match the evidence list in the project brief.

## Additional captured screenshots

These genuine AWS and application screenshots were added to this folder:

- CloudWatch: `Cloud Watch.png`, `Cloud Watch Container Insights.png`,
  `Cloud Watch Alarms.png`, `StreamingApp on EKS.png`
- EC2 and storage: `EC2 Instances.png`, `EC2  Security Groups.png`,
  `EC2 Auto Scaling.png`, `ECR.png`, `S3.png`
- EKS: `EKS.png`, `EKS clusters.png`, `EKS Compute.png`, `EKS Resourses.png`
- Jenkins: `Jenkins.png`, `Jeniks stages.png`, `Jenkins CI CD.png`, `Jenkins Console.png`
- Docker and terminal: `Docker Images.png`, `Terminal Output.png`
- Application: `Streaming URL.png`, `Login.png`, `Webpage_Browse.png`,
  `Webpage_Registration success.png`, `Admin page.png`
- SNS confirmation: `AWS Notification - Subscription Confirmation.png`

## Refreshing the text evidence

```bash
REPORT_FILE=docs/evidence/text/09-smoke-test-eks.txt bash scripts/smoke-test.sh
bash scripts/scale-test.sh --mongo
bash scripts/collect-evidence.sh
```

`collect-evidence.sh` writes the cluster, node, pod, Helm, CloudWatch and ECR listings.
Check the files once more for anything you do not want public, then commit:

```bash
git add docs/evidence
git commit -m "docs: add EKS deployment evidence"
```

## Showing the screenshots in the README

After the screenshots are committed you can add a short gallery to the README, for example:

```markdown
![Pods, services and ingress](docs/evidence/screenshots/07-pods-svc-ingress.png)
```
