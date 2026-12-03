# QuadSci Cloud Engineer Exercise

- **Provider:** AWS.
- **IaC:** Terraform `>= 1.11`, AWS provider `~> 6.0`. Default region is `us-east-1`; it is a variable.
- **Architecture:** my own design, described below.
- **Diagram:** [`docs/architecture.drawio`](docs/architecture.drawio), with a PNG export at `docs/architecture.png`.

```
app/                    Dockerfile (build context for the web app)
bootstrap/              remote state bucket, applied once
docs/                   architecture diagram
infra/
  main.tf               wires the modules, resource group
  backend.tf            S3 backend, native locking
  variables.tf          everything environment-specific
  modules/
    network/            VPC, subnet tiers, NAT, VPC endpoints
    devbox/             cloud dev environment
    app/                ECR, CodeBuild, ECS Fargate, Cloud Map
    monitoring/         alarms, synthetic probe, dashboard, alert routing
```

## Architecture

One VPC (`10.20.0.0/16`) with three subnet tiers:

| Tier | CIDRs | Default route | Runs |
|---|---|---|---|
| public | `10.20.0.0/24` | internet gateway | NAT gateway, nothing else |
| private | `10.20.10.0/24`, `10.20.11.0/24` | NAT gateway | devbox, CodeBuild ENIs, probe Lambda |
| isolated | `10.20.20.0/24`, `10.20.21.0/24` | none | Fargate tasks, interface endpoints |

How each private resource is reached:

- **Devbox.** An engineer runs `aws ssm start-session`. The SSM service talks to the agent on the instance, which has an outbound connection through the `ssm`/`ssmmessages` endpoints. Nothing connects inbound.
- **App.** From anywhere inside the VPC, `http://hello.quadsci.internal:8080` resolves through Cloud Map to the task's private IP, and the request travels over the VPC local route. Outside the VPC the name doesn't resolve and there is no address to hit.
- **AWS APIs from the isolated tier.** ECR, CloudWatch Logs and SSM are reached through interface endpoints; image layers come from S3 through the gateway endpoint.

## Design decisions

Each section gives the decision, why I made it, and what I ruled out.

### Network: three tiers, endpoints, one NAT

**Decision.** Public / private / isolated subnets across two AZs. Interface endpoints sit in the isolated tier. There is one NAT gateway.

**Why**

- The exercise asks for one subnet with outbound-only internet and one with none. The third tier exists only because an AWS NAT gateway has to live in a subnet routed to an internet gateway. Keeping that subnet empty except for the NAT makes "no public IPs" easy to audit.
- The isolated tier is only useful if workloads there can still reach ECR, Logs and SSM. VPC endpoints provide that without adding a route. That is the reason the container runtime could go in the isolated tier at all.
- Two AZs for the private and isolated tiers: endpoints and Fargate can then be spread, and it is the minimum you'd run for anything real.
- One NAT gateway: a NAT per AZ is the HA answer, but it doubles the most expensive fixed line item for an environment whose NAT only carries dev traffic and base-image pulls. The trade-off is that losing AZ a breaks outbound internet for the devbox and builds; the running app is unaffected because it never uses the NAT.

**Considered**

- Everything behind NAT, no endpoints. This is simpler and cheaper, but then "no internet route" is impossible for anything that pulls images.
- A NAT instance. Cheaper, but it is a pet to patch and it carries a public IP on an EC2 instance, which is exactly what the exercise asks to avoid.

### Private access: SSM Session Manager

**Decision.** All human access goes through Session Manager. The devbox security group has zero ingress rules.

**Why**

- No listener means nothing to scan, brute-force or misconfigure. The agent dials out; access is an IAM permission (`ssm:StartSession`), so it gets MFA, SSO and revocation for free, and CloudTrail logs every session.
- Port forwarding over the same channel covers the IDE use case: code-server, or VS Code Remote-SSH with an SSM `ProxyCommand`.
- It works the same for an instance in the isolated tier, because the SSM endpoints are already there.

**Considered**

- **Bastion host.** It needs a public IP or another access path to reach it, and it is one more instance to harden. It fails the "no public IP" spirit.
- **EC2 Instance Connect Endpoint.** It gives SSH without a public IP, which is a good fit. But it still means SSH keys, port 22 open from the endpoint's SG, and weaker session auditing than SSM.
- **Client VPN.** Feels like being on the network. It also means running a CA, distributing certificates, paying per-hour endpoint and connection fees, and owning one more piece of infrastructure. Worth it when many people need network-level access to many things; not for one devbox and one internal URL.

The cost of choosing SSM: engineers need the AWS CLI and `session-manager-plugin` locally.

### Dev environment: EC2 with a separate `/home` volume

**Decision.** An Amazon Linux 2023 instance in a private subnet. `/home` lives on its own encrypted EBS volume, and tooling is installed by `user_data`.

**Why**

- The volume is its own Terraform resource, not the root disk. That means a reboot, stop/start, AMI bump or `user_data` change (which replaces the instance) keeps everything under `$HOME`: repos, dotfiles, language toolchains installed per user, code-server settings and extensions. That's the bar for "something you can use day to day".
- `user_data` handles the rest on first boot:
  - formats the volume on first use;
  - mounts it by UUID through fstab, so reboots keep it;
  - installs git, Docker, Terraform, code-server and the CloudWatch agent (the AWS CLI comes with AL2023).
  
  Nobody SSHes in to set it up, and a replacement instance comes back identical.
- The instance has IMDSv2 only, encrypted volumes, and an instance role limited to SSM and the CloudWatch agent.

**Considered**

- **Cloud9.** Closed to new customers.
- **SageMaker Studio / Code Editor.** Managed and persistent, but it brings a SageMaker domain, its own networking model and pricing, and it is aimed at ML workflows.
- **Devcontainer or Coder on ECS.** A better multi-user story, but there are more moving parts (EFS for persistence, a control plane) for a single developer.
- **WorkSpaces.** Full VDI is overkill for a terminal plus an editor.

### Build: CodeBuild inside the VPC

**Decision.** Terraform zips `app/`, uploads it to S3, and runs a CodeBuild project attached to the private subnets. The project builds the Dockerfile and pushes the result to a private ECR repository. A `terraform_data` resource starts the build and waits for it.

**Why**

- "One `terraform apply` from zero to a freshly built app" means the build has to be triggered by Terraform. It also has to finish before ECS references the image, so the ECS service `depends_on` the build step.
- The image tag is the content hash of `app/`. An unchanged source is a no-op; any change produces a new tag, a new build and a new task definition revision. With immutable tags, a deployed tag always means the same image.
- CodeBuild runs inside the VPC: there are no build runners to maintain, and the build has no public IP either.

**Considered**

- **Terraform `docker` provider building on the operator's laptop.** It needs a Docker daemon wherever Terraform runs, pushes images from a laptop over the internet, and turns "works on my machine" into a deploy dependency.
- **Re-tagging the upstream image without a build.** This doesn't satisfy "freshly built from a Dockerfile".
- **CI (GitHub Actions) builds, Terraform only deploys.** This is what I'd do for a team, and it is listed under exceptions. It just doesn't fit "one apply from zero".

The cost of this approach is a `local-exec`, which needs the AWS CLI on the machine running Terraform.

### Runtime: ECS Fargate in the isolated subnets

**Decision.** One ECS service on Fargate, `assign_public_ip = false`, running in the isolated subnets. Its security group allows the app port from the VPC CIDR only.

**Why**

- It is a private container runtime with no nodes to patch, scale or secure.
- It runs in subnets with no internet route at all. With the ECR, Logs and S3 endpoints in place, the tasks never need a NAT, so the app sits in the most restrictive tier the exercise defines.
- `wait_for_steady_state` and the deployment circuit breaker mean `apply` only returns once the new task is running, and a bad image rolls back on its own.

**Considered**

- **EKS.** A control plane fee, node groups or Fargate profiles, add-ons and RBAC, all for one container. The right choice when there's a platform team and many services, not here.
- **App Runner.** Simple, but even private App Runner services sit behind a managed ingress and VPC connector model; you control less of the network path.
- **ECS on EC2.** Brings back instance management (AMIs, capacity providers) for no benefit at this size.
- **Lambda container image.** It would need a function URL or an ALB to answer HTTP privately. It also changes the runtime model of an app that's just a long-running HTTP server.

### Service discovery: Cloud Map instead of an internal ALB

**Decision.** The service registers in a private Cloud Map namespace: `hello.quadsci.internal`, A record, TTL 10s.

**Why.** One task behind a DNS name meets "reachable only from inside the network" with no extra component and no hourly cost. ECS registers and deregisters tasks automatically on deploys.

**Considered**

- **Internal ALB.** It is the first thing I'd add with more than one task or zero-downtime deploys. It gives health-checked routing and connection draining, and DNS round-robin doesn't.
- **ECS Service Connect.** Nice for service-to-service traffic inside ECS, but the client here is an EC2 devbox, which isn't part of the mesh.

### State and grouping

- **Remote state.** The S3 backend uses `use_lockfile = true`, S3's native locking (GA in Terraform 1.11), so there's no DynamoDB table to manage. The bucket is versioned (state history and rollback), encrypted, blocks public access and denies non-TLS requests. `bootstrap/` creates it with local state; that is the one-time chicken-and-egg step. `bucket`/`region` are passed with `-backend-config`, so nothing account-specific is committed.
- **No hard-coded IDs.** The account ID comes from `aws_caller_identity`, the AMI from the public SSM parameter, and the region from `var.region`.
- **Grouping.** Provider `default_tags` (`Project`, `Environment`, `ManagedBy`) tag every resource, and an `aws_resourcegroups_group` filters on them. That gives one view in the console and an easy filter for cost and cleanup.

## Monitoring and alerting (bonus)

### Where

Everything is in CloudWatch in the same account, defined in `infra/modules/monitoring`. That keeps alarms in the same codebase and the same `apply` as the resources they watch: a renamed service or a new instance can't leave an alarm pointing at nothing.

### What

| Signal | How it's collected | Alarm | Why this one |
|---|---|---|---|
| App reachable from inside the VPC | Lambda probe in the private tier, every 60 s; emits metrics via Embedded Metric Format | `Availability < 1` in 2 of 3 minutes; missing data counts as failing | This is the check that matches the requirement ("curl it from inside"). Every infra metric can be green while the SG, DNS or app is broken. |
| App latency | same probe | p90 > 500 ms for 5 min | Catches degradation before it's an outage |
| Running tasks | Container Insights | running < desired for 3 min | Crash loops, failed placements |
| ECS CPU / memory | `AWS/ECS` | > 80% for 10 min | Capacity, or a leak, before it becomes an OOM kill |
| Failed deployment / essential container exit | EventBridge `aws.ecs` events | routed straight to SNS | These are events, not metrics. The circuit breaker rolls back silently otherwise. |
| Build failures | `AWS/CodeBuild` | any failed build | A failed build blocks every deploy |
| Devbox hardware | `StatusCheckFailed_System` | alarm + EC2 **auto-recover** action | Self-heals; `/home` is EBS, so nothing is lost |
| Devbox OS | `StatusCheckFailed_Instance` | alarm | Needs a human (reboot via SSM) |
| Devbox `/home` usage, memory | CloudWatch agent, installed by `user_data` | `/home` > 85% | EC2 doesn't report disk or memory by itself; a full home volume is the most likely way the devbox becomes unusable |
| NAT port exhaustion | `AWS/NATGateway ErrorPortAllocation` | > 0 | Shows up as random timeouts in builds and on the devbox, and is hard to diagnose otherwise |
| Rejected traffic | VPC Flow Logs (REJECT only) to CloudWatch Logs | none, used for investigation | Answers "why can't X reach Y". REJECT-only keeps volume and cost down. |

Alarms publish to an SNS topic encrypted with its own KMS key. CloudWatch can't publish to a topic encrypted with the AWS-managed SNS key. Emails from `var.alert_emails` are subscribed to the topic; each recipient has to confirm once. The CloudWatch dashboard (`terraform output dashboard_url`) shows the same signals plus an alarm status widget.

Design choices behind the alerting:

- **Alert on symptoms first.** The probe alarm is the one that matters: "the app can't be reached". The resource alarms explain why, or warn early.
- **Tolerate short blips.** Wherever a single datapoint could be a deploy swapping tasks, alarms use M-of-N datapoints.
- **Missing data counts as failing for liveness checks.** If the probe stops running, that is itself an incident; an alarm that goes quiet when its own check dies is worse than no alarm.
- **Every alarm also sends OK.** Whoever is on call knows when it recovered without opening the console.

### What I'd add in production

- **Routing.** SNS to PagerDuty or Opsgenie for paging, and to Slack through AWS Chatbot (now Amazon Q Developer in chat applications) for warnings. Split topics by severity so CPU-high doesn't wake anyone up.
- **A central observability account.** CloudWatch cross-account observability, so alarms and dashboards for all environments live in one monitoring account, and logs ship to a log-archive account with longer retention.
- **SLOs.** Once there's real traffic, define availability and latency SLOs and alert on error-budget burn rate (fast burn pages, slow burn tickets) instead of fixed thresholds. Application Signals can do this natively for ECS.
- **Traces and app metrics.** Add an OpenTelemetry sidecar (ADOT) to the task for traces and RED metrics, alongside the black-box probe.
- **Security monitoring.** GuardDuty (including ECS runtime monitoring), Security Hub, and CloudTrail to the log-archive account. These are account-level baselines, usually owned by the landing zone rather than a workload repo.
- **Cost.** AWS Budgets with alerts on the `Project` tag. NAT data processing and endpoint hours are the line items most likely to drift.
- **Runbooks.** A runbook link in every `alarm_description`, so the alert says what to do.

## Running it

Requirements on the machine running Terraform:

- Terraform >= 1.11
- AWS CLI v2 with credentials for the target account
- [session-manager-plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
- bash

One-time bootstrap (state bucket):

```bash
cd bootstrap
terraform init
terraform apply
terraform output -raw backend_hcl > ../infra/backend.hcl
```

Environment:

```bash
cd ../infra
cp terraform.tfvars.example terraform.tfvars   # optional: set alert_emails
terraform init -backend-config=backend.hcl
terraform apply
```

Expect about 10 minutes from an empty account; most of it is the NAT gateway, the endpoints and the ECS rollout. If you set `alert_emails`, confirm the subscription email.

Outputs used below:

```bash
terraform output -raw devbox_ssm_session          # shell on the devbox
terraform output -raw devbox_code_server_tunnel   # code-server on localhost:8443
terraform output -raw app_private_url             # http://hello.quadsci.internal:8080
terraform output -raw dashboard_url
```

Teardown:

```bash
cd infra && terraform destroy
cd ../bootstrap && terraform apply -var force_destroy=true && terraform destroy   # at the very end
```

## Validating each requirement

Run from `infra/`:

```bash
VPC=$(terraform output -raw vpc_id)
```

### 1. Infrastructure as code

- `terraform plan` after an apply prints `No changes.`
- `terraform destroy && terraform apply` rebuilds a working environment, including a new image build.

### 2. No public IPs, network layout, private access

ENIs with a public IP. Only the NAT gateway should be listed:

```bash
aws ec2 describe-network-interfaces --filters Name=vpc-id,Values=$VPC \
  --query 'NetworkInterfaces[?Association.PublicIp].[InterfaceType,Description,Association.PublicIp]' \
  --output table
```

Routes. The private table has `0.0.0.0/0 -> nat-...`; the isolated table has only `local` plus the S3 prefix list:

```bash
aws ec2 describe-route-tables --filters Name=vpc-id,Values=$VPC \
  --query 'RouteTables[].{name:Tags[?Key==`Name`]|[0].Value,routes:Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId]}'
```

Devbox security group. This prints an empty list (no ingress):

```bash
aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=group-name,Values='*-devbox' \
  --query 'SecurityGroups[].IpPermissions'
```

Private-to-isolated connectivity is shown by the curl in requirement 4.

### 3. Dev environment

```bash
$(terraform output -raw devbox_ssm_session)
sudo su - ec2-user
df -h /home                       # nvme device, not the root volume
git --version && docker version && terraform version && aws --version
echo ok > ~/persist-test
exit
```

Replace the instance, reconnect, and check the file:

```bash
terraform apply -replace=module.devbox.aws_instance.this
$(terraform output -raw devbox_ssm_session)
sudo cat /home/ec2-user/persist-test   # ok
```

IDE: run the `devbox_code_server_tunnel` command and open <http://localhost:8443>.

### 4. Web app

From the devbox:

```bash
curl -i http://hello.quadsci.internal:8080
# HTTP/1.1 200 OK
# Hello, world!
# Version: 1.0.0
# Hostname: ip-10-20-20-...
```

From your laptop, the name doesn't resolve, and the task only has a private IP in an isolated subnet:

```bash
CLUSTER=$(terraform output -raw ecs_cluster)
TASK=$(aws ecs list-tasks --cluster $CLUSTER --query 'taskArns[0]' --output text)
aws ecs describe-tasks --cluster $CLUSTER --tasks $TASK \
  --query 'tasks[0].attachments[0].details[?name==`subnetId`||name==`privateIPv4Address`]'
```

Rebuild: change anything in `app/Dockerfile` and run `terraform apply`; `terraform output app_image` shows a new tag.

### Bonus: alerting

Break the app on purpose and watch the alarm fire:

```bash
aws ecs update-service --cluster $(terraform output -raw ecs_cluster) --service hello --desired-count 0
# ~2-3 min: <name>-app-unavailable and <name>-ecs-running-tasks go to ALARM, email arrives
terraform apply   # puts desired_count back; both alarms return to OK
```

## Assumptions and exceptions

- **The public subnet exists only for the NAT gateway.** Its Elastic IP is the exception the exercise allows. No subnet maps public IPs on launch.
- **"Reach each other" is about routing, not open ports.** Both tiers share the VPC local route, so traffic can flow either way. Security groups then allow only what is needed: app port from the VPC into the isolated tier. The devbox deliberately accepts no inbound connections, because nothing needs to initiate a connection to it.
- **A single NAT gateway** (cost); see the network section.
- **CodeBuild is in the private tier, not the isolated one,** because it has to pull a public base image. The runtime never has an internet path.
- **The build step is a `local-exec`** and needs the AWS CLI where Terraform runs. In a team setup the build would move to CI and Terraform would only deploy.
- **code-server runs with `auth: none`.** It only listens on localhost and is reachable only through an IAM-authorised SSM tunnel.
- **Alarm noise on the first apply.** Alarms that treat missing data as breaching can fire once on the first apply, before the first datapoints arrive, and clear within a few minutes.
- **Email subscriptions need a manual confirmation click.** This is an AWS anti-spam requirement and the only step outside Terraform.
- **Cost.** The fixed hourly cost is mainly the NAT gateway and 12 endpoint ENIs (6 services × 2 AZs). Destroy when done.
