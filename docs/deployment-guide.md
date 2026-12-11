# Deployment guide

Reference for the whole deployment. If you want click-by-click instructions, follow
[START-HERE.md](../START-HERE.md) instead; it uses the same commands in the same order.

All commands run from the repository root in a Bash shell (Git Bash on Windows).
Settings come from `config/project.env`.

## 1. AWS CLI and identity

```bash
aws --version                      # AWS CLI v2
aws login                          # or: aws configure
aws sts get-caller-identity        # shows the account and the identity in use
aws configure set region ap-south-1
```

The identity that runs the setup needs to create IAM roles, CloudFormation stacks, a VPC, an EKS
cluster and so on. In a personal learning account that normally means an administrator identity.
Everything the system uses **at runtime** gets its own narrowly scoped role (section [IAM](#iam)).

Region: `ap-south-1` (Mumbai). Lowest latency from India, and the application's Compose file
already defaults to it. Change `AWS_REGION` in `config/project.env` to use another region.

## IAM

No access keys are created or stored by this project.

| Identity | Type | Permissions | Defined in |
| --- | --- | --- | --- |
| Application pods (`streamingapp` service account) | IAM role via EKS Pod Identity | `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on the media bucket's objects; `s3:ListBucket` on the bucket | `infrastructure/iam/app-s3-policy.json.tpl` |
| AWS Load Balancer Controller | IAM role via EKS Pod Identity | The controller's published policy for its exact version | downloaded by `infrastructure/eks/install-addons.sh` |
| EBS CSI driver, VPC CNI | IAM roles via EKS Pod Identity | AWS managed policies, applied by eksctl | `infrastructure/eks/cluster.yaml.tpl` |
| CloudWatch agent and Fluent Bit | IAM role via EKS Pod Identity | `CloudWatchAgentServerPolicy` | `infrastructure/cloudwatch/setup-monitoring.sh` |
| Jenkins on EC2 | EC2 instance profile | Push/pull on `streaming-*` ECR repositories, `eks:DescribeCluster` on the one cluster, `sns:Publish` on the deployment topics, Session Manager | `infrastructure/iam/jenkins-ci-policy.json.tpl` |
| Jenkins inside the cluster | EKS access entry | `AmazonEKSEditPolicy` scoped to the `streamingapp` namespace | `infrastructure/eks/grant-jenkins-access.sh` |
| ChatOps Lambda | Lambda execution role | CloudWatch Logs, `ssm:GetParameter` on `/streamingapp/chatops/*` | `infrastructure/chatops/chatops.yaml` |

Every resource is tagged `Project=streamingapp`, which makes cost tracking and cleanup easier.

## 2. Amazon ECR

```bash
bash infrastructure/ecr/create-repos.sh
```

Creates `streaming-auth`, `streaming-stream`, `streaming-admin`, `streaming-chat` and
`streaming-frontend`: private, AES-256 encrypted, scan on push, with a lifecycle policy that
removes untagged images after one day and keeps the ten newest images.

```bash
bash scripts/build-images.sh        # tag from IMAGE_TAG (1.0.0)
bash scripts/test-images.sh         # optional but recommended
bash scripts/push-ecr.sh            # login, tag, push, verify
```

`push-ecr.sh` ends with a table of the five image tags as ECR reports them and fails if one is
missing.

## 3. Docker Hub

```bash
# config/project.env: DOCKERHUB_USER=<your user>
docker login -u <your user>         # password = an access token from hub.docker.com > Account settings > Personal access tokens
bash scripts/push-dockerhub.sh
```

The script prints the five repository links for the README. Docker Hub creates the repositories
as public on first push.

## 4. Amazon S3

```bash
bash infrastructure/s3/create-bucket.sh
```

Creates `streamingapp-media-<account-id>-<region>` (or `S3_BUCKET`): all public access blocked,
default encryption, a lifecycle rule that aborts unfinished multipart uploads.

**CORS.** The upload flow used by the UI sends files to `adminService`, which writes to S3, and
playback is proxied by `streamingService`. The browser never talks to S3, so no CORS rule is
needed. `adminService` also has endpoints that hand out pre-signed upload URLs; if you use them,
allow the application origin:

```bash
bash infrastructure/s3/create-bucket.sh --cors-origin http://<load-balancer-dns-name>
```

## 5. EKS cluster

```bash
bash infrastructure/eks/create-cluster.sh --plan    # renders the eksctl file, shows what will be created
bash infrastructure/eks/create-cluster.sh           # asks for confirmation, then takes 15-20 minutes
```

The rendered definition is `infrastructure/eks/rendered/cluster.yaml` (git-ignored). It creates:

- a dedicated VPC with public subnets and **no NAT gateway**;
- EKS control plane, Kubernetes `K8S_VERSION`;
- one managed node group, `NODE_COUNT` x `NODE_INSTANCE_TYPE`, Amazon Linux 2023, 20 GB gp3;
- add-ons: `vpc-cni`, `kube-proxy`, `coredns`, `eks-pod-identity-agent`, `aws-ebs-csi-driver`,
  `metrics-server`.

The script then updates your kubeconfig and applies the gp3 StorageClass.

```bash
kubectl get nodes -o wide           # three nodes, STATUS Ready
kubectl get pods -n kube-system
```

Later sessions: `aws eks update-kubeconfig --name streamingapp-eks --region ap-south-1`.

## 6. Cluster add-ons

```bash
bash infrastructure/eks/install-addons.sh
```

1. **AWS Load Balancer Controller**: downloads the IAM policy for `LBC_VERSION`, creates the role
   and Pod Identity association, installs the Helm chart `eks/aws-load-balancer-controller` in
   `kube-system`.
2. **Application role**: creates the S3 policy and associates it with service account
   `streamingapp` in namespace `streamingapp`.
3. **StorageClass `gp3`** and the **namespace**, labelled for ALB pod readiness gates.

```bash
kubectl -n kube-system get deployment aws-load-balancer-controller    # 2/2
kubectl get storageclass gp3
eksctl get podidentityassociation --cluster streamingapp-eks --region ap-south-1
```

## 7. Secret

```bash
bash scripts/create-secrets.sh
```

Creates `streamingapp-secrets` with a random `JWT_SECRET` and MongoDB root password. The values
are generated on your machine, sent straight to the cluster and never printed or stored. The
script does not overwrite an existing Secret: the MongoDB password is fixed when the database is
first initialised.

## 8. Deploy

```bash
bash scripts/deploy.sh
```

What it does:

1. `helm upgrade --install streamingapp helm/streamingapp` with `values-eks.yaml`, the registry
   values file, the registry, bucket, region and image tag from `config/project.env`.
2. Waits for the load balancer address on the Ingress.
3. Upgrades once more with `config.publicUrl=http://<address>`. The backends only accept browser
   requests from that origin, and it is not known before the first install.
4. Waits until `http://<address>/healthz` answers and prints the URL.

Options: `--tag 1.0.7` (all five services), `--hpa`, `--tls`, `--dry-run`.
Set `PUBLIC_URL=https://your.domain` in the environment when you have a domain.

## 9. Verify

```bash
kubectl -n streamingapp get pods,svc,ingress,pvc
helm test streamingapp -n streamingapp
bash scripts/smoke-test.sh
```

Expected: 12 pods `Running` and `1/1` (two per service, `mongo-0`, `redis`), the Ingress with an
`ADDRESS`, the PVC `Bound`, `helm test` phase `Succeeded`, and no failed smoke-test check.

Admin features need an admin account and S3:

```bash
# register in the browser first
bash scripts/make-admin.sh you@example.com
ADMIN_EMAIL=you@example.com ADMIN_PASSWORD='...' \
SAMPLE_VIDEO=path/to/small.mp4 SAMPLE_THUMB=path/to/thumb.jpg \
bash scripts/smoke-test.sh
```

Use relative paths or `C:/...` paths for the sample files in Git Bash.

## 10. Scaling, updates, rollback

```bash
bash scripts/build-images.sh --tag 1.0.1 --service auth
bash scripts/push-ecr.sh     --tag 1.0.1 --service auth
bash scripts/scale-test.sh --mongo            # add --rollback to demonstrate helm rollback too
```

Manual equivalents:

```bash
kubectl -n streamingapp scale deploy/streaming --replicas=4
kubectl -n streamingapp rollout status deploy/streaming

helm upgrade streamingapp helm/streamingapp -n streamingapp --reuse-values \
  --set services.auth.tag=1.0.1 --set services.streaming.replicas=4
kubectl -n streamingapp rollout status deploy/auth
kubectl -n streamingapp rollout history deploy/auth

helm history streamingapp -n streamingapp
helm rollback streamingapp -n streamingapp          # previous revision

kubectl -n streamingapp delete pod <one streaming pod>
kubectl -n streamingapp get pods -w                 # a replacement appears
```

`services.streaming.replicas=4` is passed with the upgrade so that the release values agree with
the manual `kubectl scale`. Without it, whether Helm keeps or resets the replica count depends on
the Helm version.

### Horizontal Pod Autoscaler

```bash
bash scripts/deploy.sh --hpa
kubectl -n streamingapp get hpa
```

`values-hpa.yaml` enables a CPU-based autoscaler per service (target 70 %, two to four or six
replicas). When autoscaling is on for a service the chart no longer sets `replicas`, so upgrades do
not fight the autoscaler. Leave it off while demonstrating `kubectl scale`: the autoscaler owns the
replica count and reverts manual changes within seconds. To turn it off again run
`bash scripts/deploy.sh` without `--hpa`.

## TLS

The load balancer DNS name (`*.elb.amazonaws.com`) cannot get a certificate, so HTTPS needs a
domain you control.

1. Request a public certificate in **AWS Certificate Manager** in the same region for
   `streaming.example.com` and validate it by DNS.
2. `cp helm/streamingapp/values-tls.example.yaml helm/streamingapp/values-tls.yaml` and set the
   host and the certificate ARN. The file adds an HTTPS listener, redirects HTTP to 443 and
   switches the allowed origin to `https://`.
3. Deploy: `PUBLIC_URL=https://streaming.example.com bash scripts/deploy.sh --tls`
4. Create a DNS record for the host pointing at the load balancer (`CNAME`, or an alias record in
   Route 53).

The ALB takes its certificate from ACM, so no Kubernetes TLS Secret is used. On another Ingress
controller, set `ingress.tls.enabled=true` and `ingress.tls.secretName` to a Secret issued by
cert-manager; the chart then renders the standard `spec.tls` block.

**Without a domain** the application is tested over HTTP on the load balancer name. The login
cookie is marked `Secure` in production mode and is therefore not stored over HTTP; the frontend
does not depend on it (it sends the token in the `Authorization` header), so login works. Traffic
is unencrypted, which is acceptable for a short demonstration with test accounts only.

## Pull from Docker Hub instead of ECR

```bash
# config/project.env
IMAGE_SOURCE=dockerhub
DOCKERHUB_USER=<your user>

bash scripts/deploy.sh
```

## Local cluster (preliminary testing only)

```bash
helm upgrade --install streamingapp helm/streamingapp -n streamingapp --create-namespace \
  -f helm/streamingapp/values-local.yaml -f helm/streamingapp/values-dockerhub.yaml \
  --set global.imageRegistry=docker.io/<dockerhub-user>
```

Needs an Ingress controller in the cluster and `streamingapp.local` in your hosts file. The chart
generates its own Secret there. EKS remains the deployment for this project.

## Uninstall

```bash
helm uninstall streamingapp -n streamingapp
```

The MongoDB volume claim and the Secret are kept on purpose so that a reinstall finds its data.
`bash scripts/cleanup.sh --app` removes those as well. Full teardown:
[cost-estimate.md](cost-estimate.md#cleanup).
