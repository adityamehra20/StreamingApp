# StreamingApp on Amazon EKS

Hero Vired graded project: **Orchestration and Scaling** (DevOps track).

1. Project Overview

This fork deploys the [StreamingApp](https://github.com/UnpredictablePrashant/StreamingApp) MERN
application (four Node.js services and a React frontend) to Amazon EKS:

- Dockerfiles for all five services, images in Amazon ECR (one repository per service)
- Jenkins on EC2 builds and pushes the images on every GitHub push, and deploys on request
- One Helm chart installs the whole stack behind an Application Load Balancer (ALB) Ingress
- MongoDB on a persistent EBS volume, media in a private S3 bucket
- CloudWatch Container Insights for metrics, logs and alarms

Tested on AWS `ap-south-1` on 2026-12-11 (UTC).


2. Screenshots

Folder: [docs/evidence/screenshots/](docs/evidence/screenshots/). Browser and Jenkins images are
screenshots. Terminal images are rendered from the saved output in `docs/evidence/text/` (each one
names its source file).

| Evidence | File |
| --- | --- |
| Fork of the original repository | `github-fork.png` |
| Jenkins stage view (builds #10-#13) | `jenkins-pipeline.png` |
| Jenkins build #13 deploying to EKS | `jenkins-deploy-build.png` |
| Jenkins build #12 started by GitHub push | `jenkins-webhook-trigger.png` |
| EKS worker nodes | `eks-nodes.png` |
| `kubectl get pods,svc,ingress -A` | `kubernetes-pods.png` |
| Application namespace (deployments, PVC, PDB) | `kubernetes-namespace.png` |
| Helm release, history and test | `helm-deployment.png` |
| Smoke test through the ALB | `smoke-test.png` |
| Register and login | `application-register.png`, `application-login.png` |
| Video upload and admin list | `video-upload.png`, `video-management.png` |
| Video playback | `video-playback.png` |
| Live chat in two browser windows | `live-chat.png` |
| Scaling and rolling update with availability | `scaling-rolling-update.png` |
| CloudWatch alarms (CLI) | `cloudwatch-alarms.png` |
| AWS console: CloudWatch and EKS | `Cloud Watch.png`, `Cloud Watch Container Insights.png`, `Cloud Watch Alarms.png`, `StreamingApp on EKS.png` |
| AWS console: EC2, ECR and S3 | `EC2 Instances.png`, `EC2  Security Groups.png`, `EC2 Auto Scaling.png`, `ECR.png`, `S3.png` |
| AWS console: EKS | `EKS.png`, `EKS clusters.png`, `EKS Compute.png`, `EKS Resourses.png` |
| Jenkins | `Jenkins.png`, `Jeniks stages.png`, `Jenkins CI CD.png`, `Jenkins Console.png` |
| Docker and terminal | `Docker Images.png`, `Terminal Output.png` |
| Application | `Streaming URL.png`, `Login.png`, `Webpage_Browse.png`, `Webpage_Registration success.png`, `Admin page.png` |
| AWS alarm e-mail | `AWS Notification - Subscription Confirmation.png` |
