# Cost estimate and cleanup

Prices are **approximate on-demand list prices for `ap-south-1` (Mumbai) in US dollars**, rounded,
and exclude taxes. They are estimates, not quotes. Check the
[AWS Pricing Calculator](https://calculator.aws/) and your bill for the real figures.

## What costs money, and when

| Resource | Created by | Approx. price | Charged while idle? |
| --- | --- | --- | --- |
| EKS control plane | `create-cluster.sh` | $0.10 per hour ($2.40 per day) | **Yes**, for as long as the cluster exists |
| 3 x `t3.medium` worker nodes | `create-cluster.sh` | about $0.045 per hour each ($3.20 per day for three) | **Yes** while running |
| Node disks, 3 x 20 GB gp3 | `create-cluster.sh` | about $0.09 per GB-month ($0.18 per day) | Yes |
| MongoDB volume, 5 GB gp3 | Helm release | about $0.015 per day | Yes |
| Application Load Balancer | Helm release (Ingress) | about $0.024 per hour plus usage ($0.60 to $0.80 per day) | **Yes** |
| Public IPv4 addresses (3 nodes, 2 to 3 for the ALB, 1 for Jenkins) | several | $0.005 per hour each (about $0.80 per day in total) | Yes |
| CloudWatch Container Insights and logs | `setup-monitoring.sh` | by volume; roughly $1 to $2 per day for this cluster | Yes, the agents keep sending |
| Jenkins EC2 `t3.medium` + 30 GB gp3 | `launch-ec2.sh` | about $1.10 per day running, about $0.09 per day stopped | Compute only while running |
| ECR storage (about 0.4 GB) | `create-repos.sh`, pushes | $0.10 per GB-month (cents) | Yes, negligible |
| S3 media bucket | `create-bucket.sh` | about $0.025 per GB-month plus requests (cents) | Yes, negligible |
| SNS, Lambda, SSM parameters (ChatOps) | `setup-chatops.sh` | within the always-free allowances at this volume | No |
| NAT gateway | **not created** | would add about $1.35 per day plus data | n/a |
| Data transfer out | usage | first 100 GB per month are free | No |

## Totals

| Scenario | Per day | Notes |
| --- | --- | --- |
| Registry and bucket only (current state) | a few cents per month | ECR and S3 |
| Core project running (EKS, nodes, ALB, monitoring) | about $8 to $9 | |
| Everything, including Jenkins on EC2 | about $10 to $11 | |
| A three-day window to deploy, demonstrate, capture evidence and tear down | about $30 | |

At roughly 85 to 90 rupees per dollar that is in the region of ₹900 per day for the full
environment. The exchange rate is an assumption; use the current one.

**The cost does not depend on traffic.** An idle cluster costs the same as a busy one. The only way
to stop the charges is to delete the resources.

## Free tier

- The EKS control plane, load balancers and NAT gateways have **no** free allowance.
- AWS accounts created before 15 July 2025 have the 12-month free tier (for example 750 hours per
  month of a `t2.micro` or `t3.micro` instance). `t3.medium` instances are not covered.
- Accounts created on or after 15 July 2025 receive promotional credits instead; every service in
  this project consumes those credits.
- Public IPv4 addresses are charged; the 12-month free tier covers 750 hours per month of one
  address.

Check your own account under **Billing and Cost Management > Free tier** and **Credits**.

## Keeping the bill small

1. Create a budget before you create the cluster (below).
2. Do the AWS part in one sitting if you can: create, deploy, test, capture evidence.
3. Stop the Jenkins instance when you are not using it (EC2 > Instances > Instance state > Stop).
   Its public address changes on restart, so update the GitHub webhook afterwards.
4. You cannot "pause" an EKS control plane. Scaling the node group to zero
   (`eksctl scale nodegroup --cluster streamingapp-eks --name app-nodes --nodes 0 --nodes-min 0`)
   stops the node charges, but the control plane and load balancer keep billing and the
   application is down.
5. Keep log retention at 7 days (the default in `setup-monitoring.sh`).
6. Delete everything when the evaluation is over.

## Billing alert

AWS console > **Billing and Cost Management > Budgets > Create budget**:

1. Template: **Monthly cost budget**.
2. Budget name `streamingapp`, amount for example `30` (USD).
3. E-mail recipients: your address. Create.

AWS then e-mails you at 85 % and 100 % of the amount and when the forecast exceeds it. Budgets
are evaluated a few times per day, so treat this as a safety net, not a real-time limit.

Also useful: **Cost Explorer**, grouped by the tag `Project` (activate `Project` under
Billing > Cost allocation tags first; it can take a day to appear).

## Cleanup

```bash
bash scripts/cleanup.sh              # read-only inventory of what exists
bash scripts/cleanup.sh --all        # delete everything (asks you to type "yes")
```

Individual parts: `--app`, `--monitoring`, `--chatops`, `--jenkins`, `--cluster`, `--registry`,
`--bucket`. The order matters and the script enforces it:

1. **Application first.** Deleting the Ingress is what removes the load balancer. If the cluster
   is deleted while the Ingress still exists, the load balancer is orphaned and keeps costing
   money. The script refuses to delete the cluster in that situation.
2. Monitoring, ChatOps, Jenkins.
3. The cluster (`eksctl delete cluster`, 10 to 15 minutes), then the IAM policies.
4. Registry and bucket, if you no longer need the images and media.

### When is it safe to tear down?

- **Before submission:** keep everything until you have all screenshots and
  `bash scripts/collect-evidence.sh` has been run and committed.
- **After submission:** if your assessor only reviews the repository, delete the cluster, load
  balancer, monitoring and Jenkins the same day. If a live demonstration is expected, keep the
  environment until it has happened, or ask how long it must stay available. Recreating everything
  takes about 45 minutes with the scripts.
- The ECR repositories and the S3 bucket cost cents; keeping them until the grade is final makes a
  redeployment faster.

### Verify that nothing is left

```bash
bash scripts/cleanup.sh              # everything should read "none" or 0
```

In the console, region `ap-south-1`: EC2 > Instances, EC2 > Load Balancers, EC2 > Volumes,
EC2 > Elastic IPs, EKS > Clusters, CloudFormation > Stacks, CloudWatch > Log groups. The following
day, Billing > Bills should show no new EKS, EC2 or load balancer charges.
