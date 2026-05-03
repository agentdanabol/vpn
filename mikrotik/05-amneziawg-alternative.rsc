# =============================================================================
# MikroTik: AmneziaWG Alternative (simpler approach)
# =============================================================================
# If Xray containers are too complex or your MikroTik doesn't support them,
# use AmneziaWG between MikroTik and the Russian relay server.
# =============================================================================
# Architecture:
#   MikroTik --[AmneziaWG]--> Russian VPS --[VLESS+Reality]--> Foreign VPS
#
# The Russian relay server runs both:
#   1. AmneziaWG server (for MikroTik connection)
#   2. Xray VLESS client (connecting to exit server)
# =============================================================================
# Requirements:
#   - RouterOS v7.x with container support
#   - AmneziaWG container OR RouterOS with WireGuard (+ obfuscation on server)
# =============================================================================

# ---------------------------------------------------------------------------
# Option A: AmneziaWG via container on MikroTik
# (Best option - full AmneziaWG 2.0 support)
# ---------------------------------------------------------------------------

# 1. Container setup (same as 04-container-xray.rsc steps 1-3)
#    Assumes br-containers and storage are already configured

# /interface veth
# add name=veth-awg address=192.168.90.2/24 gateway=192.168.90.1
# /interface bridge port
# add bridge=br-containers interface=veth-awg
# /ip address
# add address=192.168.90.1/24 interface=br-containers

# /container envs
# add name=awg-env key=AWG_CONFIG value="<BASE64_ENCODED_AWG_CONFIG>"

# /container
# add remote-image=docker.io/wiktorbgu/amneziawg-mikrotik:latest \
#     interface=veth-awg \
#     envlist=awg-env \
#     root-dir=usb1/containers/awg \
#     start-on-boot=yes

# ---------------------------------------------------------------------------
# Option B: Standard WireGuard on MikroTik + AmneziaWG server on relay
# (Simpler but slightly less secure - works if relay is in Russia
#  and TSPU doesn't inspect domestic traffic aggressively)
# ---------------------------------------------------------------------------

# WARNING: Standard WireGuard IS detected by TSPU even within Russia.
# This option works ONLY if your ISP's TSPU is not inspecting domestic traffic.
# For reliable operation, use Option A (container) or the Xray container method.

# 1. Create WireGuard interface
/interface wireguard
add name=wg-relay \
    listen-port=0 \
    mtu=1420 \
    comment="WireGuard to relay (use only if domestic WG works)"

# 2. Add peer (relay server)
#    EDIT: Replace with values from relay server's WireGuard config
/interface wireguard peers
add interface=wg-relay \
    public-key="<RELAY_WG_PUBLIC_KEY>" \
    endpoint-address=<RELAY_SERVER_IP> \
    endpoint-port=51820 \
    allowed-address=0.0.0.0/0 \
    persistent-keepalive=25 \
    comment="Relay server"

# 3. Assign IP to WireGuard interface
/ip address
add address=10.10.10.2/24 interface=wg-relay comment="WG tunnel address"

# 4. Routing
/routing table
add disabled=no fib name=vpn-table

/ip route
add dst-address=0.0.0.0/0 gateway=10.10.10.1 \
    routing-table=vpn-table \
    comment="Route VPN traffic through WG relay"

# 5. NAT
/ip firewall nat
add chain=srcnat out-interface=wg-relay action=masquerade \
    comment="NAT for WireGuard relay"

# 6. MSS clamp
/ip firewall mangle
add chain=forward action=change-mss new-mss=1360 \
    out-interface=wg-relay passthrough=yes \
    protocol=tcp tcp-flags=syn tcp-mss=1361-65535 \
    comment="MSS clamp for WG tunnel"

# ---------------------------------------------------------------------------
# Relay Server Side: AmneziaWG + Xray Setup
# ---------------------------------------------------------------------------
# On the Russian relay VPS, you need to run:
#
# 1. AmneziaWG server (listening for MikroTik connections):
#    docker run -d --name=amneziawg \
#      --cap-add=NET_ADMIN --cap-add=SYS_MODULE \
#      -v /etc/amneziawg:/etc/amnezia/amneziawg \
#      -p 51820:51820/udp \
#      amneziavpn/amneziawg:latest
#
# 2. Xray-core client (connecting to exit server):
#    Already configured if you ran relay-server/setup.sh
#
# 3. Configure routing on relay so traffic from AmneziaWG clients
#    goes through the Xray tunnel to the exit server.
