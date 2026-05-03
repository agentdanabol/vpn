# =============================================================================
# MikroTik: DNS-over-HTTPS Setup
# =============================================================================
# IMPORTANT: Run this FIRST before any other MikroTik scripts.
# Without DoH, ISP DNS returns poisoned responses for blocked domains.
# =============================================================================
# Tested on: RouterOS v7.x
# =============================================================================

# 1. Enable built-in trusted CA certificates
/certificate/settings
set builtin-trust-anchors=trusted

# 2. Static DNS entries for DoH bootstrap
#    (needed to resolve DoH server hostnames without chicken-and-egg problem)
/ip dns static
add type=A name=dns.google address=8.8.8.8 comment="DoH bootstrap"
add type=A name=dns.google address=8.8.4.4 comment="DoH bootstrap"
add type=A name=cloudflare-dns.com address=104.16.248.249 comment="DoH bootstrap"
add type=A name=cloudflare-dns.com address=104.16.249.249 comment="DoH bootstrap"

# 3. Enable DNS-over-HTTPS
#    Using Google DNS as primary (HTTP/1.1 compatible with MikroTik)
#    NOTE: Quad9 dropped HTTP/1.1 support in Dec 2025, don't use it
/ip dns
set use-doh-server=https://dns.google/dns-query \
    verify-doh-cert=yes \
    doh-max-server-connections=100 \
    doh-max-concurrent-queries=300 \
    doh-timeout=10s

# 4. Disable ISP-provided DNS servers
/ip dhcp-client
set [find] use-peer-dns=no

# 5. Clear old DNS servers, enable DNS for LAN clients
/ip dns
set servers="" allow-remote-requests=yes cache-size=4096KiB

# 6. Verify DoH is working
#    Run manually: /ip dns cache flush ; :put [:resolve google.com]
#    If it resolves, DoH is operational.
