#!/usr/bin/env bash
# Test if .claude is mounted correctly
set -euo pipefail

NETNS="claude-sandbox"
REAL_USER="$USER"
REAL_HOME="$HOME"

sudo ip netns exec "$NETNS" sudo -u "$REAL_USER" -- bwrap --ro-bind /usr /usr --ro-bind /lib /lib --ro-bind /lib64 /lib64 --ro-bind /bin /bin --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/group /etc/group --tmpfs /tmp --tmpfs /home --dir "$REAL_HOME" --ro-bind "$REAL_HOME/.gitconfig" "$REAL_HOME/.gitconfig" --bind "$(pwd)" "$(pwd)" --bind "$REAL_HOME/.claude" "$REAL_HOME/.claude" --proc /proc --dev /dev --share-net --unshare-pid --die-with-parent --chdir "$(pwd)" sh -c "ls -la $REAL_HOME/.claude/ && echo '---' && test -f $REAL_HOME/.claude/.credentials.json && echo 'Credentials file exists' || echo 'Credentials file missing'"
