#!/usr/bin/env bash
# Test if .claude directory is properly accessible in sandbox
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX_CONFIG_DIR="$SCRIPT_DIR/.claude-sandbox"
NETNS="claude-sandbox"
REAL_USER="$USER"
REAL_HOME="$HOME"

echo "Testing .claude directory access in sandbox..."
sudo ip netns exec "$NETNS" sudo -u "$REAL_USER" -- bwrap \
    --ro-bind /usr /usr \
    --ro-bind /lib /lib \
    --ro-bind /lib64 /lib64 \
    --ro-bind /bin /bin \
    --ro-bind /etc/passwd /etc/passwd \
    --ro-bind /etc/group /etc/group \
    --tmpfs /tmp \
    --tmpfs /home \
    --dir "$REAL_HOME" \
    --bind "$(pwd)" "$(pwd)" \
    --bind "$SANDBOX_CONFIG_DIR/.claude" "$REAL_HOME/.claude" \
    --proc /proc \
    --dev /dev \
    --share-net \
    --unshare-pid \
    --die-with-parent \
    --chdir "$(pwd)" \
    bash -c "
echo '=== Directory structure ==='
ls -la $REAL_HOME/

echo ''
echo '=== .claude contents ==='
ls -la $REAL_HOME/.claude/

echo ''
echo '=== Credentials file ==='
test -f $REAL_HOME/.claude/.credentials.json && echo 'EXISTS' || echo 'MISSING'

echo ''
echo '=== Can we read it? ==='
cat $REAL_HOME/.claude/.credentials.json | head -1

echo ''
echo '=== Can we write to .claude? ==='
touch $REAL_HOME/.claude/test-write && echo 'WRITE OK' || echo 'WRITE FAILED'
rm -f $REAL_HOME/.claude/test-write

echo ''
echo '=== Environment ==='
echo \"HOME=\$HOME\"
echo \"USER=\$USER\"
"
