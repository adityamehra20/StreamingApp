# START HERE

A step-by-step guide to the manual part of the project, written for a Windows laptop.
Follow the steps in order. Each step says where to work, what to type, what you should see, what
to screenshot, and what to do when it goes wrong.

## Progress so far

| Step | Status |
| --- | --- |
| Code, Dockerfiles, Helm chart, scripts, Jenkinsfile, documentation | Done (in this repository) |
| 1. Tools | Done on this laptop (verify with the commands in step 1) |
| 2. AWS login | Done once; the session expires, so repeat it at the start of each working day |
| 3. Project settings | Done (`config/project.env` exists; add your Docker Hub user) |
| 5. Build and test the images locally | Done, all checks passed |
| 7. Amazon ECR: repositories and images | **Done** |
| 8. Amazon S3 bucket | **Done** |
| 9. EKS cluster | **Done** (2026-12-11) |
| 10. Add-ons, secret, deploy | **Done** |
| 11. Use the application | **Done**: smoke test 18 of 18; browser screenshots taken |
| 12. Scaling and rolling update | **Done**: 0 of 995 requests failed |
| 13. Monitoring and logging | **Done** - confirm the SNS e-mail subscription |
| 14. Jenkins on EC2 | **Done**: webhook build #12, deploy build #13. Academic Jenkins (Part B): **to do** |
| 16. Evidence | Text evidence and app/Jenkins screenshots **done**; AWS console screenshots **to do** |
| 4, 6 (Docker Hub), 15 (ChatOps, optional), 17 (merge and submit), 18 (cleanup) | **To do** |

The EKS cluster and the Jenkins server are running now and cost about 10 to 11 US dollars per day
(see [docs/cost-estimate.md](docs/cost-estimate.md)). Clean up (step 18) when the evaluation is over.

## How to run commands

Everything is typed into **Git Bash**, inside the project folder.

1. Open File Explorer and go to `C:\Users\<you>\StreamingApp`.
2. Right-click an empty area > **Open Git Bash here**. (Windows 11: **Show more options** first.)
   Or open Git Bash from the Start menu and type `cd ~/StreamingApp`.
3. The prompt ends with `StreamingApp (feature/eks-orchestration)`. If it does not, you are in the
   wrong folder.

Paste with **Shift + Insert** (or right-click > Paste). Run the scripts exactly as written,
starting with `bash`, for example `bash scripts/deploy.sh`.

If a command asks `[type yes to continue]`, it is about to create or delete something that costs
money. Type `yes` and press Enter to go on, or anything else to stop.

When something fails, read the last lines of the output first; the scripts say what is wrong and
often what to run instead. Then look in [docs/troubleshooting.md](docs/troubleshooting.md).

---

## Step 1 - Tools

**Needed:** Git, Docker Desktop, AWS CLI v2, kubectl, Helm 3, eksctl, Node.js.

Git, Docker Desktop, the AWS CLI, kubectl and Node.js are installed on this laptop. Helm, eksctl
and kubeconform were downloaded to the folder `C:\Users\<you>\.streamingapp-tools`. Git Bash has
to know about that folder. Run this **once**:

```bash
echo 'export PATH="$PATH:$HOME/.streamingapp-tools"' >> ~/.bashrc
source ~/.bashrc
```

**Check:**

```bash
git --version && docker --version && aws --version && kubectl version --client && helm version --short && eksctl version && node --version
```

**You should see** seven version lines and no "command not found".

<details>
<summary>Setting up another computer from scratch</summary>

Open **PowerShell** and run:

```powershell
winget install Git.Git
winget install Docker.DockerDesktop
winget install Amazon.AWSCLI
winget install Kubernetes.kubectl
winget install Helm.Helm
winget install OpenJS.NodeJS.LTS
```

eksctl: download `eksctl_Windows_amd64.zip` from
<https://github.com/eksctl-io/eksctl/releases/latest>, unzip it, and put `eksctl.exe` in
`C:\Users\<you>\.streamingapp-tools`. Then run the `echo ... >> ~/.bashrc` line above. Restart Git
Bash after installing.
</details>

**If it fails:** `docker: failed to connect` means Docker Desktop is not running. Start it from the
Start menu and wait for the whale icon to stop animating.

---

## Step 2 - Log in to AWS

The command line has its own login. Being signed in to the AWS website is not enough.

```bash
aws login
```

A browser tab opens. Sign in if asked and approve. Back in Git Bash:

```bash
aws sts get-caller-identity --query Arn --output text
aws configure get region
```

**You should see** a line containing your user or role name, and `ap-south-1`.

**Screenshot:** `00-aws-cli.png` (this output; crop the account number if you prefer).

**If it fails:** "session has expired" means you need to run `aws login` again. That is normal
after some hours. If the region is empty: `aws configure set region ap-south-1`.

---

## Step 3 - Project settings

The file `config/project.env` holds the settings every script reads. It is not uploaded to GitHub.

```bash
notepad config/project.env
```

Set `DOCKERHUB_USER=` to your Docker Hub user name (step 6) and check `ALERT_EMAIL=`. Leave the
rest. Save and close.

If the file is missing: `cp config/project.env.example config/project.env`.

---

## Step 4 - Billing alert (5 minutes, do this before step 9)

1. Open <https://console.aws.amazon.com/billing/home#/budgets> and choose **Create budget**.
2. **Use a template** > **Monthly cost budget**.
3. Budget name `streamingapp`, budgeted amount `30`, your e-mail address. **Create budget**.

**You should see** the budget in the list. AWS e-mails you when the month's cost reaches 85 % and
100 % of the amount.

---

## Step 5 - Build and test the images (already done; repeat after code changes)

```bash
bash scripts/build-images.sh
bash scripts/test-images.sh
```

**You should see** `Built 5 image(s) with tag 1.0.0`, then a table of checks ending with
`Failed checks: 0` and `Images validated`. Three checks say `SKIP`: they need S3 and run later.

**Screenshot:** `01-docker-images.png`: run `docker images` and capture the five `streaming-`
lines.

**If it fails:** `port is already allocated` means something else uses port 8080. Run
`GATEWAY_PORT=8090 bash scripts/test-images.sh`.

---

## Step 6 - Docker Hub

1. Create an account at <https://hub.docker.com> if you do not have one.
2. Click your avatar > **Account settings** > **Personal access tokens** > **Generate new token**.
   Description `streamingapp`, access **Read & Write**. Copy the token.
3. In Git Bash:
   ```bash
   docker login -u YOUR_DOCKERHUB_USER
   ```
   Paste the token as the password (nothing is shown while you paste) and press Enter.
4. Make sure `DOCKERHUB_USER` is set in `config/project.env` (step 3), then:
   ```bash
   bash scripts/push-dockerhub.sh
   ```

**You should see** `Published to Docker Hub` and five links.

**Do next:**

- Open `README.md` in an editor and replace `DOCKERHUB_USER` in the "Docker Hub images" table with
  your user name. Delete the "Not published yet" note above the table.
- Paste the five links into `docs/submission/submission.txt`.
- `bash scripts/render-manifests.sh` (puts your user name into the manifests in `kubernetes/`).

**Screenshot:** `03-dockerhub-images.png`: hub.docker.com > Repositories.

**If it fails:** `denied: requested access to the resource is denied` means the login did not work
or `DOCKERHUB_USER` is not your user name.

---

## Step 7 - Amazon ECR (already done)

For reference, or to repeat:

```bash
bash infrastructure/ecr/create-repos.sh
bash scripts/push-ecr.sh
bash scripts/push-ecr.sh --tag 1.0.1 --service auth
```

**You should see** a table with the five repositories and their tag, ending with
`All images are in Amazon ECR`. A yellow warning about the "OS credential store" is expected on
Windows and harmless.

**Screenshot:** `02-ecr-repositories.png`: AWS console > search "ECR" > **Elastic Container
Registry** > **Repositories** (make sure the region at the top right is **Mumbai**).

---

## Step 8 - Amazon S3 bucket (already done)

```bash
bash infrastructure/s3/create-bucket.sh
```

**You should see** `Bucket ready: s3://streamingapp-media-...`.

---

## Step 9 - Create the EKS cluster (20 minutes, starts the meter)

From here on AWS charges by the hour. Do step 4 first.

```bash
bash infrastructure/eks/create-cluster.sh --plan
```

Read the summary. Nothing is created yet. When you are ready:

```bash
bash infrastructure/eks/create-cluster.sh
```

Type `yes`. Leave the window open; eksctl prints progress for 15 to 20 minutes.

**You should see** at the end three lines from `kubectl get nodes` with STATUS `Ready`, and
`Cluster is ready`.

**Check:**

```bash
kubectl get nodes -o wide
```

**Screenshots:** `05-eks-cluster.png` (AWS console > EKS > Clusters > `streamingapp-eks`),
`06-nodes.png` (the `kubectl get nodes -o wide` output).

**If it fails:**

- Credentials error: run `aws login`, then the same command again. It continues where it stopped.
- `AlreadyExistsException` for a CloudFormation stack: a previous attempt left pieces behind.
  Run `eksctl delete cluster --name streamingapp-eks --region ap-south-1 --wait`, then start again.
- A quota error ("vCPU limit"): new accounts have low limits. AWS console > Service Quotas > EC2 >
  "Running On-Demand Standard instances" > request 16. Or set `NODE_COUNT=2` in
  `config/project.env` and scale up later.

---

## Step 10 - Add-ons, secret, deploy (15 minutes)

```bash
bash infrastructure/eks/install-addons.sh
```

**You should see** `aws-load-balancer-controller 2/2` and `Add-ons installed`.

```bash
bash scripts/create-secrets.sh
```

**You should see** `Secret streamingapp-secrets created` and three key names (no values).

```bash
bash scripts/deploy.sh
```

This installs the Helm chart, waits for the load balancer, and installs once more with the public
address. It takes 5 to 10 minutes.

**You should see** a list of Deployments, all `2/2`, and
`StreamingApp is reachable at http://k8s-streaming-....elb.amazonaws.com`. **Copy that address.**

**Check:**

```bash
kubectl -n streamingapp get pods
kubectl get pods,svc,ingress -A
helm list -n streamingapp
helm test streamingapp -n streamingapp
```

Twelve pods, all `1/1 Running`. `helm test` ends with `Phase: Succeeded`.

**Screenshots:** `07-pods-svc-ingress.png` (`kubectl get pods,svc,ingress -A`),
`08-helm-release.png` (`helm list`, `helm history streamingapp -n streamingapp`, `helm test`).

**If it fails:** look up the pod status in [docs/troubleshooting.md](docs/troubleshooting.md).
The usual ones: `ImagePullBackOff` (image or tag missing in ECR), Ingress without an address
(run `install-addons.sh` again and read its output), and a browser that times out during the
first three minutes (the load balancer is still starting).

---

## Step 11 - Use the application

### 11a. Automatic check

```bash
bash scripts/smoke-test.sh
```

**You should see** `Failed checks: 0`.

### 11b. In the browser

Open the address from step 10 (it starts with `http://`, not `https://`).

1. **Register**: on the sign-in page click *Sign Up*, enter a name, an e-mail address and a
   password. Screenshot `10-register.png`.
2. **Log in** (*Sign In*) with that account. Screenshot `10-login.png` and `09-frontend.png`.
3. **Make yourself admin.** In Git Bash:
   ```bash
   bash scripts/make-admin.sh your-email@example.com
   ```
   Then **log out and log in again** in the browser. *Admin Studio* appears in the header.
4. **Upload**: *Admin Studio* > *Upload Video*. Choose a small `.mp4` (a few MB) and an image,
   fill in title, description and genre, click *Upload Video*. Wait for "Video uploaded
   successfully!". Screenshot `11-upload.png`.
5. **Browse and play**: go to *Browse*, the video is listed (screenshot `12-catalogue.png`).
   Click it and let it play for a few seconds (screenshot `12-playback.png`).
6. **Chat in two tabs**: keep the video open and open the chat panel. Open a **private/incognito
   window**, register a second account there, open the same video and its chat. Send a message
   from each side; both windows show both messages. Put the windows side by side and take
   screenshot `13-chat-two-tabs.png`.

### 11c. Record the result

```bash
REPORT_FILE=docs/evidence/text/eks-smoke-test.txt \
ADMIN_EMAIL=your-email@example.com ADMIN_PASSWORD='your-password' \
SAMPLE_VIDEO=C:/path/to/small.mp4 SAMPLE_THUMB=C:/path/to/picture.jpg \
bash scripts/smoke-test.sh
```

With the admin account and sample files the three upload and playback checks run as well. Write
paths with forward slashes (`C:/Users/...`).

**If it fails:**

- Login says "error", the API returns 500: the address in the browser is not the one the
  application was configured with. Run `bash scripts/deploy.sh` again.
- Upload fails: see "Upload fails" in the troubleshooting guide (bucket name or pod permissions).
- No small video at hand: record a five-second clip with your phone, or use any short `.mp4`.

---

## Step 12 - Scaling and rolling update demonstration (10 minutes)

The second version of the auth image (`1.0.1`) is already in ECR.

```bash
bash scripts/scale-test.sh --mongo
```

It prints what it does: scales `streaming` to 4, rolls `auth` to `1.0.1`, deletes a pod, restarts
MongoDB, and measures availability the whole time.

**You should see** every line in the STEP table marked `PASS`, and an availability table with `0`
in the FAILED column for the phases `scale`, `update` and `selfheal`. A failure or two in
`mongo-restart` is expected and explained in the report.

If a step fails, that is a real result. Do not rerun until it passes without understanding why:
note it in `docs/test-results.md`, look up the cause, fix it, then run again.

**Screenshots while it runs or right after:**

```bash
kubectl -n streamingapp get deploy streaming
kubectl -n streamingapp get pods -l app.kubernetes.io/component=streaming
kubectl -n streamingapp rollout history deploy/auth
```

`14-scale-4-replicas.png`, `15-rolling-update.png`, `16-self-healing.png`, and the final report
table as `16b-availability.png`. The report is also saved under `docs/evidence/text/`.

To show the manual commands separately for a screenshot:

```bash
kubectl -n streamingapp scale deploy/streaming --replicas=4
kubectl -n streamingapp rollout status deploy/streaming
kubectl -n streamingapp rollout status deploy/auth
```

---

## Step 13 - Monitoring and logging (10 minutes, then wait 15)

```bash
bash infrastructure/cloudwatch/setup-monitoring.sh
```

**You should see** `cloudwatch-agent` and `fluent-bit` pods `Running`, a list of alarms, and
`Monitoring is configured` with three links. If you set `ALERT_EMAIL`, confirm the e-mail from
AWS ("Confirm subscription").

Wait 10 to 15 minutes, click around in the application to produce some traffic, then open the
dashboard link.

**Check** with the table in
[docs/monitoring.md](docs/monitoring.md#verify-that-monitoring-works).

**Screenshots:** `17-cloudwatch-dashboard.png` (CloudWatch > Dashboards > `streamingapp-overview`),
`18-cloudwatch-logs.png` (CloudWatch > Log groups >
`/aws/containerinsights/streamingapp-eks/application` > open a stream),
`19-cloudwatch-alarms.png` (CloudWatch > Alarms > All alarms, search `streamingapp`).

**If it fails:** the script stops with the AWS error message. If a graph stays empty after 20
minutes, see "Things to confirm on the first run" in the monitoring guide and note what you found.

---

## Step 14 - Jenkins (45 minutes)

Full instructions: [docs/jenkins-setup.md](docs/jenkins-setup.md). Short version:

1. **Push your work first** (step 17a), so Jenkins can read the Jenkinsfile from GitHub.
2. Launch Jenkins:
   ```bash
   bash infrastructure/jenkins/launch-ec2.sh
   ```
   Note the **Jenkins URL** and the **Webhook URL** it prints. Wait five minutes.
3. Configure Jenkins without clicking through the setup wizard (plugins, pipeline job for the
   branch you are on, GitHub webhook; needs `gh auth login`):
   ```bash
   bash infrastructure/jenkins/configure-jenkins.sh
   bash infrastructure/jenkins/configure-jenkins.sh --password   # log in as admin with this
   bash infrastructure/jenkins/configure-jenkins.sh --build      # first build
   ```
   The first build registers the parameters and the push trigger. Change the admin password after
   logging in. (Manual alternative: wizard, job and webhook as in Part A of the Jenkins guide.)
4. Allow deployments: `bash infrastructure/eks/grant-jenkins-access.sh`
5. Change something small (for example a line in `README.md`), commit and push. A build starts by
   itself. Then start one build by hand with **DEPLOY_TO_EKS** ticked.
6. Academic Jenkins: create the job `streamingapp-<your-name>` there as described in Part B of the
   Jenkins guide and run it once.

**You should see** a build with all stages green on your Jenkins, started "by GitHub push", and a
new tag such as `1.0.2` in the ECR repositories.

**Screenshots:** `04-jenkins-pipeline.png`, `04-jenkins-webhook.png`, `04-jenkins-ec2.png`,
`04-jenkins-credentials.png`, `04-jenkins-academic.png`.

**If it fails:** the table at the end of the Jenkins guide lists the common causes. The first
build is the slowest (about 10 minutes) because nothing is cached.

---

## Step 15 - ChatOps (optional, 15 minutes)

Slack: create an incoming webhook for a channel, then

```bash
bash infrastructure/chatops/setup-chatops.sh --slack
```

and paste the webhook URL at the hidden prompt. Telegram and e-mail variants:
[docs/chatops.md](docs/chatops.md).

**You should see** two test messages in the channel. From now on every Jenkins build reports its
result there.

**Screenshot:** `20-chatops-notification.png`.

If this does not work, skip it. Nothing else depends on it.

---

## Step 16 - Collect evidence and update the documents

```bash
bash scripts/collect-evidence.sh
```

Then go through [docs/evidence/README.md](docs/evidence/README.md) and make sure every screenshot
exists in `docs/evidence/screenshots/` with the listed name. Look at each one again: no passwords,
tokens or keys.

Update the documents so they describe what really happened:

- `docs/test-results.md`: replace each "EKS: Not Executed" with the real result and date.
- `docs/requirements-traceability.md`: update the Status column.
- `README.md`: "Current status" table, test summary, Docker Hub links.

Then work through [docs/submission/final-checklist.md](docs/submission/final-checklist.md).

---

## Step 17 - Commit, push, submit

### 17a. Push the branch (do this before step 14)

```bash
git status                                   # shows what changed
git add -A
git commit -m "docs: add deployment evidence and results"     # only if there is something new
git push -u origin feature/eks-orchestration
```

The first push may open a browser window to sign in to GitHub.

### 17b. Keep the fork in sync with the original repository

```bash
git fetch upstream
git checkout main
git merge upstream/main
git push origin main
git checkout feature/eks-orchestration
git merge main
```

`Already up to date` is the normal answer when upstream has not changed. On GitHub the same is
done with the **Sync fork** button on the fork's main page.

### 17c. Put the work on `main`

On GitHub: your fork > **Pull requests** > **New pull request**. Set **base repository** to
*your fork* (not UnpredictablePrashant) and base `main`, compare `feature/eks-orchestration`.
Create the pull request and **Merge** it.

Or from Git Bash:

```bash
git checkout main
git merge feature/eks-orchestration
git push origin main
```

### 17d. Check that the repository is public

Open `https://github.com/<your-user>/StreamingApp` in a private browser window. You should see the
README with its diagrams without logging in. If not: Settings > General > Danger Zone > Change
visibility > Public.

**Screenshot:** `00-github-fork.png`.

### 17e. Submit

1. Open `docs/submission/submission.txt`, fill in your name, the date and the Docker Hub links.
2. Check that the repository link in it opens your fork.
3. Upload that file (or a Word or PDF copy of it) through Vlearn.

---

## Step 18 - Clean up when the evaluation is over

Until then the cluster costs money every hour. See "When is it safe to tear down?" in
[docs/cost-estimate.md](docs/cost-estimate.md#cleanup).

```bash
bash scripts/cleanup.sh              # shows what exists, deletes nothing
bash scripts/cleanup.sh --all        # deletes everything after you type yes
bash scripts/cleanup.sh              # should now show nothing
```

To stop most of the cost but keep the images and the bucket for a quick redeployment:

```bash
bash scripts/cleanup.sh --app --monitoring --jenkins --cluster
```

The next day, check **Billing > Bills** in the AWS console.

---

## Quick reference

| I want to | Command |
| --- | --- |
| See the application address | `kubectl -n streamingapp get ingress streamingapp` |
| See all pods | `kubectl -n streamingapp get pods` |
| Read a service's log | `kubectl -n streamingapp logs deploy/auth --tail 50` |
| Redeploy after a change | `bash scripts/deploy.sh` |
| Run all checks | `bash scripts/smoke-test.sh` |
| Reconnect kubectl after a restart | `aws login`, then `aws eks update-kubeconfig --name streamingapp-eks --region ap-south-1` |
| See what is running in AWS | `bash scripts/cleanup.sh` |
