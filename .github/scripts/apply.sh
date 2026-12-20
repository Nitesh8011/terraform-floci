#!/usr/bin/env bash
#
# Apply merged code to ONE environment (a folder in live/), after showing the
# plan and asking you to confirm. The apply itself runs in the pipeline (act):
# one unit at a time, dependencies first. It posts "Apply Result (<unit>)" on
# the merged PR.
#
# Promotion: production only accepts the exact commit staging already runs.
# Each successful apply moves the git tag applied/<env> to the applied commit
# and pushes it, so GitHub's Tags page shows what each environment runs.
#
# Usage:
#   .github/scripts/apply.sh central       # shared resources (flow log bucket, KMS)
#   .github/scripts/apply.sh staging
#   .github/scripts/apply.sh production

set -euo pipefail

APPLY_BRANCH="3-tier-architecture" # keep in step with APPLY_BRANCH in terraform.yaml
WORKFLOW=".github/workflows/terraform.yaml"

die() {
    echo "error: $*" >&2
    exit 1
}

# Record that $ENV now runs this commit: move tag applied/<env> here and push it.
mark_applied() {
    git tag --force "applied/$ENV" HEAD >/dev/null
    git push --force --quiet origin "refs/tags/applied/$ENV"
    echo "==> recorded: applied/$ENV -> $(git rev-parse --short HEAD)"
}

cd "$(git rev-parse --show-toplevel)"

# --- 1. Which environment ----------------------------------------------------
ENV="${1:-}"
case "$ENV" in
    central | staging | production) ;;
    *) die "usage: $0 central|staging|production" ;;
esac

# --- 2. Tools ----------------------------------------------------------------
for cmd in git gh terraform terragrunt jq act; do
    command -v "$cmd" >/dev/null || die "'$cmd' is not installed"
done
docker info >/dev/null 2>&1 || die "Docker is not running"
gh auth status >/dev/null 2>&1 || die "gh is not logged in (run: gh auth login)"

# AWS variables exported in your terminal would win over the keys in live/root.hcl,
# and Terragrunt would look for dependency outputs in the wrong account.
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_ENDPOINT_URL AWS_REGION

# --- 3. Only merged, up-to-date code -----------------------------------------
BRANCH=$(git branch --show-current)
[[ "$BRANCH" == "$APPLY_BRANCH" ]] ||
    die "apply only runs on $APPLY_BRANCH (you are on '$BRANCH'): git checkout $APPLY_BRANCH && git pull"

[[ -z "$(git status --porcelain)" ]] || die "uncommitted changes: apply only what's merged"

git fetch --quiet origin "$APPLY_BRANCH"
[[ "$(git rev-parse HEAD)" == "$(git rev-parse "origin/$APPLY_BRANCH")" ]] ||
    die "local $APPLY_BRANCH differs from GitHub: run git pull (and don't apply unpushed commits)"

# --- 4. Promotion: production only after staging ----------------------------
if [[ "$ENV" == production ]]; then
    git fetch --quiet --force origin "refs/tags/applied/staging:refs/tags/applied/staging" 2>/dev/null ||
        die "staging has never been applied: run $0 staging first"
    staging_sha=$(git rev-parse "applied/staging^{commit}")
    [[ "$staging_sha" == "$(git rev-parse HEAD)" ]] ||
        die "staging runs $(git rev-parse --short "$staging_sha"), not this commit: run $0 staging first"
    echo "==> staging already runs this commit: OK to promote"
fi

# --- 5. Show the plan --------------------------------------------------------
echo "==> plan for $ENV (commit $(git rev-parse --short HEAD))"
rc=0
units=""
[[ -d "live/$ENV" ]] && units=$(terragrunt find --working-dir "live/$ENV" --json --no-tips | jq -r '.[].path')
[[ -n "$units" ]] || die "no units (terragrunt.hcl) in live/$ENV: nothing to apply"

# Without remote_state the state file sits in .terragrunt-cache, and deleting
# that cache loses track of everything that was created.
while read -r unit; do
    config=$(terragrunt render --json --working-dir "live/$ENV/$unit" --no-tips) ||
        die "can't read live/$ENV/$unit"
    jq -e '.remote_state' >/dev/null <<<"$config" ||
        die "live/$ENV/$unit has no remote_state: add it to live/root.hcl first"
done <<<"$units"

terragrunt run --all --working-dir "live/$ENV" --non-interactive --no-tips -- \
    plan -input=false -detailed-exitcode || rc=$?
# -detailed-exitcode: 0 = no changes, 1 = error, 2 = changes to apply
case "$rc" in
    0)
        echo "==> $ENV already matches the code: nothing to apply"
        mark_applied # it does run this commit, so production may follow
        exit 0
        ;;
    2) ;;
    *) die "plan failed" ;;
esac

# --- 6. Confirm --------------------------------------------------------------
echo
echo "The pipeline will make a fresh plan of this same commit and apply it."
read -r -p "Type the environment name ($ENV) to apply, anything else to cancel: " answer
[[ "$answer" == "$ENV" ]] || die "cancelled, nothing applied"

# --- 7. Apply, then record it ------------------------------------------------
echo "==> applying $ENV with act"
act workflow_dispatch \
    -W "$WORKFLOW" \
    -e <(printf '{"ref":"refs/heads/%s","inputs":{"action":"apply","environment":"%s"}}' "$APPLY_BRANCH" "$ENV") \
    -s GITHUB_TOKEN="$(gh auth token)"

# Only reached if the apply succeeded (set -e stops the script on a failed apply).
mark_applied
