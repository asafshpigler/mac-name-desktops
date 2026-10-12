#!/usr/bin/env bash
#
# uninstall.sh — idempotently revert install.sh: stop the job, unregister
# it from launchd, remove the installed plist, and remove its log files.
#
# Usage:
#   ./uninstall.sh                  # auto-detect Label from the .plist in $(pwd)
#   ./uninstall.sh com.example.foo  # or pass the Label explicitly
#
# Env:
#   KEEP_LOGS=1   ./uninstall.sh    # leave StandardOutPath/StandardErrorPath files in place
#
# Safe to re-run: every step tolerates "already gone" state.

set -euo pipefail

if [[ "${OSTYPE:-}" != darwin* ]]; then
    echo "error: this script only works on macOS" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 1. Determine the Label to uninstall
# ---------------------------------------------------------------------------
LABEL="${1:-}"

if [[ -z "$LABEL" ]]; then
    candidates=()
    while IFS= read -r -d '' f; do
        candidates+=("$f")
    done < <(find "$(pwd)" -maxdepth 1 -name '*.plist' -print0)

    if [[ ${#candidates[@]} -eq 1 ]]; then
        LABEL="$(/usr/libexec/PlistBuddy -c 'Print :Label' "${candidates[0]}" 2>/dev/null || true)"
    fi

    if [[ -z "$LABEL" ]]; then
        echo "error: could not determine the Label automatically." >&2
        echo "       run this from the same directory as install.sh, or pass it directly:" >&2
        echo "       $0 com.example.foo" >&2
        exit 1
    fi
fi

DOMAIN="gui/$(id -u)"
SERVICE="$DOMAIN/$LABEL"
DEST="$HOME/Library/LaunchAgents/$LABEL.plist"

echo "==> uninstalling '$LABEL'"

# ---------------------------------------------------------------------------
# 2. Read log paths out of the installed plist BEFORE removing it,
#    so we know what (if anything) to clean up afterwards.
# ---------------------------------------------------------------------------
OUT_LOG=""
ERR_LOG=""
if [[ -f "$DEST" ]]; then
    OUT_LOG="$(/usr/libexec/PlistBuddy -c 'Print :StandardOutPath' "$DEST" 2>/dev/null || true)"
    ERR_LOG="$(/usr/libexec/PlistBuddy -c 'Print :StandardErrorPath' "$DEST" 2>/dev/null || true)"
fi

# ---------------------------------------------------------------------------
# 3. Stop + unregister from launchd. bootout errors if the job isn't
#    currently loaded — that's the expected/idempotent case, so ignore it.
# ---------------------------------------------------------------------------
echo "==> stopping + unregistering from launchd"
launchctl bootout "$SERVICE" 2>/dev/null || true

# ---------------------------------------------------------------------------
# 4. Remove the installed plist
# ---------------------------------------------------------------------------
if [[ -f "$DEST" ]]; then
    echo "==> removing $DEST"
    rm -f "$DEST"
else
    echo "==> $DEST already absent, skipping"
fi

# ---------------------------------------------------------------------------
# 5. Remove log files, unless the caller asked to keep them
# ---------------------------------------------------------------------------
if [[ "${KEEP_LOGS:-0}" == "1" ]]; then
    echo "==> KEEP_LOGS=1 set, leaving log files in place"
else
    for log in "$OUT_LOG" "$ERR_LOG"; do
        if [[ -n "$log" && -f "$log" ]]; then
            echo "==> removing log $log"
            rm -f "$log"
        fi
    done
fi

# ---------------------------------------------------------------------------
# 6. Confirm a clean state
# ---------------------------------------------------------------------------
if launchctl print "$SERVICE" >/dev/null 2>&1; then
    echo "==> warning: $SERVICE still appears registered with launchd" >&2
    exit 1
fi

echo "==> done: '$LABEL' fully uninstalled"
