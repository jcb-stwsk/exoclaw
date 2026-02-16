#!/bin/bash
set -euo pipefail

# exoclaw setup wizard
# Interactive installer for exo + OpenClaw distributed inference on macOS

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEMPLATES="$SCRIPT_DIR/templates"
LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
GUI_UID=$(id -u)

# ─── Colors ───────────────────────────────────────────────────────────────────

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

ask() {
    local prompt="$1" default="${2:-}"
    if [ -n "$default" ]; then
        printf "${CYAN}?${RESET} %s ${DIM}[%s]${RESET}: " "$prompt" "$default"
    else
        printf "${CYAN}?${RESET} %s: " "$prompt"
    fi
    read -r answer
    echo "${answer:-$default}"
}

# ─── Preflight ────────────────────────────────────────────────────────────────

header "exoclaw setup"

# macOS check
if [ "$(uname)" != "Darwin" ]; then
    err "This script requires macOS."
    exit 1
fi
ok "macOS detected ($(sw_vers -productVersion))"

# Find exo binary
EXO_BIN=""
for candidate in \
    "/Applications/EXO.app/Contents/Resources/exo/exo" \
    "$(command -v exo 2>/dev/null || true)"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
        EXO_BIN="$candidate"
        break
    fi
done

if [ -z "$EXO_BIN" ]; then
    err "Could not find exo binary."
    dim "Install EXO.app from https://github.com/exo-explore/exo"
    dim "or ensure 'exo' is in your PATH."
    exit 1
fi
ok "exo binary: $EXO_BIN"

# Find node binary
NODE_BIN=""
for candidate in \
    "$HOME/local/bin/node" \
    "/opt/homebrew/bin/node" \
    "/usr/local/bin/node" \
    "$(command -v node 2>/dev/null || true)"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
        NODE_BIN="$candidate"
        break
    fi
done

if [ -z "$NODE_BIN" ]; then
    err "Could not find node binary."
    dim "Install Node.js via Homebrew: brew install node"
    exit 1
fi
ok "node binary: $NODE_BIN"
NODE_DIR="$(dirname "$NODE_BIN")"

# Find openclaw
OPENCLAW_JS=""
for candidate in \
    "$HOME/local/lib/node_modules/openclaw/dist/index.js" \
    "/opt/homebrew/lib/node_modules/openclaw/dist/index.js" \
    "/usr/local/lib/node_modules/openclaw/dist/index.js"; do
    if [ -f "$candidate" ]; then
        OPENCLAW_JS="$candidate"
        break
    fi
done

# Also check npm global prefix
if [ -z "$OPENCLAW_JS" ]; then
    npm_prefix="$("$NODE_BIN" -e "console.log(require('child_process').execSync('npm root -g').toString().trim())" 2>/dev/null || true)"
    if [ -n "$npm_prefix" ] && [ -f "$npm_prefix/openclaw/dist/index.js" ]; then
        OPENCLAW_JS="$npm_prefix/openclaw/dist/index.js"
    fi
fi

if [ -z "$OPENCLAW_JS" ]; then
    err "Could not find openclaw. Install it: npm install -g openclaw"
    exit 1
fi
ok "openclaw: $OPENCLAW_JS"

# Detect LAN IP
LAN_IP=""
for iface in en0 en1 en2 en3 en4 en5; do
    ip="$(ifconfig "$iface" 2>/dev/null | awk '/inet / && !/127.0.0.1/ { print $2; exit }')"
    if [ -n "$ip" ]; then
        LAN_IP="$ip"
        break
    fi
done

if [ -z "$LAN_IP" ]; then
    LAN_IP="$(ipconfig getifaddr en0 2>/dev/null || echo "")"
fi

if [ -n "$LAN_IP" ]; then
    ok "LAN IP: $LAN_IP"
else
    info "Could not auto-detect LAN IP"
fi

# ─── Role Selection ───────────────────────────────────────────────────────────

header "Role selection"
echo "  1) master  — runs exo with --force-master + OpenClaw gateway"
echo "  2) worker  — joins existing cluster + OpenClaw worker"
echo ""
ROLE_NUM="$(ask "Select role (1 or 2)" "1")"

case "$ROLE_NUM" in
    1|master)  ROLE="master" ;;
    2|worker)  ROLE="worker" ;;
    *)         err "Invalid role: $ROLE_NUM"; exit 1 ;;
esac
ok "Role: $ROLE"

# ─── Common Config ────────────────────────────────────────────────────────────

header "Cluster namespace"
dim "All nodes in the cluster must use the same namespace."
dim "This sets EXO_LIBP2P_NAMESPACE so your nodes find each other."
NAMESPACE="$(ask "Namespace" "exoclaw")"
ok "Namespace: $NAMESPACE"

# ─── Role-Specific Config ─────────────────────────────────────────────────────

if [ "$ROLE" = "master" ]; then
    header "Master configuration"

    API_PORT="$(ask "exo API port" "52415")"
    ok "API port: $API_PORT"

    GATEWAY_PORT="$(ask "OpenClaw gateway port" "18789")"
    ok "Gateway port: $GATEWAY_PORT"

    # Generate token
    GATEWAY_TOKEN="$(openssl rand -hex 24)"
    echo ""
    printf "${BOLD}${AMBER}┌────────────────────────────────────────────────────┐${RESET}\n"
    printf "${BOLD}${AMBER}│${RESET}  ${BOLD}Gateway token (save this for worker setup):${RESET}       ${BOLD}${AMBER}│${RESET}\n"
    printf "${BOLD}${AMBER}│${RESET}                                                    ${BOLD}${AMBER}│${RESET}\n"
    printf "${BOLD}${AMBER}│${RESET}  ${CYAN}%s${RESET}  ${BOLD}${AMBER}│${RESET}\n" "$GATEWAY_TOKEN"
    printf "${BOLD}${AMBER}│${RESET}                                                    ${BOLD}${AMBER}│${RESET}\n"
    printf "${BOLD}${AMBER}└────────────────────────────────────────────────────┘${RESET}\n"
    echo ""
    if [ -n "$LAN_IP" ]; then
        dim "Workers will connect to $LAN_IP:$GATEWAY_PORT"
    fi
    echo ""
    read -rp "Press Enter to continue..."

    EXO_TEMPLATE="$TEMPLATES/exolabs.exo.master.plist"
    OPENCLAW_TEMPLATE="$TEMPLATES/openclaw.gateway.plist"

else
    header "Worker configuration"

    MASTER_IP="$(ask "Master node IP" "${LAN_IP:-}")"
    if [ -z "$MASTER_IP" ]; then
        err "Master IP is required."
        exit 1
    fi
    ok "Master IP: $MASTER_IP"

    GATEWAY_PORT="$(ask "Master gateway port" "18789")"
    ok "Gateway port: $GATEWAY_PORT"

    GATEWAY_TOKEN="$(ask "Gateway token (from master setup)" "")"
    if [ -z "$GATEWAY_TOKEN" ]; then
        err "Gateway token is required."
        exit 1
    fi
    ok "Token: ${GATEWAY_TOKEN:0:8}…"

    API_PORT=""
    EXO_TEMPLATE="$TEMPLATES/exolabs.exo.worker.plist"
    OPENCLAW_TEMPLATE="$TEMPLATES/openclaw.worker.plist"
fi

# ─── Generate Plists ──────────────────────────────────────────────────────────

header "Installing services"

# Ensure directories exist
mkdir -p "$HOME/.exo"
mkdir -p "$HOME/.openclaw/logs"
mkdir -p "$LAUNCH_AGENTS"

# Stop existing services if running
for label in exolabs.exo ai.openclaw.node; do
    if launchctl list "$label" &>/dev/null; then
        info "Stopping existing $label…"
        launchctl bootout "gui/$GUI_UID/$label" 2>/dev/null || true
        sleep 1
    fi
done

# Also kill any orphaned EXO GUI processes
pkill -f "/Applications/EXO.app/Contents/Resources/exo" 2>/dev/null || true

# Generate exo plist
EXO_PLIST="$LAUNCH_AGENTS/exolabs.exo.plist"
sed \
    -e "s|__HOME__|$HOME|g" \
    -e "s|__EXO_BIN__|$EXO_BIN|g" \
    -e "s|__API_PORT__|${API_PORT:-52415}|g" \
    -e "s|__NAMESPACE__|$NAMESPACE|g" \
    "$EXO_TEMPLATE" > "$EXO_PLIST"
ok "Wrote $EXO_PLIST"

# Generate openclaw plist
OPENCLAW_PLIST="$LAUNCH_AGENTS/ai.openclaw.node.plist"
sed \
    -e "s|__HOME__|$HOME|g" \
    -e "s|__NODE_BIN__|$NODE_BIN|g" \
    -e "s|__NODE_DIR__|$NODE_DIR|g" \
    -e "s|__OPENCLAW_JS__|$OPENCLAW_JS|g" \
    -e "s|__GATEWAY_PORT__|$GATEWAY_PORT|g" \
    -e "s|__MASTER_IP__|${MASTER_IP:-}|g" \
    -e "s|__GATEWAY_TOKEN__|${GATEWAY_TOKEN:-}|g" \
    -e "s|__NAMESPACE__|$NAMESPACE|g" \
    "$OPENCLAW_TEMPLATE" > "$OPENCLAW_PLIST"
ok "Wrote $OPENCLAW_PLIST"

# ─── Start Services ───────────────────────────────────────────────────────────

header "Starting services"

launchctl bootstrap "gui/$GUI_UID" "$EXO_PLIST"
ok "Started exolabs.exo"

launchctl bootstrap "gui/$GUI_UID" "$OPENCLAW_PLIST"
ok "Started ai.openclaw.node"

# Give services a moment to start
sleep 3

# ─── Verify ───────────────────────────────────────────────────────────────────

header "Verification"

FAILURES=0

# Check launchctl
for label in exolabs.exo ai.openclaw.node; do
    status="$(launchctl list "$label" 2>/dev/null | awk '/PID/ { print $3 }')"
    pid="$(launchctl list "$label" 2>/dev/null | awk '/\"PID\"/ { gsub(/[^0-9]/,"",$3); print $3 }')"
    exit_code="$(launchctl list "$label" 2>/dev/null | awk '/LastExitStatus/ { gsub(/[^0-9-]/,"",$3); print $3 }')"

    if launchctl list "$label" &>/dev/null; then
        if [ -n "$exit_code" ] && [ "$exit_code" != "0" ] && [ -z "$pid" ]; then
            err "$label loaded but not running (exit code: $exit_code)"
            dim "Check logs: ~/.exo/launchd-stderr.log or ~/.openclaw/logs/node.err.log"
            FAILURES=$((FAILURES + 1))
        else
            ok "$label running"
        fi
    else
        err "$label failed to start"
        FAILURES=$((FAILURES + 1))
    fi
done

# Check exo API (master only)
if [ "$ROLE" = "master" ]; then
    sleep 2
    if curl -sf "http://localhost:$API_PORT/v1/models" >/dev/null 2>&1; then
        MODEL_COUNT="$(curl -sf "http://localhost:$API_PORT/v1/models" | python3 -c "import json,sys; print(len(json.load(sys.stdin).get('data',[])))" 2>/dev/null || echo "?")"
        ok "exo API responding on port $API_PORT ($MODEL_COUNT models available)"
    else
        info "exo API not yet responding on port $API_PORT (may still be starting)"
        dim "Check: curl http://localhost:$API_PORT/v1/models"
    fi
fi

# ─── Summary ──────────────────────────────────────────────────────────────────

header "Setup complete"

echo "  Role:       $ROLE"
echo "  Namespace:  $NAMESPACE"
if [ "$ROLE" = "master" ]; then
    echo "  exo API:    http://localhost:$API_PORT"
    echo "  Gateway:    ws://0.0.0.0:$GATEWAY_PORT"
    if [ -n "$LAN_IP" ]; then
        echo "  LAN IP:     $LAN_IP"
    fi
else
    echo "  Master:     $MASTER_IP:$GATEWAY_PORT"
fi
echo ""
echo "  Logs:"
echo "    exo:      ~/.exo/launchd-stderr.log"
echo "    openclaw: ~/.openclaw/logs/node.err.log"
echo ""

if [ "$ROLE" = "master" ]; then
    printf "${DIM}  On worker machines, run:${RESET}\n"
    printf "  ${CYAN}./setup.sh${RESET}\n"
    printf "${DIM}  and select role 'worker' with this machine's IP and token.${RESET}\n"
fi

if [ $FAILURES -gt 0 ]; then
    echo ""
    err "$FAILURES service(s) may have issues. Check logs above."
    exit 1
fi
