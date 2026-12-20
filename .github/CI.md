# CI/CD for terraform-floci

How this repo's Terraform pipeline works today, how to use it, and what comes next.

The pipeline is GitHub Actions, but it **runs on this laptop with [`act`](https://github.com/nektos/act)**:
the infrastructure lives in [Floci](https://github.com/floci-io/floci) on `localhost:4566`, which
GitHub's cloud runners can't reach. GitHub still hosts the code, the pull requests, the plan
comments and the labels.

## Status

| Stage | Question it answers | Tool | Status |
|---|---|---|---|
| Format | Is the code formatted? | `terraform fmt` | ✅ Done |
| Validate | Is it valid Terraform? | `terraform validate` | ✅ Done |
| Lint | Correct beyond syntax (unused code, version pins, invalid AWS values)? | TFLint + `terraform` and `aws` rulesets | ✅ Done |
| Plan on PR | What will change in each environment? | `terraform plan` + tfcmt (PR comment and labels) | ✅ Done |
| Apply after merge | Deploy the merged code, report on the PR | `terraform apply` + tfcmt | 🟡 Built, first real run pending |
| Status on the PR | Did the local pipeline pass? (✅/❌ on the PR's commit) | GitHub commit status API | ✅ Done |
| Security scan | Is anything insecure? | Checkov (pre-commit + `security` job, required to merge) | ✅ Done, currently ❌ on 2 findings to fix |
| Cost on every PR | How much will this change cost per month? | Infracost (in the `plan` job, comment per environment) | 🟡 Built, needs your free API key |
| Nightly drift detection | Did anything change outside Terraform? Anything merged but not applied? | `drift.yaml` + launchd + GitHub issue | 🟡 Built, first real run after the first apply |

More ideas, in priority order: [Suggested additions](#suggested-additions).

## How it flows

```
0. EVERY COMMIT                           (git runs the pre-commit hooks)
   whitespace, YAML, large files, private keys, no commits to protected branches,
   terraform fmt → validate → tflint, Checkov (security), gitleaks (secrets)

1. OPEN / UPDATE A PR                     (you run .github/scripts/pr.sh)
   pr.sh   clean tree? → fmt → validate → tflint → git push → open/reuse PR #N
           └─► act workflow_dispatch --input action=plan --input pr_number=N
                 │   Docker containers
                 ├─ checks            fmt → init → validate → tflint
                 ├─ security          Checkov  (in parallel with checks)
                 │                    every job also reports pending → success/failure on the commit
                 ├─ plan (staging)    tfcmt plan  ─► comment + label on PR #N
                 │                    infracost   ─► cost comment on PR #N   (if a key is set)
                 └─ plan (production) the same for production

2. REVIEW AND MERGE                       (on GitHub)

3. APPLY                                  (you run .github/scripts/apply.sh, on 3-tier-architecture)
   apply.sh staging     pulled? → plan → type "staging" → act apply  ─► "Apply Result (staging)" on PR #N
   apply.sh production  staging has this commit? → plan → type "production" → act apply ─► "Apply Result (production)" on PR #N
   each successful apply moves the git tag applied/<env> to that commit (visible under Tags on GitHub)

4. EVERY NIGHT                            (launchd on the Mac runs .github/scripts/drift.sh)
   drift.sh  fresh copy of origin/3-tier-architecture → act drift.yaml (per environment)
             plan -refresh-only (changed by hand?) + plan (merged, not applied?)
             ─► GitHub issue "Drift detected: <env>", closed again when clean
```

## Using it

### Prerequisites

| Tool | Install | Used for |
|---|---|---|
| Docker Desktop | docker.com | `act` runs every job in a container; Floci runs in Docker too |
| act | `brew install act` | runs the workflow locally |
| gh | `brew install gh`, then `gh auth login` | push, PRs; its token lets the pipeline comment |
| terraform | `brew install terraform` | local checks in `pr.sh` |
| tflint | `brew install tflint` | local lint in `pr.sh` and the pre-commit hooks (the pipeline runs it anyway) |
| pre-commit, gitleaks | `brew install pre-commit gitleaks`, then `pre-commit install` once per clone | checks on every `git commit` (see [pre-commit hooks](#pre-commit-hooks)) |
| terragrunt | `brew install terragrunt` | `live/`: checks in `pr.sh` and the pre-commit hooks, applies in `apply.sh` |
| infracost (optional) | `brew install infracost`, then `infracost auth login` (free account) | `pr.sh` reads the saved key and passes it to the pipeline; without it, no cost comment |

Floci must be running and reachable on `localhost:4566` (see [README](../README.md#getting-started)).

### Open or update a pull request

```bash
git checkout -b feature/<something>       # never work on 3-tier-architecture or master directly
# ...edit, commit...
.github/scripts/pr.sh                     # checks, push, PR, pipeline, plan comments
```

Run it again after every new commit: it reuses the open PR and **updates** the same plan comments.
`SKIP_PLAN=1 .github/scripts/pr.sh` pushes and opens the PR without running the pipeline.

### Apply after merging

```bash
git checkout 3-tier-architecture && git pull
.github/scripts/apply.sh staging       # check staging, then:
.github/scripts/apply.sh production
```

`apply.sh`:

1. refuses unless you're on `3-tier-architecture`, with no uncommitted changes, and exactly
   in sync with GitHub (catches a forgotten `git pull`)
2. **production only:** refuses unless staging already runs this exact commit
   (the `applied/staging` tag points to it)
3. shows the plan for that environment, and stops if there's nothing to change
4. asks you to **type the environment name** to confirm
5. applies: with the pipeline's apply job (`act`) or with Terragrunt, see below
6. moves the tag `applied/<env>` to this commit and pushes it: GitHub's **Tags** page shows
   which commit each environment runs

The apply job itself also refuses any branch other than `3-tier-architecture`.

**Workspace or Terragrunt?** `apply.sh` picks by what exists:

| Exists | Applied with |
|---|---|
| `<env>.tfvars` (even if `live/<env>/` exists too) | Workspace, through the pipeline. The state is still there. |
| only `live/<env>/` | `terragrunt run --all` from your Mac: units in dependency order, no PR comment. Refuses if a unit has no `remote_state`. |

So an environment switches to Terragrunt when you delete its `.tfvars`. Do that only **after**
migrating its state, otherwise Terragrunt creates everything a second time.

#### The same ideas on a real cloud pipeline

| Here (`apply.sh`, local) | On GitHub's cloud runners |
|---|---|
| You run it after merging | `on: push: branches: [main]` starts it on merge |
| On the branch and in sync with GitHub | The runner checks out exactly the merged commit |
| You type the environment name | A GitHub **Environment** with *required reviewers*: the job pauses until someone clicks **Approve** |
| Staging before production (`applied/staging` tag) | `apply-production` has `needs: apply-staging` in the same run, so it's the same commit |
| `applied/<env>` tag | **Deployments**: every job with `environment:` is recorded with its commit and time |
| Your `gh` token | OIDC: only the `production` environment can get production credentials |

### Nightly drift check

```bash
.github/scripts/drift.sh                  # run it now
.github/scripts/drift.sh install          # every night at 02:00 (or: install 07:30)
launchctl kickstart gui/$(id -u)/com.terraform-floci.drift   # trigger the installed job once
tail -f ~/Library/Logs/terraform-floci-drift.log             # its output
.github/scripts/drift.sh uninstall        # stop it
```

`drift.sh` never touches your working copy. It keeps its own clone in `~/.cache/terraform-floci-drift`,
resets it to `origin/3-tier-architecture`, and runs [`drift.yaml`](workflows/drift.yaml) there with
`act`. If something is off you get a macOS notification and a GitHub issue per environment
(label `drift`), with the resources and what to do. The next clean run closes the issue.

Needs, at run time: the Mac awake (launchd catches up after sleep, not after shutdown), Docker
running, Floci up. Otherwise it notifies you and exits. The installed job runs the script from
this folder, so keep the repo where it is (reinstall if you move it).

### Run parts by hand (no push, no comments)

```bash
act -l                                                                 # list jobs
act workflow_dispatch -W .github/workflows/terraform.yaml -j checks --input action=plan
act workflow_dispatch -W .github/workflows/terraform.yaml --input action=plan   # plans; comment printed, not posted
```

## Files

| File | Role | Started by |
|---|---|---|
| [`.github/scripts/pr.sh`](scripts/pr.sh) | Launcher on your Mac: guards, local checks, push, PR, starts `act` | You |
| [`.github/scripts/apply.sh`](scripts/apply.sh) | After merging: guards, shows the plan, asks you to confirm, starts the apply job | You |
| [`.github/scripts/drift.sh`](scripts/drift.sh) | Nightly: fresh clone of the merged code, starts the drift workflow; `install` / `uninstall` the launchd job | launchd (or you) |
| [`.github/workflows/terraform.yaml`](workflows/terraform.yaml) | The pipeline: `checks`, `security`, `plan` (per environment, with cost), `apply` | `act` |
| [`.github/workflows/drift.yaml`](workflows/drift.yaml) | Drift check per environment, reports to GitHub issues | `act`, from `drift.sh` |
| [`.github/actions/setup-tfcmt/action.yml`](actions/setup-tfcmt/action.yml) | Reusable step: downloads tfcmt, verifies its SHA-256, adds it to PATH | `plan` and `apply` jobs |
| [`.github/actions/setup-infracost/action.yml`](actions/setup-infracost/action.yml) | Same for Infracost | `plan` job (only with a key) |
| [`.github/actions/commit-status/action.yml`](actions/commit-status/action.yml) | Reusable step: posts a commit status (pending / success / failure) to GitHub | every job, at its start and end |
| [`.tflint.hcl`](../.tflint.hcl) | TFLint rules and pinned plugin versions | `checks` job, `pr.sh`, pre-commit |
| [`.checkov.yaml`](../.checkov.yaml) | Checkov settings (what to scan, output) | `security` job and pre-commit |
| [`.pre-commit-config.yaml`](../.pre-commit-config.yaml) | Hooks that run on every `git commit` | git (after `pre-commit install`) |
| [`.actrc`](../.actrc) | Default `act` flags: runner image, `linux/amd64` | `act` |

## The stages in detail

### pre-commit hooks

The fastest feedback: checks on your staged files **at every `git commit`**, before anything is
pushed. A failing hook stops the commit. `terraform_fmt` and `terragrunt_fmt` fix and
stage files themselves, and fail only if they can't format one. The whitespace and final newline hooks
also fix files, but stop the commit: `git add` the fixes and commit again.

| Hook | Catches |
|---|---|
| `trailing-whitespace`, `end-of-file-fixer` | Messy diffs |
| `check-yaml` | A broken workflow or action file |
| `check-merge-conflict` | Leftover `<<<<<<<` markers |
| `check-added-large-files` | A state file or Floci data committed by mistake |
| `detect-private-key` | SSH/TLS private keys |
| `no-commit-to-branch` | Commits on `master` / `3-tier-architecture` (use a feature branch) |
| `terraform_fmt`, `terraform_validate`, `terraform_tflint` | Same as the pipeline's `checks` job |
| `terragrunt_fmt`, `terragrunt_validate` | Unformatted or broken HCL in `live/`, inputs that are missing or that the module doesn't have |
| `checkov` | Security misconfigurations (runs the pinned Checkov Docker image when `.tf` files are staged) |
| `gitleaks` | Access keys, tokens, passwords (output is redacted) |

```bash
pre-commit run --all-files     # whole repo
pre-commit autoupdate          # bump the pinned rev: versions
git commit --no-verify         # skip the hooks (emergencies only; CI still checks)
```

Hooks are only a convenience: they run on your machine and can be skipped, so the pipeline
keeps running the same checks.

### `checks`: every run

`fmt -check` → `init -backend=false` → `validate` → `tflint --init` → `tflint --recursive`.
No state access, so it's fast. `plan` and `apply` wait for it (`needs: checks`), so a lint
error stops everything.

### `security`: every run

Runs **in parallel with `checks`**: installs the pinned Checkov with `pipx`, then
`checkov --config-file .checkov.yaml`. Any failed check fails the job, and its PR status
`terraform/security` shows a summary such as
`Checkov: 2 failed (CKV2_AWS_11, CKV2_AWS_12), 1 passed`. The details are in the `act` log,
or run the same scan locally:

```bash
pre-commit run checkov --all-files
# or: docker run --rm -v "$PWD:/src" -w /src bridgecrew/checkov:3.4.14 --config-file .checkov.yaml
```

`plan` doesn't wait for it (you still see the plan of an insecure change), but **`apply` does**
(`needs: [checks, security]`), and the ruleset requires `terraform/security` before merging.

**Fixing or skipping a finding:** fix the code, or, when it's a deliberate decision, skip it
**on the resource, with a reason** (reviewed in the PR like any other change):

```hcl
resource "aws_vpc" "primary_vpc" {
  #checkov:skip=CKV2_AWS_11:flow logs are added with the logging setup
  ...
```

Free Checkov has **no severities** (those come from the paid Prisma Cloud), so every failed
check counts. Avoid `skip-check` in `.checkov.yaml`: it hides a check everywhere, with no reason
next to the code.

### `plan`: when `action=plan`

Runs once per environment (matrix: `staging`, `production`) in separate containers.
`tfcmt ... plan -patch -- terraform plan` posts one comment per environment:

- resources grouped as Create / Update / Delete / Replace
- a ⚠️ warning when anything is destroyed
- the full plan, collapsed
- drift ("changed outside of Terraform"), collapsed

It also sets a label per environment: `<env>/add-or-update` (blue), `<env>/destroy` (red),
`<env>/no-changes` (green). Re-runs update the same comment.

### `apply`: when `action=apply`

Branch guard → init → workspace → `terraform plan -out=tfplan` → `tfcmt apply -- terraform apply tfplan`.
tfcmt finds the merged PR from the commit and posts "Apply Result (<env>)" on it.

### Status on the PR

GitHub only shows ✅/❌ for runs it does itself. This pipeline runs on the laptop, so each job
reports its own result through the **commit status API**
(`POST /repos/{owner}/{repo}/statuses/{sha}`), the same API Jenkins and other external CI
systems use:

| Context (name on the PR) | Posted by |
|---|---|
| `terraform/checks` | `checks` job |
| `terraform/security` | `security` job (Checkov) |
| `terraform/plan (staging)`, `terraform/plan (production)` | `plan` jobs |
| `terraform/apply (<env>)` | `apply` job (on the merge commit, not on a PR) |

Each job posts `pending` right after checkout, and its result (`${{ job.status }}`) in a final
step with `if: always()`, so failures are reported too. Statuses go on `GITHUB_SHA`, the
commit you ran, which must be pushed (`pr.sh` pushes first). Without a token, or for an
unpushed commit, the step only warns and never fails the job.

If an `act` run is killed halfway, its status stays `pending` until the next run.

#### Require them before merging (ruleset)

Once the contexts have been reported at least once, GitHub can **require** them on
`3-tier-architecture`. The names must match exactly:

```
terraform/checks
terraform/security
terraform/plan (staging)
terraform/plan (production)
```

(Not `terraform/apply (...)`: apply only runs after merging, so a PR never has it.)

*Settings → Rules → Rulesets → New branch ruleset*:

| Field | Value |
|---|---|
| Enforcement status | Active |
| Bypass list | Empty, so even the repo owner can't merge a red PR |
| Target branches | Include by pattern: `3-tier-architecture` |
| Rule | *Require status checks to pass*, then add the four names above |

> ⚠️ Set each check's source to **Any source**. The statuses are posted with your `gh` token,
> not by GitHub Actions. A check locked to "GitHub Actions" never arrives, and the PR stays
> blocked forever.

Optional: *Require branches to be up to date before merging*, which is stricter: when the base
branch moves ahead, update the branch and run `pr.sh` again.

Same ruleset from the terminal (no `integration_id` = any source):

```bash
gh api -X POST repos/{owner}/{repo}/rulesets --input - <<'JSON'
{
  "name": "terraform pipeline must pass",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/3-tier-architecture"], "exclude": [] } },
  "rules": [{
    "type": "required_status_checks",
    "parameters": {
      "strict_required_status_checks_policy": false,
      "required_status_checks": [
        { "context": "terraform/checks" },
        { "context": "terraform/security" },
        { "context": "terraform/plan (staging)" },
        { "context": "terraform/plan (production)" }
      ]
    }
  }]
}
JSON
```

What changes once it's active:

- The merge button stays disabled until all four are ✅ **on the PR's latest commit**: run
  `pr.sh` after every push.
- Direct pushes to `3-tier-architecture` are blocked: every change goes through a PR.
- `apply.sh` still works: it only pushes `applied/*` tags, which a branch ruleset doesn't cover.
- Test it: `SKIP_PLAN=1 .github/scripts/pr.sh` pushes without running the pipeline; the PR shows
  "4 expected checks" and can't be merged.

### Design decisions

| Decision | Why |
|---|---|
| Only `workflow_dispatch`, no `pull_request` trigger | GitHub would also run it in the cloud and fail (no Floci there) |
| Push and PR in `pr.sh`, not in the workflow | Containers don't have your git and gh logins |
| `host.docker.internal:4566` in the pipeline | Inside a container, `localhost` is the container itself |
| Workspace and tfvars both come from one value | A staging workspace can never run with production values |
| All tool versions pinned | A tool release can't silently change the pipeline |

### Version pins

| What | Version | Change it in |
|---|---|---|
| Terraform | 1.14.3 | `TF_VERSION` in **both** workflows (keep in step with your local version) |
| AWS provider | ~> 6.0 (exact version in the lock file) | `provider.tf`, `.terraform.lock.hcl` |
| tfcmt | 4.14.21 | `TFCMT_VERSION` in the workflow |
| TFLint | v0.66.0 | `TFLINT_VERSION` in the workflow |
| TFLint rulesets | terraform 0.17.0, aws 0.50.0 | `.tflint.hcl` |
| Checkov | 3.4.14 | `CHECKOV_VERSION` in the workflow **and** the image tag in `.pre-commit-config.yaml` |
| Infracost | 0.10.50 | `INFRACOST_VERSION` in the workflow |
| pre-commit hooks | see each `rev:` | `.pre-commit-config.yaml` (`pre-commit autoupdate`) |
| act runner image | `catthehacker/ubuntu:act-latest` | `.actrc` |

---

## Roadmap

### 1. Security scanning ✅ (Checkov)

**Done:** Checkov runs in pre-commit and as the pipeline's `security` job, and the ruleset
requires `terraform/security`, so an insecure change can't be merged (see
[`security`: every run](#security-every-run)).

**Why Checkov:** more Terraform policies than Trivy, **graph checks** (`CKV2_*`) that look at how
resources connect ("is a flow log attached to this VPC?"), custom policies in plain YAML, and it
also scans Kubernetes, Helm, Dockerfiles, CloudFormation and GitHub Actions files.

**Open findings (to fix):**

| Check | Resource | Fix |
|---|---|---|
| `CKV2_AWS_12` default security group doesn't restrict all traffic | `module.vpc_module.aws_vpc.primary_vpc` | `aws_default_security_group` for the VPC with no ingress/egress rules |
| `CKV2_AWS_11` VPC flow logs not enabled | same | `aws_flow_log` to S3 or CloudWatch Logs (the destination gets scanned too) |

**How organisations use Checkov, and what's next here:**

| Practice | Status here |
|---|---|
| Pre-commit / IDE plugin for instant feedback | ✅ pre-commit hook |
| Required PR check that blocks the merge | ✅ `terraform/security` in the ruleset |
| Never apply code that fails the scan | ✅ `apply` needs `security` |
| Skips only inline, with a reason, reviewed in the PR | ✅ the rule (see above) |
| Pinned version, upgraded deliberately | ✅ 3.4.14 |
| **SARIF** upload to *Security → Code scanning* (findings shown on the PR's code, tracked over time) | Next (free for public repos) |
| **Baseline** for existing code (`--create-baseline`): fail only on *new* findings while old ones are paid down | Not needed (findings are few) |
| **Custom policies** (YAML) for company rules, e.g. "every resource has `Project` and `Environment` tags", in a shared policy repo used with `--external-checks-dir` | Later, with policy as code |
| **Scan the plan JSON** too (`checkov -f plan.json`): sees final values after variables and modules | Later |
| **Also scan the workflows** (`framework: github_actions`) | Later |
| **Trivy for container images** (CVEs), next to Checkov for IaC | When the app tier has images |
| Central dashboard (Prisma Cloud, paid) | Not for this project |

### 2. Cost estimate on every PR ✅ (Infracost)

**Built:** the `plan` job prices each environment's saved plan and posts a cost comment next to
the plan comment. Missing: your API key, then the first run.

**One-time setup:**

```bash
brew install infracost
infracost auth login          # free account; saves the key in ~/.config/infracost
```

`pr.sh` reads that key (or `INFRACOST_API_KEY` from your environment) and passes it to `act` as a
secret. With no key the pipeline prints a notice and skips the cost step.

**How it works** (in the `plan` job, after tfcmt):

1. `terraform show -json tfplan > plan.json`: the plan holds the **current state and the planned
   one**, so the estimate is a *diff* ("+$32/month") as well as a new total
2. `infracost breakdown --path plan.json --project-name <env>`: prices it with **AWS list prices**
   for the region in the tfvars (Floci is free; this is what it would cost on AWS)
3. `infracost comment github --behavior update --tag infracost-<env>`: one comment per
   environment, updated in place on every run

**Choices worth knowing:**

- **Informational, not a gate:** `continue-on-error`, no commit status, not in the ruleset. A pricing
  API outage shouldn't block a merge. Organisations that gate on cost use *Infracost policies* or
  a budget threshold, usually as a warning first.
- **Nothing uploaded:** `INFRACOST_ENABLE_CLOUD=false`. The CLI only sends the price-relevant
  attributes (type, region, size) to the pricing API, never the plan or state.
- **Usage-based costs** (NAT Gateway data processed, S3 requests) show as "depends on usage". An
  `infracost-usage.yml` with estimates (`--usage-file`) fills them in.

**What you'll see:** the VPC and subnets are free; the NAT Gateway has an hourly charge (about
$32/month in us-east-1) plus data processing, so it's the first real cost.

### 3. Nightly drift detection ✅

**Built:** [`drift.yaml`](workflows/drift.yaml) + [`drift.sh`](scripts/drift.sh) (see
[Nightly drift check](#nightly-drift-check) to install it). It can only find something once an
environment has been applied; until then it reports "never applied, nothing to compare".

**Two questions per environment:**

| Check | Command | Finds |
|---|---|---|
| Drift | `terraform plan -refresh-only` | Real infrastructure ≠ state: changed or deleted **outside Terraform** |
| Pending | `terraform plan` | Code ≠ real infrastructure: **merged but not applied** (or drift the next apply would undo) |

The resource lists come from the plan JSON (`resource_drift`, `resource_changes`), not only the exit
code, so a changed output alone doesn't count as drift.

**Reporting:** an issue "Drift detected: `<env>`" (label `drift`) listing the resources and what to
do, updated each night while it lasts and **closed automatically** by the next clean run. The job
fails, so `drift.sh` sends a macOS notification. (Issues opened with your own token don't notify
you on GitHub, hence the notification.)

**Why local `launchd`, not `on: schedule`:** GitHub would also run a scheduled workflow in the
cloud, fail every night (no Floci), and email you.

**Test it** once staging is applied:

```bash
aws --endpoint-url http://localhost:4566 --region us-east-2 ec2 create-tags \
  --resources <vpc-id> --tags Key=EditedBy,Value=hand
.github/scripts/drift.sh      # -> issue "Drift detected: staging"
.github/scripts/apply.sh staging   # undo it, then run drift.sh again -> issue closed
```

**What organisations add on top:** Slack or Teams alerts instead of issues, checks every few
hours, and auto-remediation for some resources (re-apply automatically), usually through
Terraform Cloud, Spacelift or env0, which have drift detection built in.

---

## Suggested additions

In the order I'd do them, after the three above:

| # | Addition | Why | Effort |
|---|---|---|---|
| 1 | ✅ **`apply.sh` with a confirmation step** | Done. Shows the plan and asks you to type the environment name before applying. The pipeline still re-plans right before applying; the shown plan is of the same commit and state, seconds earlier. | Small |
| 2 | ✅ **Promotion: production only after staging** | Done. Every apply moves the `applied/<env>` tag; production is refused unless `applied/staging` is the same commit. | Small |
| 3 | ✅ **Pipeline status on the PR** | Done: every job posts `terraform/...` commit statuses. Requiring them with a ruleset is a repo setting, see [Require them before merging](#require-them-before-merging-ruleset). | Small |
| 4 | ✅ **pre-commit hooks** ([pre-commit-terraform](https://github.com/antonbabenko/pre-commit-terraform)) | Done: hygiene, fmt, validate, tflint, Checkov and gitleaks on every `git commit`. | Small |
| 5 | **Renovate or Dependabot** | Automatic PRs when Terraform, the AWS provider, the TFLint rulesets, tfcmt or the actions have new versions. They run on GitHub and don't need Floci. | Small |
| 6 | **Pin actions to commit SHAs** | `uses: actions/checkout@<sha>` instead of `@v4`. A moved tag can't swap in malicious code (this happened to `tj-actions/changed-files` in 2025). Renovate keeps the SHAs updated. | Small |
| 7 | **Policy as code** with OPA / Conftest | Company rules checked on the plan JSON. Examples: every resource has `Project` and `Environment` tags; no `0.0.0.0/0` ingress except port 443 on the ALB; production only in approved regions. | Medium |
| 8 | **`terraform test`** for the VPC module | Builds the module in Floci, checks subnet count, CIDRs and tags, then destroys it. Runs in `checks`. | Medium |
| 9 | **terraform-docs** | Generates each module's README (inputs and outputs) and fails CI if it's out of date | Small |
| 10 | **Adjust for Terragrunt** | Scripts and hooks: done. The workflows still only plan the workspace environments. Needs Terragrunt in the container and the Floci URL from an environment variable in `root.hcl` (`localhost` doesn't work there). When environments move to `live/<env>/<component>`, the plan matrix becomes one job per folder (or `terragrunt run --all plan`), and tfcmt's `target` becomes the folder name | Medium |

### Things to keep as they are

- **No self-hosted GitHub runner.** This repo is public: anyone's pull request from a fork
  could run code on your Mac.
- **No `pull_request` or `schedule` triggers** while the infrastructure is local.
- **The token** is your `gh` login token. In a company it would be a bot or GitHub App token
  with only the permissions listed in the workflow.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `dial tcp ... localhost:4566: connection refused` inside the pipeline | Using `localhost` in a container | The pipeline must use `host.docker.internal` (set in the workflow's `env`) |
| `requested bucket from "us-east-1", actual location "ap-south-1"` | Backend region doesn't match the bucket | Backend `region` must be the bucket's real region (`ap-south-1`) |
| First `act` run asks which image to use | No `.actrc` | `.actrc` sets `catthehacker/ubuntu:act-latest` |
| An action fails with an architecture error on Apple Silicon | arm64 vs amd64 | `.actrc` has `--container-architecture linux/amd64` |
| `tflint --init` fails with a rate-limit error | Unauthenticated GitHub downloads | Pass `-s GITHUB_TOKEN="$(gh auth token)"` to `act` |
| tfcmt posts "It failed to parse the result" | Terraform's output format changed | Upgrade `TFCMT_VERSION`; the plan itself is fine |
| `pr.sh`: "uncommitted changes" | Intentional guard | Commit or stash first |
| Apply job: "apply only runs on 3-tier-architecture" | Intentional guard | Merge, then `git checkout 3-tier-architecture && git pull` |
