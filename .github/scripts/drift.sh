#!/usr/bin/env bash
#
# Nightly drift check: runs .github/workflows/drift.yaml with act against the
# latest 3-tier-architecture from GitHub, and reports to GitHub issues.
#
# Usage:
#   .github/scripts/drift.sh                 # run the check now
#   .github/scripts/drift.sh install [HH:MM] # run it every night (default 02:00) with launchd
#   .github/scripts/drift.sh uninstall       # stop the nightly run
#
# It never touches your working copy: it checks a separate clone (DRIFT_DIR),
# reset to origin/3-tier-architecture before each run. That way the check sees
# exactly the merged code, whatever branch you are on or have uncommitted.
#
# Written for macOS's /bin/bash (3.2), which is what launchd uses.

set -euo pipefail

APPLY_BRANCH="3-tier-architecture"
WORKFLOW=".github/workflows/drift.yaml"
LABEL="com.terraform-floci.drift"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/terraform-floci-drift.log"
DRIFT_DIR="${DRIFT_DIR:-$HOME/.cache/terraform-floci-drift}"
FLOCI_URL="http://localhost:4566"

# launchd starts jobs with a bare PATH (/usr/bin:/bin:...): add Homebrew and Docker.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

die() {
    echo "error: $*" >&2
    notify "drift check could not run: $*"
    exit 1
}

# macOS notification: at night nobody is watching the terminal.
notify() {
    osascript -e "display notification \"$1\" with title \"terraform drift\"" 2>/dev/null || true
}

# Absolute path of this script, for the launchd job.
SCRIPT="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

install_job() {
    local time="${1:-02:00}"
    [[ "$time" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] || die "time must be HH:MM, got '$time'"
    local hour=$((10#${BASH_REMATCH[1]})) minute=$((10#${BASH_REMATCH[2]}))

    mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
    # StartCalendarInterval: if the Mac is asleep at that time, launchd runs the
    # job when it wakes up. If it is switched off, that night is skipped.
    cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$SCRIPT</string>
    </array>
    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>$hour</integer>
        <key>Minute</key>
        <integer>$minute</integer>
    </dict>
    <key>StandardOutPath</key>
    <string>$LOG</string>
    <key>StandardErrorPath</key>
    <string>$LOG</string>
</dict>
</plist>
EOF
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true # reinstall = replace
    launchctl bootstrap "gui/$(id -u)" "$PLIST"
    echo "==> nightly drift check installed: every day at $time"
    echo "    runs:   $SCRIPT"
    echo "    log:    $LOG"
    echo "    now:    launchctl kickstart gui/$(id -u)/$LABEL   (run it once to test)"
    echo "    remove: $0 uninstall"
}

uninstall_job() {
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    echo "==> nightly drift check removed"
}

run_check() {
    echo "===== drift check $(date '+%Y-%m-%d %H:%M:%S') ====="

    # --- 1. Tools and services -------------------------------------------------
    for cmd in git gh act docker curl; do
        command -v "$cmd" >/dev/null || die "'$cmd' is not installed (or not on PATH)"
    done
    docker info >/dev/null 2>&1 || die "Docker is not running"
    curl -s -o /dev/null "$FLOCI_URL" || die "Floci is not reachable at $FLOCI_URL"
    local token
    token="$(gh auth token 2>/dev/null)" || die "gh is not logged in (run: gh auth login)"

    # --- 2. A clean copy of the merged code --------------------------------------
    # The repo is public, so the https URL needs no SSH key (launchd may not have
    # your ssh-agent). act reads owner/repo from this clone's origin.
    local repo url
    # (launchd starts in /, so ask gh from inside this script's repo)
    repo="$(cd "$(dirname "$SCRIPT")" && gh repo view --json nameWithOwner -q .nameWithOwner)" ||
        die "can't find the GitHub repo"
    url="https://github.com/$repo.git"
    if [[ ! -d "$DRIFT_DIR/.git" ]]; then
        echo "==> first run: cloning $repo into $DRIFT_DIR"
        git clone --quiet "$url" "$DRIFT_DIR"
    fi
    cd "$DRIFT_DIR"
    git fetch --quiet origin "$APPLY_BRANCH"
    # -B: a real branch, so the run's github.ref is refs/heads/3-tier-architecture
    git checkout --quiet -B "$APPLY_BRANCH" "origin/$APPLY_BRANCH"
    git reset --quiet --hard "origin/$APPLY_BRANCH"
    git clean --quiet -fdx # leftovers from a previous run
    echo "==> checking $APPLY_BRANCH at $(git rev-parse --short HEAD): $(git log -1 --format=%s)"

    [[ -f "$WORKFLOW" ]] || die "$WORKFLOW is not on $APPLY_BRANCH yet (merge it first)"

    # --- 3. Run the workflow -------------------------------------------------------
    if act workflow_dispatch -W "$WORKFLOW" -s GITHUB_TOKEN="$token"; then
        echo "==> no drift"
    else
        notify "staging or production does not match the code: see the drift issues on GitHub"
        echo "==> drift found or the check failed: see the log above and the 'drift' issues"
        exit 1
    fi
}

case "${1:-run}" in
    run) run_check ;;
    install) install_job "${2:-}" ;;
    uninstall) uninstall_job ;;
    *) echo "usage: $0 [run | install [HH:MM] | uninstall]" >&2; exit 2 ;;
esac
