# =============================================================================
# MikroTik: Xray VLESS Client via Container
# =============================================================================
# Runs Xray-core as a container on MikroTik for direct VLESS+Reality tunnel.
# =============================================================================
# Requirements:
#   - RouterOS v7.x (ARM, ARM64, or x86)
#   - USB storage or external disk (containers need persistent storage)
#   - Container mode enabled
# =============================================================================
# IMPORTANT: Replace all <PLACEHOLDER> values with your actual config
# =============================================================================

# ---------------------------------------------------------------------------
# 1. Enable container mode (requires power-cycle after this!)
# ---------------------------------------------------------------------------
/system/device-mode/update container=yes
# >>> POWER-CYCLE THE ROUTER AFTER THIS COMMAND <<<

# ---------------------------------------------------------------------------
# 2. Configure container storage
#    Adjust disk name (usb1, disk1, etc.) to match your setup
# ---------------------------------------------------------------------------
/container config
set registry-url=https://registry-1.docker.io \
    tmpdir=usb1/containers/tmp \
    layer-dir=usb1/containers/layers

# ---------------------------------------------------------------------------
# 3. Create network infrastructure for container
# ---------------------------------------------------------------------------

# Bridge for container networking
/interface bridge
add name=br-containers comment="Container bridge"

# Virtual ethernet for Xray container
/interface veth
add name=veth-xray \
    address=192.168.89.2/24 \
    gateway=192.168.89.1 \
    comment="Xray VLESS container"

# Attach veth to bridge
/interface bridge port
add bridge=br-containers interface=veth-xray

# IP address on router side
/ip address
add address=192.168.89.1/24 interface=br-containers comment="Container network"

# ---------------------------------------------------------------------------
# 4. Create environment variables with VLESS credentials
#    EDIT these values from relay-server-credentials.env
# ---------------------------------------------------------------------------
/container envs
add name=xray-env \
    key=RELAY_ADDRESS value="<RELAY_SERVER_IP>"
add name=xray-env \
    key=RELAY_PORT value="443"
add name=xray-env \
    key=RELAY_UUID value="<RELAY_UUID>"
add name=xray-env \
    key=RELAY_PUBLIC_KEY value="<RELAY_PUBLIC_KEY>"
add name=xray-env \
    key=RELAY_SHORT_ID value="<RELAY_SHORT_ID>"
add name=xray-env \
    key=RELAY_SNI value="www.google.com"

# For combined mihomo container (alternative, single container approach):
# /container envs
# add name=mihomo-env \
#     key=SRV1 \
#     value="vless://<RELAY_UUID>@<RELAY_SERVER_IP>:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.google.com&fp=chrome&pbk=<RELAY_PUBLIC_KEY>&sid=<RELAY_SHORT_ID>&type=tcp#relay"

# ---------------------------------------------------------------------------
# 5. Pull and create container
#    Option A: Combined mihomo container (simpler, recommended)
# ---------------------------------------------------------------------------
/container
add remote-image=docker.io/wiktorbgu/mihomo-mikrotik:latest \
    interface=veth-xray \
    envlist=mihomo-env \
    root-dir=usb1/containers/mihomo \
    dns=8.8.8.8,8.8.4.4 \
    logging=yes \
    start-on-boot=yes \
    comment="VLESS Reality client"

# ---------------------------------------------------------------------------
# 5b. Option B: Separate xray + tun2socks containers (more control)
#     Uncomment below if you prefer this approach
# ---------------------------------------------------------------------------
# /container
# add remote-image=docker.io/wiktorbgu/vless-hev-socks5-tunnel-mikrotik:latest \
#     interface=veth-xray \
#     envlist=xray-env \
#     root-dir=usb1/containers/xray \
#     dns=8.8.8.8,8.8.4.4 \
#     logging=yes \
#     start-on-boot=yes \
#     comment="VLESS + tun2socks"

# ---------------------------------------------------------------------------
# 6. Start the container
#    Wait for image pull to complete (check /container print)
# ---------------------------------------------------------------------------
# /container start [find comment="VLESS Reality client"]

# ---------------------------------------------------------------------------
# 7. Routing - send VPN traffic through the container
# ---------------------------------------------------------------------------

# Routing table
/routing table
add disabled=no fib name=vpn-table

# Default route for VPN traffic goes through container
/ip route
add dst-address=0.0.0.0/0 gateway=192.168.89.2 \
    routing-table=vpn-table \
    comment="Route VPN traffic through Xray container"

# NAT masquerade for container interface
/ip firewall nat
add chain=srcnat out-interface=br-containers action=masquerade \
    comment="NAT for Xray container"

# MSS clamping
/ip firewall mangle
add chain=forward action=change-mss new-mss=1360 \
    out-interface=br-containers passthrough=yes \
    protocol=tcp tcp-flags=syn tcp-mss=1361-65535 \
    comment="MSS clamp for container tunnel"

# ---------------------------------------------------------------------------
# 8. Verify
# ---------------------------------------------------------------------------
# Check container is running:
#   /container print
#
# Check logs:
#   /log print where topics~"container"
#
# Test routing:
#   /tool traceroute youtube.com routing-table=vpn-table
#
# If container won't start, check:
#   - USB storage is mounted and has space
#   - Container image is fully downloaded (/container print shows status)
#   - Device mode has container=yes (requires power-cycle)
