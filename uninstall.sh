#!/bin/bash
set -euo pipefail

# exoclaw uninstaller
# Stops services and removes launchd plists

BOLD='\033[1m'
DIM='\033[2m'
AMBER='\033[38;5;220m'
GREEN='\033[32m'
RED='\033[31m'
CYAN='\033[36m'
RESET='\033[0m'

info()  { printf "${BOLD}${AMBER}▸${RESET} %s\n" "$*"; }
ok()    { printf "${GREEN}✓${RESET} %s\n" "$*"; }
err()   { printf "${RED}✗${RESET} %s\n" "$*" >&2; }
dim()   { printf "${DIM}  %s${RESET}\n" "$*"; }
header() { printf "\n${BOLD}${AMBER}━━━ %s ━━━${RESET}\n\n" "$*"; }

GUI_UID=$(id -u)
LAUNCH_AGENTS="$HOME/Library/LaunchAgents"

header "exoclaw uninstall"

# ─── Stop Services ────────────────────────────────────────────────────────────

for label in exolabs.exo ai.openclaw.node; do
    if launchctl list "$label" &>/dev/null; then
        info "Stopping $label…"
        launchctl bootout "gui/$GUI_UID/$label" 2>/dev/null || true
        ok "Stopped $label"
    else
        dim "$label not running"
    fi
done

# Kill orphaned EXO processes
pkill -f "/Applications/EXO.app/Contents/Resources/exo" 2>/dev/null || true

# ─── Remove Plists ────────────────────────────────────────────────────────────

for plist in exolabs.exo.plist ai.openclaw.node.plist; do
    path="$LAUNCH_AGENTS/$plist"
    if [ -f "$path" ]; then
        rm "$path"
        ok "Removed $path"
    else
        dim "$plist not found"
    fi
done

# ─── Optional: Truncate Logs ─────────────────────────────────────────────────

echo ""
printf "${CYAN}?${RESET} Truncate log files? (y/N): "
read -r truncate_logs

if [ "$truncate_logs" = "y" ] || [ "$truncate_logs" = "Y" ]; then
    for logfile in \
        "$HOME/.exo/launchd-stdout.log" \
        "$HOME/.exo/launchd-stderr.log" \
        "$HOME/.openclaw/logs/node.log" \
        "$HOME/.openclaw/logs/node.err.log"; do
        if [ -f "$logfile" ]; then
            size="$(du -h "$logfile" | cut -f1)"
            : > "$logfile"
            ok "Truncated $logfile ($size)"
        fi
    done
else
    dim "Logs preserved"
fi

# ─── Done ─────────────────────────────────────────────────────────────────────

echo ""
ok "exoclaw services removed."
dim "Data directories (~/.exo, ~/.openclaw) were not touched."
dim "To fully remove exo data: rm -rf ~/.exo"
dim "To fully remove openclaw data: rm -rf ~/.openclaw"
