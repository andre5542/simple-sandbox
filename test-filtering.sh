#!/usr/bin/env bash
# Test network filtering - run this inside the sandbox
set -euo pipefail

echo "═══════════════════════════════════════════════════════════════"
echo "Network Filtering Test Suite"
echo "═══════════════════════════════════════════════════════════════"
echo ""

echo "1. Testing DNS (UDP port 53) - should ALWAYS work"
echo "─────────────────────────────────────────────────────────────"
echo -n "  Resolving api.anthropic.com: "
if getent ahosts api.anthropic.com 2>/dev/null | grep -q STREAM; then
    echo "✓ SUCCESS"
else
    echo "✗ FAILED"
fi

echo -n "  Resolving example.com (not whitelisted): "
if getent ahosts example.com 2>/dev/null | grep -q STREAM; then
    echo "✓ SUCCESS (DNS works for any domain)"
else
    echo "✗ FAILED"
fi
echo ""

echo "2. Testing TCP to WHITELISTED domains"
echo "─────────────────────────────────────────────────────────────"
echo -n "  HTTPS to api.anthropic.com:443: "
if timeout 3 curl -k -s --max-time 2 https://api.anthropic.com >/dev/null 2>&1; then
    echo "✓ SUCCESS"
else
    echo "✗ FAILED (connection timed out or blocked)"
fi

echo -n "  HTTPS to google.com:443: "
if timeout 3 curl -k -s --max-time 2 https://google.com >/dev/null 2>&1; then
    echo "✓ SUCCESS"
else
    echo "✗ FAILED (connection timed out or blocked)"
fi
echo ""

echo "3. Testing TCP to NON-WHITELISTED domains"
echo "─────────────────────────────────────────────────────────────"
echo -n "  HTTPS to example.com:443: "
if timeout 3 curl -s --max-time 2 https://example.com >/dev/null 2>&1; then
    echo "✗ FAILED (should be blocked but wasn't!)"
else
    echo "✓ SUCCESS (blocked as expected)"
fi

echo -n "  HTTP to httpbin.org:80: "
if timeout 3 curl -s --max-time 2 http://httpbin.org/ip >/dev/null 2>&1; then
    echo "✗ FAILED (should be blocked but wasn't!)"
else
    echo "✓ SUCCESS (blocked as expected)"
fi
echo ""

echo "4. Testing UDP (non-DNS) - should be filtered"
echo "─────────────────────────────────────────────────────────────"
echo "  Note: UDP to whitelisted IPs on non-DNS ports should work"
echo "  Note: UDP to non-whitelisted IPs on non-DNS ports should be blocked"
echo ""

# Get IP of a whitelisted domain
WHITELISTED_IP=$(getent ahosts api.anthropic.com 2>/dev/null | grep STREAM | awk '{print $1}' | head -1)
if [[ -n "$WHITELISTED_IP" ]]; then
    echo "  Whitelisted IP (api.anthropic.com): $WHITELISTED_IP"

    # Try UDP to random high port on whitelisted IP (will likely not respond, but shouldn't be blocked)
    echo -n "  UDP to whitelisted IP:9999 (timeout=blocked, no route/refused=allowed): "
    if timeout 2 bash -c "echo 'test' | nc -u -w 1 $WHITELISTED_IP 9999" 2>&1 | grep -q "Connection timed out"; then
        echo "✗ BLOCKED (shouldn't be!)"
    else
        echo "✓ ALLOWED (may fail for other reasons, but not blocked by BPF)"
    fi
else
    echo "  ⚠ Skipping UDP test - couldn't resolve whitelisted IP"
fi
echo ""

echo "═══════════════════════════════════════════════════════════════"
echo "Test suite complete!"
echo "═══════════════════════════════════════════════════════════════"
