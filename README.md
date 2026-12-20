# terraform-floci: 3-Tier AWS Architecture (learning project)

A hands-on project for learning Terraform by building a classic **3-tier architecture** on AWS.
Everything runs locally against [Floci](https://github.com/floci-io/floci), an open-source AWS emulator,
so there is no cloud account and no bill.

> This is a learning project. The code is written by hand, piece by piece, and the roadmap below
> shows what is done and what comes next.

## Target architecture

```mermaid
flowchart TB
    user([Users]) --> alb

    subgraph vpc[VPC]
        subgraph public[Public subnets: web tier]
            alb[Application Load Balancer]
            nat[NAT Gateway]
        end
        subgraph private[Private subnets: app tier]
            asg[EC2 Auto Scaling Group]
        end
        subgraph data[Private subnets: data tier]
            rds[(RDS database)]
        end
    end

    alb --> asg
    asg --> rds
    asg -. outbound internet .-> nat
```

| Tier | Purpose | AWS services |
|---|---|---|
| Web | Accepts traffic from the internet | ALB, public subnets, Internet Gateway |
| App | Runs the application, not reachable directly | EC2 + Auto Scaling, private subnets, NAT Gateway |
| Data | Stores data, reachable only from the app tier | RDS, private subnets, security groups |

## Roadmap

- [x] Remote state in S3 with native lock file (`use_lockfile`)
- [x] Separate environments (staging, production) as separate emulated accounts
- [x] VPC module with public and private subnets across 2 AZs
- [ ] NAT Gateway (in progress)
- [ ] Internet Gateway and route tables
- [ ] Security groups per tier
- [ ] Web tier: Application Load Balancer
- [ ] App tier: Launch template + Auto Scaling Group
- [ ] Data tier: RDS
- [ ] Move environments to Terragrunt (`live/<env>/<component>`)
- [x] CI pipeline (GitHub Actions run locally with `act`): fmt, validate, TFLint, plan comments on PRs (tfcmt)
- [x] CI: pass/fail statuses on PRs, required by a ruleset before merging
- [x] pre-commit hooks: fmt, validate, TFLint, secrets (gitleaks) on every commit
- [x] CD: `apply.sh` shows the plan, asks for confirmation, and only promotes to production what staging already runs
- [x] CI: security scanning with Checkov (pre-commit + required PR check); 2 findings to fix
- [x] CI: cost estimate on every PR (Infracost, needs a free API key)
- [x] Nightly drift detection (`drift.sh` + launchd, reports to GitHub issues)

CI/CD details, usage and roadmap: **[.github/CI.md](.github/CI.md)**.

## Repository layout

```
.
├── provider.tf          # S3 backend + AWS provider pointed at Floci
├── main.tf              # root module: wires modules together
├── variable.tf          # root input variables
├── staging.tfvars       # values for the staging environment
├── production.tfvars    # values for the production environment
├── modules/
│   └── vpc/             # VPC, subnets, NAT gateway (+ versions.tf: required versions)
├── .github/
│   ├── CI.md            # how the CI/CD pipeline works
│   ├── workflows/
│   │   ├── terraform.yaml   # the pipeline: checks, security, plan (+ cost), apply
│   │   └── drift.yaml       # nightly: does the real infrastructure match the code?
│   ├── actions/
│   │   ├── setup-tfcmt/     # installs tfcmt (plan/apply PR comments)
│   │   ├── setup-infracost/ # installs Infracost (cost comments)
│   │   └── commit-status/   # reports pass/fail to the PR
│   └── scripts/
│       ├── pr.sh            # push + open PR + run the plan pipeline
│       ├── apply.sh         # after merge: plan, confirm, apply one environment
│       └── drift.sh         # nightly drift check (install it with: drift.sh install)
├── .tflint.hcl          # TFLint rules
├── .checkov.yaml        # Checkov (security scan) settings
├── .pre-commit-config.yaml  # checks on every git commit
└── .actrc               # default flags for act
```

## Environments

Each environment is a Terraform **workspace** with a matching `.tfvars` file. Floci treats the
12-digit access key as the account ID, so each environment lives in its own emulated account.

| Environment | Workspace | Account (access key) | Region | VPC CIDR |
|---|---|---|---|---|
| Staging | `staging` | `222222222222` | `us-east-2` | `10.20.0.0/16` |
| Production | `production` | `333333333333` | `us-east-1` | `10.40.0.0/16` |

## Prerequisites

- [Docker](https://www.docker.com/)
- [Terraform](https://developer.hashicorp.com/terraform/install) 1.10 or newer (needed for `use_lockfile`)
- [AWS CLI](https://aws.amazon.com/cli/), only for creating the state bucket

## Getting started

### 1. Start Floci

```bash
docker compose up -d --wait
```

[`compose.yaml`](compose.yaml) keeps the emulated resources in `.floci-data/`, so they survive restarts
and `docker compose down`.

**Start again from zero** (deletes every emulated resource and all Terraform state, then do step 2 again):

```bash
docker compose down
rm -rf .floci-data
find live -type d -name .terragrunt-cache -prune -exec rm -rf {} +
docker compose up -d --wait
```

### 2. Create the state bucket (once)

The backend expects the bucket in `ap-south-1`:

```bash
AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test \
aws --endpoint-url http://localhost:4566 --region ap-south-1 \
  s3 mb s3://floci-3tier-tf-state-bucket
```

### 3. Deploy an environment

```bash
terraform init

terraform workspace select -or-create=true staging
terraform plan  -var-file=staging.tfvars -out=tfplan
terraform apply tfplan
```

For production, use the `production` workspace with `production.tfvars`.
**Always pair the workspace with its matching tfvars file.**

This manual flow is for first-time setup and experiments. Day-to-day changes go through the
pipeline instead: `.github/scripts/pr.sh` on a feature branch, review the plan comments, merge,
then `.github/scripts/apply.sh staging` and `.github/scripts/apply.sh production`.
See [.github/CI.md](.github/CI.md).

### 4. Clean up

```bash
terraform destroy -var-file=staging.tfvars
```

## Useful commands

```bash
terraform fmt -recursive      # format all files
terraform validate            # check syntax and types
terraform workspace show      # which environment am I in?
terraform state list          # what does Terraform manage here?
```

## Notes and lessons learned

- **The backend region must match the bucket's real region.** The bucket was created with the
  default AWS CLI region (`ap-south-1`), so the backend has to say `ap-south-1` too.
- **Commit `.terraform.lock.hcl`.** It pins provider versions and checksums so every machine
  and CI runner installs the same provider. It includes checksums for macOS and Linux.
- **Never commit state.** `*.tfstate` lives in the S3 backend and is git-ignored.
- **Inside a container (e.g. CI with `act`), `localhost` is the container itself.** Reach Floci
  at `http://host.docker.internal:4566` instead.
