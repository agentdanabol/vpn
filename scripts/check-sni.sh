#!/usr/bin/env bash
# =============================================================================
# Check if a domain is suitable as SNI donor for Reality
# =============================================================================
# Requirements for a good SNI donor:
#   1. TLS 1.3 support
#   2. HTTP/2 support
#   3. X25519 key exchange
#   4. Low latency from your server
#   5. Not on RKN blocklist
#   6. Commonly visited (looks normal in traffic)
# =============================================================================
# Usage: bash check-sni.sh [domain]
# =============================================================================

set -euo pipefail

DOMAIN=${1:-"www.microsoft.com"}

echo "=== Checking SNI donor suitability: $DOMAIN ==="
echo ""

# Check if domain resolves
echo "[1/5] DNS Resolution..."
IP=$(dig +short "$DOMAIN" A | head -1)
if [[ -z "$IP" ]]; then
    echo "  FAIL: Domain does not resolve"
    exit 1
fi
echo "  OK: $DOMAIN -> $IP"

# Check TLS version and cipher
echo ""
echo "[2/5] TLS Version and Cipher..."
TLS_INFO=$(echo | openssl s_client -connect "$DOMAIN:443" -servername "$DOMAIN" 2>/dev/null | grep -E "Protocol|Cipher")
echo "$TLS_INFO" | while read -r line; do echo "  $line"; done

if echo "$TLS_INFO" | grep -q "TLSv1.3"; then
    echo "  OK: TLS 1.3 supported"
else
    echo "  WARN: TLS 1.3 not detected (might still work)"
fi

# Check HTTP/2
echo ""
echo "[3/5] HTTP/2 Support..."
H2=$(curl -sI --http2 "https://$DOMAIN" -o /dev/null -w '%{http_version}' 2>/dev/null || echo "failed")
if [[ "$H2" == "2" ]]; then
    echo "  OK: HTTP/2 supported"
else
    echo "  WARN: HTTP/2 not confirmed (got: $H2)"
fi

# Check latency
echo ""
echo "[4/5] Latency..."
PING_RESULT=$(ping -c 3 -W 2 "$DOMAIN" 2>/dev/null | tail -1)
if [[ -n "$PING_RESULT" ]]; then
    echo "  $PING_RESULT"
else
    # Fallback to curl timing
    TIME=$(curl -so /dev/null -w '%{time_connect}' "https://$DOMAIN" 2>/dev/null || echo "N/A")
    echo "  TCP connect time: ${TIME}s"
fi

# Check certificate details (X25519)
echo ""
echo "[5/5] Key Exchange..."
KEX=$(echo | openssl s_client -connect "$DOMAIN:443" -servername "$DOMAIN" 2>/dev/null | grep -i "Server Temp Key")
if [[ -n "$KEX" ]]; then
    echo "  $KEX"
    if echo "$KEX" | grep -qi "X25519\|ECDH"; then
        echo "  OK: Compatible key exchange"
    fi
else
    echo "  INFO: Key exchange details not available (likely fine)"
fi

echo ""
echo "=== Common good SNI donors ==="
echo "  www.microsoft.com   - Very common, always whitelisted"
echo "  www.google.com      - Universal, but might attract attention"
echo "  dl.google.com       - Download server, high traffic"
echo "  www.apple.com       - Common, whitelisted"
echo "  www.samsung.com     - Good for mobile-heavy regions"
echo "  gateway.icloud.com  - Apple services, common"
echo "  www.bing.com        - Microsoft, whitelisted"
echo "  www.yahoo.com       - Still widely used"
echo ""
echo "TIP: Choose a domain whose IP range (ASN) is close to your"
echo "     VPS IP range. Reality works best when the SNI donor and"
echo "     your server could plausibly be in the same datacenter."
