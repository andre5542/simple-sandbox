#!/usr/bin/env bash
# Run once: installs dependencies, compiles eBPF, sets up netns and veth pair.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

NETNS="claude-sandbox"
VETH_HOST="veth-host"
VETH_SANDBOX="veth-sand"
HOST_IP="10.99.0.1"
SANDBOX_IP="10.99.0.2"
BPF_OBJ="$SCRIPT_DIR/filter.bpf.o"

# ── dependencies ───────────────────────────────────────────────────────────────
echo "Checking dependencies..."
MISSING=0
for cmd in clang bpftool tc ip getent; do
    if ! command -v "$cmd" &>/dev/null; then
        echo "  Missing: $cmd"
        MISSING=1
    fi
done

if [[ "$MISSING" == "1" ]]; then
    echo "Installing missing dependencies..."
    apt-get install -y \
        clang llvm libbpf-dev \
        linux-headers-$(uname -r) \
        iproute2
fi

# ── compile eBPF program ───────────────────────────────────────────────────────
echo "Compiling eBPF program..."
clang \
    -O2 \
    -g \
    -target bpf \
    -I /usr/include/$(uname -m)-linux-gnu \
    -c "$SCRIPT_DIR/filter.bpf.c" \
    -o "$BPF_OBJ"
echo "  Compiled: $BPF_OBJ"

# ── network namespace ──────────────────────────────────────────────────────────
echo "Creating network namespace '$NETNS'..."
if ip netns list | grep -q "^$NETNS"; then
    echo "  Already exists — recreating..."
    ip netns del "$NETNS" 2>/dev/null || true
fi
ip netns add "$NETNS"

# ── veth pair ─────────────────────────────────────────────────────────────────
echo "Creating veth pair ($VETH_HOST <-> $VETH_SANDBOX)..."
ip link del "$VETH_HOST" 2>/dev/null || true
ip link add "$VETH_HOST"    type veth peer name "$VETH_SANDBOX"
ip link set "$VETH_SANDBOX" netns "$NETNS"

ip addr add "${HOST_IP}/24" dev "$VETH_HOST"
ip link set "$VETH_HOST" up

ip netns exec "$NETNS" ip addr add "${SANDBOX_IP}/24" dev "$VETH_SANDBOX"
ip netns exec "$NETNS" ip link set "$VETH_SANDBOX" up
ip netns exec "$NETNS" ip link set lo up
ip netns exec "$NETNS" ip route add default via "$HOST_IP"

# ── attach eBPF egress filter inside the namespace ────────────────────────────
echo "Attaching eBPF tc egress filter..."
ip netns exec "$NETNS" tc qdisc add dev "$VETH_SANDBOX" clsact
ip netns exec "$NETNS" tc filter add dev "$VETH_SANDBOX" egress \
    bpf obj "$BPF_OBJ" sec tc direct-action

# ── pin BPF map for live updates ──────────────────────────────────────────────
echo "Pinning BPF map for live updates..."
rm -f /sys/fs/bpf/allowed_ips

# Give the kernel a moment to create the map
sleep 1

# Find the map from the loaded tc program (run in host namespace)
MAP_ID=$(bpftool map show 2>/dev/null \
    | grep allowed_ips \
    | head -1 \
    | awk '{print $1}' \
    | tr -d ':')

if [[ -z "$MAP_ID" ]]; then
    echo "  Error: could not find allowed_ips map" >&2
    exit 1
fi

# Pin from host namespace, not inside the netns
bpftool map pin id "$MAP_ID" /sys/fs/bpf/allowed_ips
echo "  Pinned map id $MAP_ID to /sys/fs/bpf/allowed_ips"

# ── IP forwarding + NAT ────────────────────────────────────────────────────────
echo "Enabling IP forwarding and NAT..."
sysctl -w net.ipv4.ip_forward=1

iptables -t nat -C POSTROUTING -s "${SANDBOX_IP}/24" -j MASQUERADE 2>/dev/null \
    || iptables -t nat -A POSTROUTING -s "${SANDBOX_IP}/24" -j MASQUERADE

# Docker (and some firewalls) set the FORWARD policy to DROP, which silently
# blocks all sandbox traffic even though NAT is in place.
iptables -C FORWARD -i "$VETH_HOST" -j ACCEPT 2>/dev/null \
    || iptables -I FORWARD -i "$VETH_HOST" -j ACCEPT
iptables -C FORWARD -o "$VETH_HOST" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null \
    || iptables -I FORWARD -o "$VETH_HOST" -m state --state RELATED,ESTABLISHED -j ACCEPT

# ── populate initial whitelist ─────────────────────────────────────────────────
echo "Populating initial whitelist..."
"$SCRIPT_DIR/update-whitelist.sh"

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Init complete."
echo "  Run ./sandbox.sh to launch Claude."
echo "  Run ./update-whitelist.sh any time to refresh IPs."
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
