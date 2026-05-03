# =============================================================================
# MikroTik: Selective Routing Rules
# =============================================================================
# Routes traffic to blocked destinations through VPN tunnel.
# Works with both container-based Xray and AmneziaWG approaches.
# =============================================================================
# Prerequisites:
#   - VPN interface already configured (container veth or AmneziaWG)
#   - DoH configured (01-doh-setup.rsc)
# =============================================================================
# IMPORTANT: Replace <VPN_INTERFACE> with your actual interface name:
#   - For container Xray: "veth-xray" or your veth name
#   - For AmneziaWG: "amneziawg1" or your AWG interface name
# Replace <VPN_GATEWAY> with the gateway IP of the VPN interface
# =============================================================================

# ---------------------------------------------------------------------------
# Variables - EDIT THESE
# ---------------------------------------------------------------------------
# :local vpnInterface "veth-xray"
# :local vpnGateway "192.168.89.2"
# :local lanSubnet "192.168.88.0/24"

# ---------------------------------------------------------------------------
# 1. Create routing table for VPN-bound traffic
# ---------------------------------------------------------------------------
/routing table
add disabled=no fib name=vpn-table

# ---------------------------------------------------------------------------
# 2. Create address list for domains/IPs to route through VPN
#    MikroTik resolves domain names and updates IPs when DNS TTL expires
# ---------------------------------------------------------------------------
/ip firewall address-list

# --- Popular blocked services (add/remove as needed) ---
add list=route-via-vpn address=youtube.com comment="YouTube"
add list=route-via-vpn address=googlevideo.com comment="YouTube CDN"
add list=route-via-vpn address=ytimg.com comment="YouTube images"
add list=route-via-vpn address=ggpht.com comment="YouTube avatars"
add list=route-via-vpn address=instagram.com comment="Instagram"
add list=route-via-vpn address=cdninstagram.com comment="Instagram CDN"
add list=route-via-vpn address=facebook.com comment="Facebook"
add list=route-via-vpn address=fbcdn.net comment="Facebook CDN"
add list=route-via-vpn address=twitter.com comment="Twitter/X"
add list=route-via-vpn address=x.com comment="X"
add list=route-via-vpn address=twimg.com comment="Twitter CDN"
add list=route-via-vpn address=linkedin.com comment="LinkedIn"
add list=route-via-vpn address=discord.com comment="Discord"
add list=route-via-vpn address=discord.gg comment="Discord"
add list=route-via-vpn address=discordapp.com comment="Discord CDN"
add list=route-via-vpn address=medium.com comment="Medium"
add list=route-via-vpn address=spotify.com comment="Spotify"
add list=route-via-vpn address=open.spotify.com comment="Spotify"
add list=route-via-vpn address=chatgpt.com comment="ChatGPT"
add list=route-via-vpn address=openai.com comment="OpenAI"
add list=route-via-vpn address=claude.ai comment="Claude"
add list=route-via-vpn address=anthropic.com comment="Anthropic"
add list=route-via-vpn address=notion.so comment="Notion"
add list=route-via-vpn address=notion.site comment="Notion"

# --- Subnet-level blocks (from antifilter, added by update script) ---
# These are managed by 03-update-antifilter.rsc

# ---------------------------------------------------------------------------
# 3. DNS static entries for subdomain matching
#    This ensures *.youtube.com, *.instagram.com etc. also get routed
# ---------------------------------------------------------------------------
/ip dns static
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=youtube.com comment="Route all youtube subdomains"
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=googlevideo.com comment="YouTube video CDN"
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=ytimg.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=ggpht.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=instagram.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=cdninstagram.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=facebook.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=fbcdn.net
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=twitter.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=x.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=twimg.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=linkedin.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=discord.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=discordapp.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=discord.gg
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=medium.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=spotify.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=chatgpt.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=openai.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=claude.ai
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=anthropic.com
add type=FWD match-subdomain=yes address-list=route-via-vpn forward-to=8.8.8.8 name=notion.so

# ---------------------------------------------------------------------------
# 4. Mangle rules - mark connections and route them
# ---------------------------------------------------------------------------
/ip firewall mangle

# Mark connections going to VPN destinations
add chain=prerouting \
    action=mark-connection \
    new-connection-mark=vpn-mark \
    passthrough=yes \
    connection-mark=no-mark \
    dst-address-list=route-via-vpn \
    in-interface-list=!WAN \
    comment="Mark connections to blocked destinations"

# Mark routing for those connections
add chain=prerouting \
    action=mark-routing \
    new-routing-mark=vpn-table \
    passthrough=no \
    connection-mark=vpn-mark \
    comment="Route marked connections through VPN"

# ---------------------------------------------------------------------------
# 5. Route via VPN interface
#    EDIT: Replace gateway and interface with your actual values
# ---------------------------------------------------------------------------
# /ip route
# add dst-address=0.0.0.0/0 gateway=<VPN_GATEWAY> routing-table=vpn-table \
#     comment="Default route for VPN traffic"

# ---------------------------------------------------------------------------
# 6. NAT masquerade for VPN interface
#    EDIT: Replace out-interface with your VPN interface name
# ---------------------------------------------------------------------------
# /ip firewall nat
# add chain=srcnat out-interface=<VPN_INTERFACE> action=masquerade \
#     comment="NAT for VPN tunnel"

# ---------------------------------------------------------------------------
# 7. MSS clamping (prevents MTU issues in tunnels)
#    EDIT: Replace out-interface with your VPN interface name
# ---------------------------------------------------------------------------
# /ip firewall mangle
# add chain=forward action=change-mss new-mss=1360 \
#     out-interface=<VPN_INTERFACE> passthrough=yes \
#     protocol=tcp tcp-flags=syn tcp-mss=1361-65535 \
#     comment="MSS clamp for VPN tunnel"
