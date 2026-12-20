#!/usr/bin/env bash
#
# Push the current branch, open (or reuse) its pull request, then run the
# Terraform plan pipeline locally with act. The pipeline posts the plan as
# a comment on the PR.
#
# Usage:
#   .github/scripts/pr.sh                # PR into 3-tier-architecture
#   BASE=master .github/scripts/pr.sh    # PR into another branch
#   SKIP_PLAN=1 .github/scripts/pr.sh    # push + PR only, don't run act

set -euo pipefail

BASE="${BASE:-3-tier-architecture}"
WORKFLOW=".github/workflows/terraform.yaml"
PROTECTED_BRANCHES=(master 3-tier-architecture)

die() {
    echo "error: $*" >&2
    exit 1
}

# Run from the repo root, wherever the script is called from.
cd "$(git rev-parse --show-toplevel)"

# --- 1. Tools --------------------------------------------------------------
for cmd in git gh terraform; do
    command -v "$cmd" >/dev/null || die "'$cmd' is not installed"
done
gh auth status >/dev/null 2>&1 || die "gh is not logged in (run: gh auth login)"

# Terragrunt is only needed once there is something in live/.
HAS_LIVE=""
if [[ -n "$(git ls-files 'live/*terragrunt.hcl')" ]]; then
    HAS_LIVE=1
    command -v terragrunt >/dev/null || die "'terragrunt' is not installed (brew install terragrunt)"
fi

if [[ -z "${SKIP_PLAN:-}" ]]; then
    command -v act >/dev/null || die "'act' is not installed (brew install act)"
    docker info >/dev/null 2>&1 || die "Docker is not running"
    [[ -s "$WORKFLOW" ]] || die "$WORKFLOW is missing or empty (or run with SKIP_PLAN=1)"
fi

# --- 2. Branch guard ---------------------------------------------------------
BRANCH=$(git branch --show-current)
[[ -n "$BRANCH" ]] || die "detached HEAD: check out a branch first"

for protected in "${PROTECTED_BRANCHES[@]}"; do
    if [[ "$BRANCH" == "$protected" ]]; then
        die "refusing to open a PR from protected branch '$BRANCH'"
    fi
done

# --- 3. Clean working tree ---------------------------------------------------
# Checks below run on the files on disk; they must match what gets pushed.
if [[ -n "$(git status --porcelain)" ]]; then
    git status --short >&2
    die "uncommitted changes: commit or stash them first"
fi

# --- 4. Fast local checks (fail before pushing) ------------------------------
echo "==> terraform fmt -check"
terraform fmt -check -recursive || die "files not formatted: run 'terraform fmt -recursive' and commit"

echo "==> terraform validate"
terraform validate

if [[ -n "$HAS_LIVE" ]]; then
    echo "==> terragrunt hcl fmt --check"
    terragrunt hcl fmt --check --working-dir live --no-tips ||
        die "live/ not formatted: run 'terragrunt hcl fmt --working-dir live' and commit"

    # Broken HCL, missing inputs, or inputs the module doesn't have.
    echo "==> terragrunt hcl validate --inputs"
    terragrunt hcl validate --inputs --strict --working-dir live --no-tips --log-level warn ||
        die "live/ has invalid Terragrunt config, see above"
fi

# Optional locally (the pipeline always runs it): catches lint issues before pushing.
if command -v tflint >/dev/null; then
    echo "==> tflint"
    tflint --init --recursive --config "$PWD/.tflint.hcl" >/dev/null
    tflint --recursive --config "$PWD/.tflint.hcl" --format compact
else
    echo "==> tflint not installed, skipping local lint (brew install tflint); the pipeline still runs it"
fi

# --- 5. Push -----------------------------------------------------------------
echo "==> pushing $BRANCH"
git push -u origin "$BRANCH"

# --- 6. Find or create the PR ------------------------------------------------
# Only reuse an OPEN PR; a merged/closed one from this branch doesn't count.
PR_NUMBER=$(gh pr view "$BRANCH" --json number,state \
    -q 'select(.state == "OPEN") | .number' 2>/dev/null || true)

if [[ -z "$PR_NUMBER" ]]; then
    echo "==> creating PR: $BRANCH -> $BASE"
    PR_URL=$(gh pr create --base "$BASE" --head "$BRANCH" --fill)
    PR_NUMBER="${PR_URL##*/}" # https://github.com/owner/repo/pull/7 -> 7
else
    echo "==> reusing open PR #$PR_NUMBER"
fi

echo "==> PR #$PR_NUMBER: $(gh pr view "$PR_NUMBER" --json url -q .url)"

# --- 7. Run the plan pipeline locally ----------------------------------------
if [[ -n "${SKIP_PLAN:-}" ]]; then
    echo "==> SKIP_PLAN set: not running act"
    exit 0
fi

# Cost estimate: the Infracost key from the environment, or the one saved by
# `infracost auth login`. No key = the pipeline skips the cost step.
secrets=(-s GITHUB_TOKEN="$(gh auth token)")
if [[ -z "${INFRACOST_API_KEY:-}" ]] && command -v infracost >/dev/null; then
    INFRACOST_API_KEY="$(infracost configure get api_key 2>/dev/null || true)"
fi
if [[ -n "${INFRACOST_API_KEY:-}" ]]; then
    secrets+=(-s INFRACOST_API_KEY="$INFRACOST_API_KEY")
else
    echo "==> no Infracost key: the plan runs without a cost estimate"
fi

# The pipeline plans the environments that still use workspaces (<env>.tfvars).
# Terragrunt units aren't planned on the PR yet: .github/CI.md, suggestion 10.
if [[ -n "$HAS_LIVE" ]]; then
    echo "==> note: live/ is checked above but not planned on the PR yet."
    echo "    see its plan with: terragrunt run --all --working-dir live/<env> -- plan"
fi

echo "==> running $WORKFLOW with act (plan for PR #$PR_NUMBER)"
act workflow_dispatch \
    -W "$WORKFLOW" \
    --input action=plan \
    --input pr_number="$PR_NUMBER" \
    "${secrets[@]}"
