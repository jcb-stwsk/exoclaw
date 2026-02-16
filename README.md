# exoclaw

Interactive setup wizard for running [exo](https://github.com/exo-explore/exo) + [OpenClaw](https://github.com/openclaw-ai/openclaw) distributed inference across multiple Macs.

Pools Apple Silicon compute across your LAN. Run one master, add workers — they auto-discover via libp2p and form a single inference cluster. OpenClaw provides an OpenAI-compatible gateway on top.

## Architecture

```
┌──────────────────────────────┐     ┌──────────────────────────────┐
│         MASTER (Mac 1)       │     │        WORKER (Mac 2+)       │
│                              │     │                              │
│  ┌────────────────────────┐  │     │  ┌────────────────────────┐  │
│  │  exo --force-master    │◄─┼─────┼─►│  exo                   │  │
│  │  API: localhost:52415  │  │libp2p│  │  (auto-discovers       │  │
│  └────────────────────────┘  │     │  │   master via namespace) │  │
│                              │     │  └────────────────────────┘  │
│  ┌────────────────────────┐  │     │  ┌────────────────────────┐  │
│  │  openclaw gateway      │◄─┼─────┼──│  openclaw node run     │  │
│  │  ws://0.0.0.0:18789   │  │ ws  │  │  --host <master_ip>    │  │
│  └────────────────────────┘  │     │  └────────────────────────┘  │
│                              │     │                              │
└──────────────────────────────┘     └──────────────────────────────┘
```

Both services run as macOS LaunchAgents — they start on login and auto-restart on crash.

## Prerequisites

- **macOS** (Apple Silicon recommended)
- **[EXO.app](https://github.com/exo-explore/exo)** installed in `/Applications`, or `exo` in your PATH
- **[OpenClaw](https://github.com/openclaw-ai/openclaw)** installed globally: `npm install -g openclaw`
- **Node.js** (via Homebrew or other)
- All machines on the same LAN

## Quick start

### Master node

```sh
git clone https://github.com/your-user/exoclaw.git
cd exoclaw
chmod +x setup.sh uninstall.sh
./setup.sh
```

Select **master** when prompted. The wizard will:
1. Detect your exo and openclaw installations
2. Generate a gateway token — **save this for worker setup**
3. Install and start both LaunchAgents
4. Verify the API is responding

### Worker node(s)

Copy the repo to each worker machine, then:

```sh
./setup.sh
```

Select **worker** and enter:
- Master node's LAN IP
- Gateway port (default 18789)
- Gateway token from master setup

The worker's exo instance auto-discovers the master via the shared libp2p namespace.

### Verify

On the master:
```sh
# Check exo API
curl -s http://localhost:52415/v1/models | python3 -m json.tool

# Check services
launchctl list | grep -E "exo|openclaw"
```

## Uninstall

```sh
./uninstall.sh
```

Stops services, removes plists, optionally truncates logs. Does not delete `~/.exo` or `~/.openclaw` data directories.

## Configuration

| Setting | Default | Description |
|---------|---------|-------------|
| Namespace | `exoclaw` | `EXO_LIBP2P_NAMESPACE` — all nodes must match |
| API port | `52415` | exo OpenAI-compatible API (master only) |
| Gateway port | `18789` | OpenClaw WebSocket gateway |
| Gateway token | auto-generated | Shared secret for worker auth |

## File locations

| File | Path |
|------|------|
| exo plist | `~/Library/LaunchAgents/exolabs.exo.plist` |
| openclaw plist | `~/Library/LaunchAgents/ai.openclaw.node.plist` |
| exo logs | `~/.exo/launchd-stdout.log`, `~/.exo/launchd-stderr.log` |
| openclaw logs | `~/.openclaw/logs/node.log`, `~/.openclaw/logs/node.err.log` |
| exo data | `~/.exo/` (models, config, node ID) |
| openclaw data | `~/.openclaw/` |

## Troubleshooting

### exo crashes immediately (exit code -6)

The PATH in the LaunchAgent plist must include `/usr/sbin:/sbin`. exo calls `networksetup` and `scutil` (both in `/usr/sbin`) during startup. Without them it throws `FileNotFoundError` and aborts. The setup wizard handles this automatically.

### Nodes don't discover each other

- Verify all nodes use the **same namespace** (`EXO_LIBP2P_NAMESPACE`)
- Check that machines are on the **same LAN subnet**
- Ensure no firewall is blocking mDNS/libp2p traffic
- Check exo logs: `tail -f ~/.exo/launchd-stderr.log`

### OpenClaw worker can't connect to gateway

- Verify the master IP is correct and reachable: `ping <master_ip>`
- Check that the gateway port (18789) is not firewalled
- Verify the gateway token matches exactly
- Check openclaw logs: `tail -f ~/.openclaw/logs/node.err.log`

### "State dir migration skipped" warning

Benign OpenClaw warning. Ignore it.

### Logs are huge

exo can generate hundreds of MB of logs. Truncate them:
```sh
: > ~/.exo/launchd-stdout.log
: > ~/.exo/launchd-stderr.log
```
Or use `./uninstall.sh` which offers to truncate logs.

### Port conflicts

If another service is using port 52415 or 18789, the setup wizard lets you choose different ports. Check for conflicts:
```sh
lsof -i :52415
lsof -i :18789
```

### Restart a service

```sh
launchctl kickstart -k gui/$(id -u)/exolabs.exo
launchctl kickstart -k gui/$(id -u)/ai.openclaw.node
```
