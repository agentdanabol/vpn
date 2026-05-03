#!/usr/bin/env bash
# =============================================================================
# Test VPN connection and measure performance
# =============================================================================
# Usage: bash test-connection.sh [server_ip] [port]
# =============================================================================

set -euo pipefail

SERVER=${1:-""}
PORT=${2:-443}

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

ok()   { echo -e "  ${GREEN}OK${NC}: $1"; }
fail() { echo -e "  ${RED}FAIL${NC}: $1"; }
warn() { echo -e "  ${YELLOW}WARN${NC}: $1"; }

echo "=== VPN Connection Test ==="
echo ""

# ---------------------------------------------------------------------------
# 1. Test if VPN tunnel is working (check external IP)
# ---------------------------------------------------------------------------
echo "[1/5] External IP Check..."
CURRENT_IP=$(curl -s4 --max-time 10 ifconfig.me 2>/dev/null || echo "failed")
if [[ "$CURRENT_IP" == "failed" ]]; then
    fail "Cannot reach ifconfig.me"
else
    echo "  Your external IP: $CURRENT_IP"
    # Try to get geo info
    GEO=$(curl -s --max-time 5 "http://ip-api.com/line/${CURRENT_IP}?fields=country,city,isp" 2>/dev/null || echo "")
    if [[ -n "$GEO" ]]; then
        echo "  Location: $GEO" | head -3
    fi
fi

# ---------------------------------------------------------------------------
# 2. Test connectivity to server
# ---------------------------------------------------------------------------
if [[ -n "$SERVER" ]]; then
    echo ""
    echo "[2/5] Server Connectivity..."
    if timeout 5 bash -c "echo >/dev/tcp/$SERVER/$PORT" 2>/dev/null; then
        ok "TCP connection to $SERVER:$PORT successful"
    else
        fail "Cannot connect to $SERVER:$PORT"
    fi

    # Latency
    PING=$(ping -c 3 -W 2 "$SERVER" 2>/dev/null | tail -1)
    if [[ -n "$PING" ]]; then
        echo "  Latency: $PING"
    fi
else
    echo ""
    echo "[2/5] Skipping server test (no server IP provided)"
fi

# ---------------------------------------------------------------------------
# 3. DNS leak test
# ---------------------------------------------------------------------------
echo ""
echo "[3/5] DNS Leak Test..."
DNS_IP=$(dig +short myip.opendns.com @resolver1.opendns.com 2>/dev/null || echo "")
if [[ -n "$DNS_IP" ]]; then
    echo "  DNS-reported IP: $DNS_IP"
    if [[ "$DNS_IP" == "$CURRENT_IP" ]]; then
        ok "DNS and HTTP IPs match"
    else
        warn "DNS IP ($DNS_IP) differs from HTTP IP ($CURRENT_IP) - possible DNS leak"
    fi
else
    warn "OpenDNS resolver unreachable"
fi

# ---------------------------------------------------------------------------
# 4. Test access to commonly blocked sites
# ---------------------------------------------------------------------------
echo ""
echo "[4/5] Blocked Sites Access..."
SITES=("youtube.com" "instagram.com" "twitter.com" "linkedin.com" "discord.com" "chatgpt.com")

for site in "${SITES[@]}"; do
    HTTP_CODE=$(curl -so /dev/null -w '%{http_code}' --max-time 10 "https://$site" 2>/dev/null || echo "000")
    if [[ "$HTTP_CODE" =~ ^[23] ]]; then
        ok "$site (HTTP $HTTP_CODE)"
    elif [[ "$HTTP_CODE" == "000" ]]; then
        fail "$site (timeout/unreachable)"
    else
        warn "$site (HTTP $HTTP_CODE)"
    fi
done

# ---------------------------------------------------------------------------
# 5. Speed test (simple)
# ---------------------------------------------------------------------------
echo ""
echo "[5/5] Basic Speed Test..."
SPEED_URL="https://speed.cloudflare.com/__down?bytes=10000000"
START=$(date +%s%N)
curl -so /dev/null --max-time 30 "$SPEED_URL" 2>/dev/null
END=$(date +%s%N)

ELAPSED=$(( (END - START) / 1000000 ))
if [[ $ELAPSED -gt 0 ]]; then
    SPEED=$(( 10 * 8 * 1000 / ELAPSED ))
    echo "  Downloaded 10MB in ${ELAPSED}ms (~${SPEED} Mbps)"
else
    warn "Speed test failed"
fi

echo ""
echo "=== Test Complete ==="
