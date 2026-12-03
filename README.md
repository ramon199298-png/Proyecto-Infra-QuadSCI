# QuadSci Cloud Engineer Exercise

Private AWS environment built with Terraform. It has:

- a VPC with an egress-only tier and an isolated tier;
- a dev box reachable only through SSM;
- a containerised web app on Fargate, reachable only from inside the VPC.

A single `terraform apply` builds and deploys it.

Architecture diagram: [`docs/architecture.png`](docs/architecture.png) (source: `docs/architecture.drawio`).

## 1. Provider

AWS, region `us-east-1` (set with `var.region`). Terraform >= 1.11, AWS provider 6.x.

## 2. Architecture

This is my own design rather than one of the reference options. The code is split into four modules under `infra/modules/`: `network`, `devbox`, `app` and `monitoring`.

### Network

| Tier | Subnets | Default route | Contents |
|---|---|---|---|
| public | 10.20.0.0/24 | IGW | NAT gateway only |
| private | 10.20.10.0/24, 10.20.11.0/24 | NAT | dev box, CodeBuild, probe Lambda |
| isolated | 10.20.20.0/24, 10.20.21.0/24 | none | Fargate task, VPC endpoints |

No subnet assigns public IPs. The NAT gateway's EIP is the only public address in the VPC.

The isolated tier has no route out, so it reaches AWS APIs through interface endpoints (`ssm`, `ssmmessages`, `ec2messages`, `ecr.api`, `ecr.dkr`, `logs`) and an S3 gateway endpoint. Both tiers share the VPC local route, so they reach each other privately. Security groups decide what is actually allowed.

### Access: SSM Session Manager

The dev box security group has no inbound rules. The SSM agent connects outwards, and engineers open a session with `aws ssm start-session`. I picked this over the other options:

- **Bastion host:** needs a public IP, which the exercise rules out.
- **EC2 Instance Connect Endpoint:** still means SSH keys and port 22.
- **Client VPN:** means a CA, certificates and an hourly cost.

With SSM, access is controlled by IAM and every session is logged in CloudTrail. Port forwarding over the same channel is how code-server is reached.

### Dev environment

An Amazon Linux 2023 instance in a private subnet. `/home` is a separate 30 GB EBS volume, managed as its own resource. It survives reboots and instance replacement: replacing the instance with `terraform apply -replace` re-attaches it. `user_data` installs everything on first boot:

- formats and mounts the volume;
- installs git, Docker, Terraform, code-server (bound to localhost) and the CloudWatch agent.

Nothing is set up by hand.

### Web app

`app/Dockerfile` builds on `hello-app:1.0`. On `apply`, Terraform zips `app/` and uses the content hash as the image tag. CodeBuild then builds the image inside the VPC and pushes it to a private ECR repo, and Terraform starts the build and waits for it. The image runs on ECS Fargate in the isolated subnets, with no public IP. It is registered in a private Cloud Map namespace, so `http://hello.quadsci.internal:8080` resolves only inside the VPC.

Why Fargate:

- No nodes to manage, and it works in subnets without internet as long as the endpoints exist.
- EKS would add a control plane and node management for a single container.
- App Runner keeps a managed ingress in front of the service.

I left out an internal ALB because one task behind a DNS record is enough here. I'd add one for multiple tasks or zero-downtime deploys.

### Monitoring (bonus)

Everything lives in `modules/monitoring`, deployed in the same apply as the rest:

- **Synthetic probe:** a Lambda in the VPC curls the app every minute. This is the main alarm, because it catches a broken SG, DNS record or task even when every infra metric looks healthy.
- **CloudWatch alarms:**
  - ECS running tasks, CPU and memory;
  - CodeBuild failures;
  - dev box status checks (the system check triggers EC2 auto-recover) and `/home` disk usage;
  - NAT port allocation errors.
- **EventBridge rule** for failed ECS deployments.

Alerts go to an SNS topic, which emails the addresses in `alert_emails`. There is also a dashboard, and VPC flow logs capture rejected traffic only.

In production I'd add:

- paging (PagerDuty or Opsgenie) and Slack routing;
- a central monitoring account;
- SLO burn-rate alerts;
- tracing.

### State and tagging

- **Remote state:** an S3 bucket (versioned, encrypted, TLS-only) with native S3 locking. `bootstrap/` creates it.
- **No hard-coded IDs:** the account ID, AMI and region come from data sources or variables.
- **Tagging:** every resource gets `Project` / `Environment` / `ManagedBy` through provider `default_tags`. A resource group filters on those tags.

## 3. Running it

Prerequisites: Terraform >= 1.11, AWS CLI >= 2.32, `session-manager-plugin`, bash.

**Credentials.** The account used for this exercise blocks access keys, so I used console credentials through `aws login`. Terraform reads them through a `credential_process` profile, which keeps them refreshed during long applies:

```ini
# ~/.aws/config
[profile quadsci]
region = us-east-1

[profile quadsci-tf]
credential_process = aws configure export-credentials --profile quadsci --format process
region = us-east-1
```

```bash
aws login --profile quadsci
export AWS_PROFILE=quadsci-tf
aws sts get-caller-identity
```

**One-time bootstrap (state bucket):**

```bash
cd bootstrap
terraform init && terraform apply
terraform output -raw backend_hcl > ../infra/backend.hcl
```

**Deploy:**

```bash
cd ../infra
cp terraform.tfvars.example terraform.tfvars    # optional: alert_emails = ["you@example.com"]
terraform init -backend-config=backend.hcl
terraform apply
```

The deploy takes about 10–15 minutes. If you set `alert_emails`, confirm the SNS subscription email.

**Teardown:**

```bash
terraform destroy
# state bucket, once nothing else needs it:
cd ../bootstrap && terraform apply -var force_destroy=true && terraform destroy
```

## 4. Validating each requirement

Run from `infra/`, with `VPC=$(terraform output -raw vpc_id)`.

**1. IaC.** `terraform plan` right after an apply shows `No changes.` A `destroy` followed by an `apply` rebuilds everything, including a fresh image build.

**2. Network and no public IPs.**

Only the NAT gateway should be listed:

```bash
aws ec2 describe-network-interfaces --filters Name=vpc-id,Values=$VPC \
  --query 'NetworkInterfaces[?Association.PublicIp].[InterfaceType,Association.PublicIp]' --output table
```

The private route table has `0.0.0.0/0 -> nat-...`; the isolated one only has `local` and S3:

```bash
aws ec2 describe-route-tables --filters Name=vpc-id,Values=$VPC \
  --query 'RouteTables[].{name:Tags[?Key==`Name`]|[0].Value,routes:Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId]}'
```

The dev box SG has no ingress rules (prints `[[]]`):

```bash
aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=group-name,Values='*-devbox' \
  --query 'SecurityGroups[].IpPermissions'
```

**3. Dev environment.** Open a session, then check the separate `/home` disk and the tooling:

```bash
$(terraform output -raw devbox_ssm_session)
df -h /home
git --version; docker --version; terraform version; aws --version
```

To test persistence:

1. Create a file under `/home/ec2-user`.
2. Run `terraform apply -replace=module.devbox.aws_instance.this`.
3. Reconnect. The file is still there.

For the IDE, run the command in the `devbox_code_server_tunnel` output and open `http://localhost:8443`.

**4. Web app.** From inside the dev box:

```bash
curl -i http://hello.quadsci.internal:8080      # HTTP/1.1 200 OK, "Hello, world!"
```

From a laptop the name doesn't resolve, and the task only has a private IP in an isolated subnet. Changing `app/Dockerfile` and re-applying produces a new image tag in `terraform output app_image`.

**Bonus: alerting.** Stop the app on purpose:

```bash
aws ecs update-service --cluster quadsci-challenge-dev --service hello --desired-count 0
```

1. Within a few minutes `app-unavailable` and `ecs-running-tasks` go to ALARM and the alert emails arrive.
2. `terraform apply` brings the task back.
3. Both alarms return to OK.

## 5. Assumptions and exceptions

- **Public subnet.** A NAT gateway has to sit in a subnet routed to an IGW. That subnet holds only the NAT, and its EIP is the exception the exercise allows.
- **One NAT gateway** to keep cost down. Production would run one per AZ. The app doesn't use the NAT, so losing that AZ only affects the dev box and builds.
- **CodeBuild runs in the private tier,** not the isolated one, because it pulls a public base image. The runtime never has an internet path.
- **The build uses `local-exec`** to start CodeBuild and wait for it. That is the only way to get "one apply from zero to a freshly built app". It needs the AWS CLI on the machine running Terraform. With a team, I'd move the build to CI.
- **No inbound to the dev box.** "Reach each other" is met at the routing level. Security groups only open what's needed (app port from the VPC), and the dev box takes no inbound connections on purpose.
- **code-server has no password.** It only listens on localhost and is reachable only through an IAM-authenticated SSM tunnel.
- **Alarms can fire once on first apply,** before the first datapoints arrive.
- **SNS email subscriptions need a manual confirmation click.** That is an AWS requirement.
- **Cost** is roughly $0.24/hour, mostly the 12 endpoint ENIs and the NAT gateway. Destroy when done.
