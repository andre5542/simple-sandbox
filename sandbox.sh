#!/usr/bin/env bash
# Launch Claude inside the bwrap+eBPF sandbox.
# Requires init.sh to have been run first.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NETNS="claude-sandbox"
SANDBOX_CONFIG_DIR="$SCRIPT_DIR/.claude-sandbox"

# ── detect real user (in case running via sudo) ────────────────────────────────
if [[ -n "${SUDO_USER:-}" ]]; then
    REAL_USER="$SUDO_USER"
    REAL_UID=$(id -u "$SUDO_USER")
    REAL_GID=$(id -g "$SUDO_USER")
    REAL_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
    CLAUDE=$(readlink -f "$REAL_HOME/.local/bin/claude")
else
    REAL_USER="$USER"
    REAL_UID=$(id -u)
    REAL_GID=$(id -g)
    REAL_HOME="$HOME"
    CLAUDE=$(readlink -f "$REAL_HOME/.local/bin/claude")
fi

# ── arguments ──────────────────────────────────────────────────────────────────
if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <project-dir> [claude-args...]" >&2
    echo "  e.g. $0 .            'fix the tests'   # one-shot prompt" >&2
    echo "       $0 . -c                           # continue last session" >&2
    echo "       $0 . -r                           # session picker" >&2
    exit 1
fi

PROJECT_DIR="$(realpath "$1")"
shift
# Everything after the project dir is forwarded verbatim to claude — flags
# (-c/-r/--resume <id>) as well as a bare prompt.
CLAUDE_ARGS=("$@")

if [[ ! -d "$PROJECT_DIR" ]]; then
    echo "Error: '$PROJECT_DIR' is not a directory" >&2
    exit 1
fi

# ── sanity checks ──────────────────────────────────────────────────────────────
if ! ip netns list | grep -q "^$NETNS"; then
    echo "Network namespace '$NETNS' not found — run init.sh first" >&2
    exit 1
fi

if [[ ! -e /sys/fs/bpf/allowed_ips ]]; then
    echo "BPF map not found — run init.sh first" >&2
    exit 1
fi

# ── initialize isolated Claude config ─────────────────────────────────────────
if [[ ! -d "$SANDBOX_CONFIG_DIR" ]]; then
    echo "Creating isolated Claude config directory..."
    mkdir -p "$SANDBOX_CONFIG_DIR"

    # Optionally copy existing config (comment out if you want to auth separately)
    if [[ -f "$REAL_HOME/.claude.json" ]]; then
        echo "Copying existing Claude config to sandbox (one-time setup)..."
        cp "$REAL_HOME/.claude.json" "$SANDBOX_CONFIG_DIR/.claude.json"
    fi

    if [[ -d "$REAL_HOME/.claude" ]]; then
        cp -r "$REAL_HOME/.claude" "$SANDBOX_CONFIG_DIR/.claude"
    fi

    # Set ownership to real user (since this runs as root via sudo)
    chown -R "$REAL_UID:$REAL_GID" "$SANDBOX_CONFIG_DIR"
    echo "Isolated config created at: $SANDBOX_CONFIG_DIR"
fi

# ── optionally refresh whitelist IPs before launch ────────────────────────────
echo "Refreshing whitelist IPs..."
if ! "$SCRIPT_DIR/update-whitelist.sh"; then
    echo "Warning: whitelist update failed, continuing anyway..." >&2
fi

# ── launch ─────────────────────────────────────────────────────────────────────
echo "Launching sandbox..."
exec ip netns exec "$NETNS" sudo -u "$REAL_USER" -- bwrap \
    `# System binaries & libraries` \
    --ro-bind /usr                    /usr                    \
    --ro-bind /lib                    /lib                    \
    --ro-bind /lib64                  /lib64                  \
    --ro-bind /bin                    /bin                    \
    `# Network & auth config` \
    --ro-bind /etc/resolv.conf        /etc/resolv.conf        \
    --ro-bind /etc/hosts              /etc/hosts              \
    --ro-bind /etc/ssl                /etc/ssl                \
    --ro-bind /etc/passwd             /etc/passwd             \
    --ro-bind /etc/group              /etc/group              \
    `# Virtual filesystems` \
    --tmpfs  /tmp                                             \
    --tmpfs  /home                                            \
    --dir    "$REAL_HOME"                                     \
    `# Writable mounts` \
    --ro-bind "$REAL_HOME/.local"     "$REAL_HOME/.local"     \
    --bind   "$PROJECT_DIR"           "$PROJECT_DIR"          \
    --bind   "$SANDBOX_CONFIG_DIR/.claude"          "$REAL_HOME/.claude"         \
    --bind   "$SANDBOX_CONFIG_DIR/.claude.json"          "$REAL_HOME/.claude.json"         \
    --proc   /proc                                            \
    --dev    /dev                                             \
    `# Sandbox options — share-net uses the netns we exec'd into above` \
    --share-net                                               \
    --unshare-pid                                             \
    --die-with-parent                                         \
    --chdir  "$PROJECT_DIR"                                   \
    `# Blocked env files` \
    --ro-bind /dev/null  "$PROJECT_DIR/.env"                  \
    --ro-bind /dev/null  "$PROJECT_DIR/.env.local"            \
    --ro-bind /dev/null  "$PROJECT_DIR/.env.production"       \
    --ro-bind /sys/devices/system/cpu  /sys/devices/system/cpu       \
    "$CLAUDE" -d api --allow-dangerously-skip-permissions \
        "${CLAUDE_ARGS[@]}"

