# Jenkins setup

The pipeline is defined once, in the [Jenkinsfile](../Jenkinsfile). It can run on two Jenkins
servers.

## Two Jenkins servers, one pipeline

The graded project gives you a shared academic Jenkins **and** asks you to install Jenkins on an
EC2 instance. They are used for different things, so nothing is duplicated:

| | Your Jenkins on EC2 | Academic Jenkins (shared) |
| --- | --- | --- |
| Role | The real CI/CD server of this project | A second run of the same pipeline on the provided infrastructure |
| AWS access | IAM role of the instance, no stored keys | **None stored** |
| What runs | Everything: build, test, push to ECR and Docker Hub, deploy to EKS, notify | Checkout, code checks, image build and validation, Helm validation |
| Result | Green build with images in ECR | Yellow (UNSTABLE) build: the pipeline detects that no AWS identity is available, skips the ECR stages and says so |
| Trigger | GitHub webhook | "Build Now", or the webhook if you add one |

Why no AWS keys on the academic server: its login is shared by the whole batch. Anyone who can log
in can use, and with a pipeline step read, any credential stored there. Storing your AWS keys on it
would hand your account to everyone with that login.

If your instructor requires images to be pushed **from the academic Jenkins**, do it safely:
create an IAM user with only the ECR part of `infrastructure/iam/jenkins-ci-policy.json.tpl`,
store its key as a "Username with password" credential, put the credential ID in the
`AWS_CREDENTIALS_ID` build parameter, and delete the access key in IAM as soon as the build has
been graded.

Rules for the shared server: create only your own job, name it after yourself, do not change
global configuration, plugins or other people's jobs. The server's address and login are in the
project brief; do not copy them into this repository.

## Part A: Jenkins on EC2

### A1. Launch the instance

```bash
bash infrastructure/jenkins/launch-ec2.sh --plan     # shows what will be created
bash infrastructure/jenkins/launch-ec2.sh            # creates it after confirmation
```

It creates an IAM role and instance profile, a security group that opens port 8080 to your current
public IP and to GitHub's webhook address ranges (no SSH), and a `t3.medium` Ubuntu 24.04 instance
that installs itself with `infrastructure/jenkins/install-jenkins.sh`: Java 21, Jenkins LTS, Docker
with Buildx and Compose, Git, AWS CLI v2, kubectl, Helm, kubeconform and Node.js.

The script prints the Jenkins URL and the webhook URL. Installation takes about five minutes after
the instance is running.

To install on an instance you created yourself, copy `install-jenkins.sh` to it and run
`sudo bash install-jenkins.sh`. Attach an instance profile with the policy in
`infrastructure/iam/jenkins-ci-policy.json.tpl`.

### A2. First login

**Automated (recommended):** steps A2, A3, A5 and A6 in one command from your own computer, using
AWS Systems Manager (no SSH) and the `gh` CLI for the webhook:

```bash
bash infrastructure/jenkins/configure-jenkins.sh               # plugins, job "streamingapp", webhook
bash infrastructure/jenkins/configure-jenkins.sh --password    # admin password
bash infrastructure/jenkins/configure-jenkins.sh --build       # first build
```

It sends `infrastructure/jenkins/jenkins-bootstrap.sh` to the instance, which installs the plugins
listed in A3 with the Jenkins plugin installation manager, marks the setup wizard complete (the
`admin` user Jenkins created keeps the initial password - change it after logging in), sets the
Jenkins URL and creates the pipeline job for the branch you are on. Job build numbers start at 10
so pipeline image tags (`1.0.<build>`) never overwrite the hand-pushed `1.0.0`/`1.0.1`.

**Manual:**

1. AWS console > **EC2** > **Instances** > select `streamingapp-jenkins` > **Connect** >
   **Session Manager** > **Connect**.
2. In the terminal that opens:
   ```bash
   sudo cat /var/lib/jenkins/secrets/initialAdminPassword
   ```
3. Open `http://<public-dns>:8080`, paste the password, choose **Install suggested plugins**, then
   create your own admin user. Use a strong password: this server can deploy to your cluster.

If the page does not load: the installation may still be running
(`sudo tail -n 20 /var/log/cloud-init-output.log`), or your public IP changed (EC2 > Security
Groups > `streamingapp-jenkins-sg` > edit inbound rules > set the "My IP" rule again).

### A3. Plugins

The suggested plugins are enough. The pipeline uses only these:

| Plugin | Used for |
| --- | --- |
| Pipeline (workflow-aggregator) | Declarative pipeline |
| Git | Checkout |
| GitHub | `githubPush()` webhook trigger |
| Credentials Binding | `withCredentials` |

Check under **Manage Jenkins > Plugins > Installed plugins**. No Docker or AWS plugin is needed:
the pipeline calls the `docker`, `aws`, `kubectl` and `helm` command-line tools through the
scripts in `scripts/`.

### A4. Credentials

**AWS:** nothing to configure. The instance role is used automatically. Verify from Session
Manager:

```bash
sudo -u jenkins aws sts get-caller-identity     # Arn ends with streamingapp-jenkins-role/...
sudo -u jenkins docker ps                       # works without sudo for the jenkins user
```

**Docker Hub** (only if the pipeline should publish there):

1. hub.docker.com > Account settings > **Personal access tokens** > generate a token with
   Read & Write scope.
2. Jenkins > **Manage Jenkins > Credentials > System > Global credentials > Add Credentials**
   - Kind: *Username with password*
   - Username: your Docker Hub user
   - Password: the access token
   - ID: `dockerhub-credentials`

### A5. Create the job

1. **New Item** > name `streamingapp` > **Pipeline** > OK.
2. **Pipeline** section:
   - Definition: *Pipeline script from SCM*
   - SCM: *Git*
   - Repository URL: `https://github.com/<your-github-user>/StreamingApp.git`
   - Branch specifier: `*/main`
   - Script path: `Jenkinsfile`
3. **Save**, then **Build Now** once. The first build registers the parameters and the triggers
   from the Jenkinsfile. From the second build on the button reads **Build with Parameters**.

The repository is public, so no Git credential is required.

### A6. Automatic trigger

GitHub > your fork > **Settings > Webhooks > Add webhook**:

| Field | Value |
| --- | --- |
| Payload URL | `http://<public-dns>:8080/github-webhook/` (keep the trailing slash) |
| Content type | `application/json` |
| Events | Just the push event |

After saving, GitHub shows a green tick under **Recent Deliveries** when Jenkins answered. Push a
commit and a build starts within seconds.

If the webhook cannot reach Jenkins (for example the instance was stopped and got a new address),
the pipeline also polls the repository every five minutes (`pollSCM`), so builds still start.

### A7. Allow deployment to EKS

```bash
bash infrastructure/eks/grant-jenkins-access.sh
```

This gives the Jenkins role edit rights in the `streamingapp` namespace only. Then run the job
with **DEPLOY_TO_EKS** ticked.

### A8. Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `IMAGE_TAG` | empty | Empty means `1.0.<build number>` |
| `AWS_REGION` | `ap-south-1` | Region of ECR and EKS |
| `CLUSTER_NAME` | `streamingapp-eks` | Cluster to deploy to |
| `RUN_STACK_TEST` | on | Start the images behind the local gateway and run the smoke test |
| `PUSH_TO_ECR` | on | Publish to Amazon ECR |
| `PUSH_TO_DOCKERHUB` | off | Also publish to Docker Hub |
| `DEPLOY_TO_EKS` | off | Helm upgrade on the cluster, then verify |
| `NOTIFY` | on | Publish the result to the SNS topics (ignored when ChatOps is not set up) |
| `AWS_CREDENTIALS_ID` | empty | Empty means the instance role |
| `DOCKERHUB_CREDENTIALS_ID` | `dockerhub-credentials` | Jenkins credential for Docker Hub |

A webhook-triggered build uses the defaults: it builds, tests and publishes to ECR, and does not
deploy. Deployment is a deliberate, manual choice.

### A9. Stages

| # | Stage | What it does |
| ---: | --- | --- |
| 1 | Checkout | `checkout scm` |
| 2 | Validate environment | Tools present, Docker running, AWS identity available |
| 3 | Code checks | `scripts/ci-checks.sh`: shell and JavaScript syntax, Compose files, secret scan |
| 4 | Build images | `scripts/build-images.sh --tag <tag>` |
| 5 | Validate images | `scripts/test-images.sh`: non-root, no secrets, Nginx config; then the full stack and smoke test |
| 6 | ECR login | `scripts/push-ecr.sh --step login` |
| 7 | Tag images | `--step tag` |
| 8 | Push to ECR | `--step push`, then `--step verify` |
| 9 | Push to Docker Hub | optional |
| 10 | Helm lint and template | `scripts/validate-chart.sh`: lint, six value combinations, Kubernetes schema check |
| 11 | Deploy to EKS | optional: `scripts/deploy.sh --tag <tag>` |
| 12 | Verify deployment | rollout status of all Deployments, then `scripts/smoke-test.sh` |
| 13 | Notifications | `scripts/notify.sh success` or `failure` in the `post` section |

## Part B: Academic Jenkins

1. Log in with the address and credentials from the project brief.
2. **New Item** > name `streamingapp-<your-name>` > **Pipeline** > OK.
3. Configure it exactly as in A5 (Pipeline script from SCM, your fork, `*/main`, `Jenkinsfile`).
4. **Build Now**.

Expected result: the stages up to *Validate images* and *Helm lint and template* run; the ECR
stages are skipped; the build is **UNSTABLE** (yellow) with the message "No usable AWS identity on
this Jenkins node". That is the intended outcome on a server without your AWS access.

Before you rely on it, check two things on that server (read-only):

- **Manage Jenkins > Plugins > Installed**: "GitHub plugin" and "Pipeline" are present. If the
  GitHub plugin is missing, the build fails immediately with *No such DSL method 'githubPush'*.
  You may not install plugins there, so in that case remove the `githubPush()` line in a copy of
  the Jenkinsfile on a separate branch and point this job at that branch.
- The build node has Docker. If the build stops at *Validate environment* with "Missing tool on
  this Jenkins node: docker", the shared server cannot build images at all. Record that as the
  result for this server; your EC2 Jenkins is the one that proves the pipeline.

Take the screenshot of whichever result you get. Do not add credentials, webhooks to other
repositories, or global settings.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `permission denied while trying to connect to the Docker daemon socket` | The `jenkins` user was added to the `docker` group but Jenkins was not restarted: `sudo systemctl restart jenkins` |
| *Validate environment* fails on `aws sts get-caller-identity` | No instance profile attached, or the role lacks permissions. EC2 > instance > Security > IAM role |
| `no basic auth credentials` / `denied` on push | ECR login step did not run, the repositories do not exist (`infrastructure/ecr/create-repos.sh`), or the role policy does not cover them |
| `Could not find credentials entry with ID 'dockerhub-credentials'` | Create the credential (A4) or leave `PUSH_TO_DOCKERHUB` off |
| Stack test fails with `port is already allocated` | Another process uses port 18080 on the node. Change `GATEWAY_PORT` in the Jenkinsfile `environment` block |
| Frontend build is killed | Not enough memory. Use at least a `t3.medium` (4 GB) |
| *Deploy to EKS* fails with `Unauthorized` or `forbidden` | Run `infrastructure/eks/grant-jenkins-access.sh`; the role may only work in the `streamingapp` namespace |
| Webhook delivery shows a red cross | Security group does not allow GitHub, the instance address changed, or the URL lacks the trailing slash |
| `No such DSL method 'githubPush'` | GitHub plugin is not installed |
| Disk full after many builds | `docker system prune -af` on the instance; the pipeline already removes its own image tags |

## Validation status

The Jenkinsfile was checked with the declarative linter of a real Jenkins (2.580.3 LTS, run
locally in a container): it validates, and a deliberately broken copy is rejected. The scripts each
stage calls were run by hand on a workstation. **The pipeline itself has not been executed on a
Jenkins server yet**; that happens in [START-HERE.md](../START-HERE.md), step 14.
