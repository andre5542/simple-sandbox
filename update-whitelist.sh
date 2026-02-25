#!/usr/bin/env bash
# Resolves whitelist hostnames and updates the BPF map live.
# Safe to run while the sandbox is active — map updates are atomic.
#
# Can be run manually or via cron:
#   */5 * * * * /path/to/sandbox/update-whitelist.sh >> /var/log/sandbox-whitelist.log 2>&1
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WHITELIST_FILE="$SCRIPT_DIR/whitelist.txt"
MAP_PATH="/sys/fs/bpf/allowed_ips"

# ── sanity check ───────────────────────────────────────────────────────────────
if [[ ! -e "$MAP_PATH" ]]; then
    echo "BPF map not found at $MAP_PATH — run init.sh first" >&2
    exit 1
fi

# helper: IPv4 dotted-decimal → space-separated hex bytes (no 0x prefix)
# BPF program reads ip->daddr as __u32 on little-endian, which reverses the bytes
# from how they appear in the IP header. We need to store the bytes in the order
# they appear in the packet so that when BPF reads them as __u32 on LE, it matches.
# Format for bpftool: "key hex a0 4f 68 0a" for IP 160.79.104.10
ip_to_hex() {
    local ip="$1"
    IFS=. read -r o1 o2 o3 o4 <<< "$ip"
    # Store in normal order (as bytes appear in IP header)
    printf '%02x %02x %02x %02x\n' "$o1" "$o2" "$o3" "$o4"
}

# ── resolve hostnames ──────────────────────────────────────────────────────────
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Resolving whitelist..."
declare -A NEW_IPS

while IFS= read -r line; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    host="${line%%#*}"                              # strip inline comments
    host="${host%"${host##*[![:space:]]}"}"         # trim trailing whitespace
    [[ -z "$host" ]] && continue

    # Use getent instead of dig - works better with some network configurations
    IPs=$(timeout 5 getent ahosts "$host" 2>/dev/null \
        | grep STREAM \
        | awk '{print $1}' \
        | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' \
        | sort -u || true)

    if [[ -z "$IPs" ]]; then
        echo "  Warning: could not resolve $host"
        continue
    fi

    for ip in $IPs; do
        echo "  $host → $ip"
        NEW_IPS["$ip"]=1
    done
done < "$WHITELIST_FILE"

# always allow loopback and host gateway
NEW_IPS["127.0.0.1"]=1
NEW_IPS["10.99.0.1"]=1

# ── flush old entries ──────────────────────────────────────────────────────────
echo "  Flushing old map entries..."
DUMP_OUTPUT=$(bpftool map dump pinned "$MAP_PATH" 2>&1)
DUMP_EXIT=$?
if [[ $DUMP_EXIT -ne 0 ]]; then
    echo "  Warning: could not dump map (exit $DUMP_EXIT)" >&2
else
    # grep may exit 1 if no keys found (empty map) - don't let that kill the script
    echo "$DUMP_OUTPUT" | grep -oP '(?<=key: )[\da-f ]+(?= value)' \
        | while read -r key; do
            bpftool map delete pinned "$MAP_PATH" key $key 2>/dev/null || true
        done || true
fi

# ── write new entries ──────────────────────────────────────────────────────────
echo "  Writing ${#NEW_IPS[@]} entries..."
SUCCESS=0
FAILED=0
for ip in "${!NEW_IPS[@]}"; do
    hex=$(ip_to_hex "$ip")
    if ! bpftool map update pinned "$MAP_PATH" key hex $hex value hex 01 2>&1; then
        echo "  ! failed: $ip (hex: $hex)" >&2
        FAILED=$((FAILED + 1))
    else
        SUCCESS=$((SUCCESS + 1))
    fi
done

echo "  Done. $SUCCESS IPs added successfully, $FAILED failed."
