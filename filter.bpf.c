#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <linux/ip.h>
#include <linux/tcp.h>
#include <linux/udp.h>
#include <linux/pkt_cls.h>
#include <linux/in.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_endian.h>

// Map of allowed IPv4 addresses — updated from userspace
struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 256);
    __type(key,   __u32);  // IPv4 address in network byte order
    __type(value, __u8);   // 1 = allowed
} allowed_ips SEC(".maps");

SEC("tc")
int egress_filter(struct __sk_buff *skb)
{
    void *data     = (void *)(long)skb->data;
    void *data_end = (void *)(long)skb->data_end;

    // parse ethernet header
    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > data_end)
        return TC_ACT_SHOT;

    if (bpf_ntohs(eth->h_proto) != ETH_P_IP)
        return TC_ACT_OK;  // pass non-IPv4 (ARP, IPv6, etc.)

    // parse IP header
    struct iphdr *ip = (void *)(eth + 1);
    if ((void *)(ip + 1) > data_end)
        return TC_ACT_SHOT;

    // Filter TCP and UDP (but allow DNS on UDP port 53)
    if (ip->protocol == IPPROTO_UDP) {
        struct udphdr *udp = (void *)(ip + 1);
        if ((void *)(udp + 1) > data_end)
            return TC_ACT_SHOT;

        // Allow DNS queries and responses (port 53)
        if (udp->dest == bpf_htons(53) || udp->source == bpf_htons(53))
            return TC_ACT_OK;

        // For other UDP, check whitelist
        __u32 dst = ip->daddr;
        __u8 *allowed = bpf_map_lookup_elem(&allowed_ips, &dst);

        if (!allowed) {
            bpf_printk("blocked UDP: %x\n", bpf_ntohl(dst));
            return TC_ACT_SHOT;
        }

        return TC_ACT_OK;

    } else if (ip->protocol == IPPROTO_TCP) {
        // Check TCP whitelist
        __u32 dst = ip->daddr;
        __u8 *allowed = bpf_map_lookup_elem(&allowed_ips, &dst);

        if (!allowed) {
            bpf_printk("blocked TCP: %x\n", bpf_ntohl(dst));
            return TC_ACT_SHOT;
        }

        return TC_ACT_OK;

    } else {
        // Allow ICMP and other protocols
        return TC_ACT_OK;
    }
}

char _license[] SEC("license") = "GPL";
