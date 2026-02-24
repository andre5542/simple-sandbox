#!/usr/bin/env bash
# Test network connectivity from inside sandbox
set -euo pipefail

NETNS="claude-sandbox"
REAL_USER="$USER"
REAL_HOME="$HOME"

echo "Testing network connectivity inside sandbox..."
sudo ip netns exec "$NETNS" sudo -u "$REAL_USER" -- bwrap --ro-bind /usr /usr --ro-bind /lib /lib --ro-bind /lib64 /lib64 --ro-bind /bin /bin --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/group /etc/group --ro-bind /etc/resolv.conf /etc/resolv.conf --ro-bind /etc/hosts /etc/hosts --ro-bind /etc/ssl /etc/ssl --tmpfs /tmp --tmpfs /home --dir "$REAL_HOME" --bind "$(pwd)" "$(pwd)" --proc /proc --dev /dev --share-net --unshare-pid --die-with-parent --chdir "$(pwd)" curl -v --max-time 5 https://api.anthropic.com 2>&1 | head -30
