#!/usr/bin/env bash
#
# install.sh — idempotently install a LaunchAgent from the current directory.
#
# Usage:
#   ./install.sh                 # auto-detect the single *.plist in $(pwd)
#   ./install.sh path/to/foo.plist   # or point at one explicitly
#
# Safe to re-run: re-running updates the installed plist and re-registers
# the job without creating duplicates or erroring on "already loaded".

set -euo pipefail

if [[ "${OSTYPE:-}" != darwin* ]]; then
    echo "error: this script only works on macOS" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 1. Locate the source plist
# ---------------------------------------------------------------------------
PLIST_SRC="${1:-}"

if [[ -z "$PLIST_SRC" ]]; then
    candidates=()
    while IFS= read -r -d '' f; do
        candidates+=("$f")
    done < <(find "$(pwd)" -maxdepth 1 -name '*.plist' -print0)

    if [[ ${#candidates[@]} -eq 0 ]]; then
        echo "error: no .plist file found in $(pwd); pass one explicitly:" >&2
        echo "       $0 path/to/foo.plist" >&2
        exit 1
    elif [[ ${#candidates[@]} -gt 1 ]]; then
        echo "error: multiple .plist files found in $(pwd); specify which one:" >&2
        printf '  %s\n' "${candidates[@]}" >&2
        exit 1
    fi
    PLIST_SRC="${candidates[0]}"
fi

if [[ ! -f "$PLIST_SRC" ]]; then
    echo "error: plist not found: $PLIST_SRC" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 2. Build first. If a compile.sh sits next to the plist, run it so we
#    never install/register a stale binary. Optional by convention: repos
#    without a compile step (e.g. a prebuilt tool with no build step) just
#    skip this.
# ---------------------------------------------------------------------------
SRC_DIR="$(cd "$(dirname "$PLIST_SRC")" && pwd)"
COMPILE_SCRIPT="$SRC_DIR/compile.sh"

if [[ -f "$COMPILE_SCRIPT" ]]; then
    echo "==> building via $COMPILE_SCRIPT"
    ( cd "$SRC_DIR" && bash "$COMPILE_SCRIPT" )
else
    echo "==> no compile.sh found next to $PLIST_SRC, skipping build step"
fi

# ---------------------------------------------------------------------------
# 3. Validate it and pull out the bits we need
# ---------------------------------------------------------------------------
echo "==> validating $PLIST_SRC"
plutil -lint "$PLIST_SRC"

LABEL="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$PLIST_SRC" 2>/dev/null || true)"
if [[ -z "$LABEL" ]]; then
    echo "error: could not read a Label key from $PLIST_SRC" >&2
    exit 1
fi

DEST_DIR="$HOME/Library/LaunchAgents"
DEST="$DEST_DIR/$LABEL.plist"
DOMAIN="gui/$(id -u)"
SERVICE="$DOMAIN/$LABEL"

echo "==> installing '$LABEL'"
echo "    source: $PLIST_SRC"
echo "    dest:   $DEST"

# ---------------------------------------------------------------------------
# 3a. ProgramArguments[0] is executed directly by launchd (no shell), so it
#     must actually have the executable bit set. This is easy to lose on a
#     fresh git checkout, since git doesn't always preserve +x reliably.
# ---------------------------------------------------------------------------
BIN_PATH="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$PLIST_SRC" 2>/dev/null || true)"
if [[ -n "$BIN_PATH" ]]; then
    if [[ ! -e "$BIN_PATH" ]]; then
        echo "error: ProgramArguments[0] does not exist: $BIN_PATH" >&2
        exit 1
    fi
    if [[ ! -x "$BIN_PATH" ]]; then
        echo "==> setting executable bit on $BIN_PATH"
        chmod +x "$BIN_PATH"
    fi
fi

# ---------------------------------------------------------------------------
# 4. Ensure any log directories the plist points at actually exist
#    (launchd will silently fail to start the job if they don't)
# ---------------------------------------------------------------------------
mkdir -p "$DEST_DIR"

for key in StandardOutPath StandardErrorPath; do
    path="$(/usr/libexec/PlistBuddy -c "Print :$key" "$PLIST_SRC" 2>/dev/null || true)"
    if [[ -n "$path" ]]; then
        mkdir -p "$(dirname "$path")"
    fi
done

# ---------------------------------------------------------------------------
# 5. Copy the plist into place
# ---------------------------------------------------------------------------
cp -f "$PLIST_SRC" "$DEST"
chmod 644 "$DEST"

# ---------------------------------------------------------------------------
# 6. Register with launchd — idempotently.
#    bootout first (ignore "not loaded" errors) so re-running never hits
#    "already bootstrapped", then bootstrap fresh, enable, and force a
#    restart so a re-install actually picks up any changes.
# ---------------------------------------------------------------------------
echo "==> registering with launchd"
launchctl bootout "$SERVICE" 2>/dev/null || true
BOOTOUT_DEADLINE=$((SECONDS + 30))
while launchctl print "$SERVICE" >/dev/null 2>&1; do
    if (( SECONDS >= BOOTOUT_DEADLINE )); then
        echo "error: '$LABEL' still registered 30s after bootout" >&2
        exit 1
    fi
    sleep 0.2
done
launchctl bootstrap "$DOMAIN" "$DEST"
launchctl enable "$SERVICE"
launchctl kickstart -k "$SERVICE"

# ---------------------------------------------------------------------------
# 7. Confirm
# ---------------------------------------------------------------------------
if launchctl print "$SERVICE" >/dev/null 2>&1; then
    echo "==> done: '$LABEL' is installed and running ($SERVICE)"
else
    echo "==> warning: registration did not stick — check 'launchctl print $SERVICE'" >&2
    exit 1
fi
