# Claude Sandbox

Runs Claude inside a `bwrap` sandbox with kernel-level network filtering via eBPF.
Allowed hostnames are defined in `whitelist.txt` and enforced at the TC egress hook —
no proxy in the path, no CA cert injection required.

## How it works

```
Claude (bwrap) → veth (netns) → eBPF TC egress filter → host network → internet
                                        ↑
                              drops TCP to non-whitelisted IPs
                              allows DNS (UDP) through for resolution
```

The BPF map is pinned to `/sys/fs/bpf/allowed_ips` and can be updated live
without restarting the sandbox.

## Setup

```bash
# 1. edit whitelist
nano whitelist.txt

# 2. run init (once, or after reboot)
sudo ./init.sh

# 3. launch
sudo ./sandbox.sh
```

## Files

| File | Purpose |
|------|---------|
| `init.sh` | One-time setup: compiles eBPF, creates netns/veth, attaches filter |
| `sandbox.sh` | Launches Claude inside the sandbox |
| `update-whitelist.sh` | Re-resolves hostnames and updates BPF map live |
| `filter.bpf.c` | eBPF TC program — drops TCP to non-whitelisted IPs |
| `whitelist.txt` | Allowed hostnames (subdomains included automatically) |

## Updating the whitelist

Edit `whitelist.txt` and run:

```bash
sudo ./update-whitelist.sh
```

This is safe to run while the sandbox is active. To keep IPs fresh during long
sessions (CDN rotation etc.), add a cron job:

```bash
*/5 * * * * /path/to/sandbox/update-whitelist.sh >> /var/log/sandbox-whitelist.log 2>&1
```

## Requirements

- Linux kernel 5.x+
- `clang`, `llvm`, `libbpf-dev`, `bpftool`, `iproute2`, `dnsutils`
- Root (for netns, tc, bpftool)

`init.sh` will attempt to install missing dependencies via `apt-get`.
