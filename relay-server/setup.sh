#!/usr/bin/env bash
# =============================================================================
# Relay Server (Russian VPS) Setup Script
# Configures VLESS+Reality inbound (for clients) and outbound (to exit server)
# =============================================================================
# Usage: sudo bash setup.sh
# Requirements: Ubuntu 22.04/24.04 LTS, sudo access, 1+ CPU, 512MB+ RAM
# Pre-requisite: exit-server-credentials.env from exit server setup
# =============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log()  { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[x]${NC} $1"; exit 1; }

[[ $EUID -ne 0 ]] && err "Run with sudo: sudo bash setup.sh"

# Resolve the real user's home directory (not /root when using sudo)
REAL_HOME="${SUDO_USER:+$(eval echo ~"$SUDO_USER")}"
REAL_HOME="${REAL_HOME:-$HOME}"

# ---------------------------------------------------------------------------
# 1. Load or request exit server credentials
# ---------------------------------------------------------------------------
CREDS_FILE="$REAL_HOME/exit-server-credentials.env"

if [[ -f "$CREDS_FILE" ]]; then
    log "Loading exit server credentials from $CREDS_FILE"
    source "$CREDS_FILE"
else
    warn "Exit server credentials file not found at $CREDS_FILE"
    echo "Enter exit server details manually:"
    read -rp "  Exit server IP: " EXIT_SERVER_IP
    read -rp "  Exit server UUID: " EXIT_UUID
    read -rp "  Exit server Public Key: " EXIT_PUBLIC_KEY
    read -rp "  Exit server Short ID: " EXIT_SHORT_ID
    read -rp "  Exit server SNI [www.microsoft.com]: " EXIT_SNI
    EXIT_SNI=${EXIT_SNI:-www.microsoft.com}
    EXIT_PORT=443
fi

echo ""
log "Exit server: $EXIT_SERVER_IP:${EXIT_PORT:-443}"
log "Exit UUID:   $EXIT_UUID"
echo ""

# ---------------------------------------------------------------------------
# 2. System update & dependencies
# ---------------------------------------------------------------------------
log "Updating system packages..."
apt-get update -qq && apt-get upgrade -y -qq
apt-get install -y -qq curl wget unzip jq socat cron ufw

# ---------------------------------------------------------------------------
# 3. Firewall
# ---------------------------------------------------------------------------
log "Configuring firewall..."
ufw --force reset >/dev/null 2>&1
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment "SSH"
ufw allow 443/tcp comment "VLESS Reality inbound"
ufw allow 2053/tcp comment "3X-UI Panel (close after setup)"
ufw --force enable
log "Firewall configured (22/tcp, 443/tcp, 2053/tcp open)"
warn "Port 2053 is open for initial 3X-UI setup. Close it after configuration:"
warn "  ufw delete allow 2053/tcp"
warn "  Then access panel via SSH tunnel: ssh -L 2053:127.0.0.1:2053 user@SERVER_IP"

# ---------------------------------------------------------------------------
# 4. Sysctl tuning
# ---------------------------------------------------------------------------
log "Applying network optimizations..."
cat > /etc/sysctl.d/99-xray.conf << 'SYSCTL'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_max_syn_backlog = 8192
net.core.somaxconn = 8192
net.ipv4.ip_forward = 1
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
SYSCTL
sysctl --system -q

# ---------------------------------------------------------------------------
# 5. Install Xray-core & generate relay keys
# ---------------------------------------------------------------------------
log "Installing Xray-core..."
bash -c "$(curl -sL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install

log "Generating relay Reality key pair..."
RELAY_KEYS=$(xray x25519)
RELAY_PRIVATE_KEY=$(echo "$RELAY_KEYS" | awk '/Private/{print $NF}')
RELAY_PUBLIC_KEY=$(echo "$RELAY_KEYS" | awk '/Public/{print $NF}')

[[ -z "$RELAY_PRIVATE_KEY" ]] && err "Failed to generate X25519 keys. Check xray installation."
[[ -z "$RELAY_PUBLIC_KEY" ]] && err "Failed to parse public key from xray output."

RELAY_UUID=$(xray uuid)
RELAY_SHORT_ID=$(openssl rand -hex 4)
RELAY_IP=$(curl -s4 ifconfig.me || curl -s4 icanhazip.com)

log "Relay credentials generated:"
echo -e "  ${CYAN}Relay UUID:${NC}        $RELAY_UUID"
echo -e "  ${CYAN}Relay Public Key:${NC}  $RELAY_PUBLIC_KEY"
echo -e "  ${CYAN}Relay Short ID:${NC}    $RELAY_SHORT_ID"

# ---------------------------------------------------------------------------
# 6. Stop standalone xray (will use 3X-UI)
# ---------------------------------------------------------------------------
systemctl stop xray 2>/dev/null || true
systemctl disable xray 2>/dev/null || true

# ---------------------------------------------------------------------------
# 7. Install 3X-UI panel
# ---------------------------------------------------------------------------
log "Installing 3X-UI panel..."
bash <(curl -sL https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh) << INPUT
y
INPUT

warn "Let's Encrypt SSL: NOT required for 3X-UI panel. Skip/cancel if prompted."
warn "You can access the panel via SSH tunnel instead (see NEXT STEPS)."

# ---------------------------------------------------------------------------
# 8. Prepare Xray config with relay chain
# ---------------------------------------------------------------------------
log "Preparing Xray configuration..."
CONFIG_DIR="$REAL_HOME/xray-configs"
mkdir -p "$CONFIG_DIR"

# Full config for relay mode
cat > "$CONFIG_DIR/relay-config.json" << EOF
{
  "log": {
    "loglevel": "warning",
    "access": "/var/log/xray/access.log",
    "error": "/var/log/xray/error.log"
  },
  "inbounds": [
    {
      "tag": "vless-reality-in",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "$RELAY_UUID",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "www.google.com:443",
          "xver": 0,
          "serverNames": [
            "www.google.com",
            "google.com"
          ],
          "privateKey": "$RELAY_PRIVATE_KEY",
          "shortIds": [
            "$RELAY_SHORT_ID",
            ""
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"],
        "routeOnly": true
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {}
    },
    {
      "tag": "exit-vless",
      "protocol": "vless",
      "settings": {
        "vnext": [
          {
            "address": "$EXIT_SERVER_IP",
            "port": ${EXIT_PORT:-443},
            "users": [
              {
                "id": "$EXIT_UUID",
                "encryption": "none",
                "flow": "xtls-rprx-vision"
              }
            ]
          }
        ]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "fingerprint": "chrome",
          "serverName": "${EXIT_SNI:-www.microsoft.com}",
          "publicKey": "$EXIT_PUBLIC_KEY",
          "shortId": "$EXIT_SHORT_ID"
        }
      }
    },
    {
      "tag": "block",
      "protocol": "blackhole",
      "settings": {}
    }
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
      {
        "type": "field",
        "outboundTag": "block",
        "protocol": ["bittorrent"]
      },
      {
        "type": "field",
        "outboundTag": "exit-vless",
        "domain": [
          "geosite:youtube",
          "geosite:google",
          "geosite:facebook",
          "geosite:twitter",
          "geosite:instagram",
          "geosite:tiktok",
          "geosite:linkedin",
          "geosite:discord",
          "geosite:spotify",
          "geosite:netflix",
          "geosite:openai",
          "geosite:github",
          "domain:claude.ai",
          "domain:claude.com",
          "domain:anthropic.com",
          "domain:notion.so",
          "domain:notion.site",
          "domain:notionusercontent.com",
          "domain:medium.com",
          "domain:reddit.com",
          "domain:redd.it",
          "domain:redditmedia.com",
          "domain:bbc.com",
          "domain:bbci.co.uk",
          "domain:telegraph.co.uk",
          "domain:reuters.com",
          "domain:docker.io",
          "domain:docker.com",
          "domain:npmjs.org",
          "domain:npmjs.com",
          "domain:pypi.org",
          "domain:hub.docker.com"
        ]
      },
      {
        "type": "field",
        "outboundTag": "exit-vless",
        "ip": [
          "geoip:us",
          "geoip:gb",
          "geoip:de",
          "geoip:nl",
          "geoip:fr"
        ]
      }
    ]
  }
}
EOF

[[ -n "${SUDO_USER:-}" ]] && chown -R "$SUDO_USER:$SUDO_USER" "$CONFIG_DIR"
log "Relay config saved to $CONFIG_DIR/relay-config.json"

# ---------------------------------------------------------------------------
# 9. Save all credentials
# ---------------------------------------------------------------------------
RELAY_CREDS="$REAL_HOME/relay-server-credentials.env"
cat > "$RELAY_CREDS" << EOF
# Relay Server Credentials - $(date -Iseconds)
# These are needed for client (MikroTik / sing-box) configuration

# --- Relay server (connect clients here) ---
RELAY_SERVER_IP=$RELAY_IP
RELAY_UUID=$RELAY_UUID
RELAY_PRIVATE_KEY=$RELAY_PRIVATE_KEY
RELAY_PUBLIC_KEY=$RELAY_PUBLIC_KEY
RELAY_SHORT_ID=$RELAY_SHORT_ID
RELAY_SNI=www.google.com
RELAY_PORT=443

# --- Exit server (relay connects here automatically) ---
EXIT_SERVER_IP=$EXIT_SERVER_IP
EXIT_PORT=${EXIT_PORT:-443}
EXIT_SNI=${EXIT_SNI:-www.microsoft.com}
EOF
chmod 600 "$RELAY_CREDS"
[[ -n "${SUDO_USER:-}" ]] && chown "$SUDO_USER:$SUDO_USER" "$RELAY_CREDS"

# ---------------------------------------------------------------------------
# 10. VLESS share link for clients
# ---------------------------------------------------------------------------
SHARE_LINK="vless://${RELAY_UUID}@${RELAY_IP}:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.google.com&fp=chrome&pbk=${RELAY_PUBLIC_KEY}&sid=${RELAY_SHORT_ID}&type=tcp#relay-vless-reality"

SHARE_FILE="$REAL_HOME/client-share-link.txt"
echo "$SHARE_LINK" > "$SHARE_FILE"
chmod 600 "$SHARE_FILE"
[[ -n "${SUDO_USER:-}" ]] && chown "$SUDO_USER:$SUDO_USER" "$SHARE_FILE"

# ---------------------------------------------------------------------------
# 11. Auto-update cron
# ---------------------------------------------------------------------------
log "Setting up weekly Xray-core auto-update..."
cat > /etc/cron.weekly/update-xray << 'CRON'
#!/bin/bash
bash -c "$(curl -sL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
x-ui restart
CRON
chmod +x /etc/cron.weekly/update-xray

# ---------------------------------------------------------------------------
# 12. Summary
# ---------------------------------------------------------------------------
echo ""
echo "============================================================"
echo -e "${GREEN} RELAY SERVER SETUP COMPLETE${NC}"
echo "============================================================"
echo ""
echo "  Relay IP:      $RELAY_IP"
echo "  Relay Port:    443"
echo "  Relay UUID:    $RELAY_UUID"
echo "  Relay PubKey:  $RELAY_PUBLIC_KEY"
echo "  Relay ShortID: $RELAY_SHORT_ID"
echo "  Relay SNI:     www.google.com"
echo ""
echo "  Exit Server:   $EXIT_SERVER_IP"
echo ""
echo "  3X-UI Panel:   http://${RELAY_IP}:2053"
echo ""
echo "  Share Link:    $SHARE_FILE"
echo "  Credentials:   $RELAY_CREDS"
echo ""
echo "============================================================"
echo -e "${YELLOW} NEXT STEPS:${NC}"
echo ""
echo "  1. RESET 3X-UI PASSWORD (script auto-install may set random creds):"
echo "     x-ui setting -username admin -password admin"
echo "     x-ui restart"
echo ""
echo "  2. OPEN 3X-UI PANEL: http://${RELAY_IP}:2053"
echo "     - Let's Encrypt SSL: skip it, not needed for admin panel"
echo "     - Login with admin/admin, then change password immediately"
echo ""
echo "  3. SECURITY HARDENING in Panel Settings:"
echo "     - Change Panel Port to a random number (e.g. 49122)"
echo "     - Set Panel Root URL Path (e.g. /mysecretpanel)"
echo "     - Set Subscription URL Path (e.g. /mysecretsub)"
echo "     - Save & Restart Panel"
echo "     - Update firewall: ufw allow <NEW_PORT>/tcp && ufw delete allow 2053/tcp"
echo ""
echo "  4. ADD INBOUND in 3X-UI → Inbounds → + Add Inbound:"
echo "     - Protocol: vless, Port: 443"
echo "     - Client section: ID = $RELAY_UUID, Flow = xtls-rprx-vision"
echo "     - Authentication: x25519"
echo "     - decryption: none, encryption: none"
echo "     - Transmission: tcp, Security: reality, uTLS: chrome"
echo "     - Target: www.google.com:443"
echo "     - SNI: www.google.com,google.com"
echo "     - Private Key: $RELAY_PRIVATE_KEY"
echo "     - Short IDs: $RELAY_SHORT_ID"
echo ""
echo "  5. ADD OUTBOUND in 3X-UI → Outbounds → + Add Outbound:"
echo "     - Protocol: vless, Tag: exit-vless"
echo "     - Address: $EXIT_SERVER_IP, Port: ${EXIT_PORT:-443}"
echo "     - ID: $EXIT_UUID, encryption: none"
echo "     - Transmission: tcp, Security: reality"
echo "     - SNI: ${EXIT_SNI:-www.microsoft.com}"
echo "     - Public Key: $EXIT_PUBLIC_KEY"
echo "     - Short ID: $EXIT_SHORT_ID"
echo "     - uTLS: chrome"
echo "     NOTE: if 3X-UI drops the 'settings' section on save, re-edit"
echo "     the outbound JSON and ensure vnext/users are present."
echo ""
echo "  6. ADD ROUTING RULES in 3X-UI → Routing Rules:"
echo "     Rule 1: Domain=geosite:youtube,geosite:google,geosite:facebook,"
echo "             geosite:twitter,geosite:instagram,... → Outbound: exit-vless"
echo "     Rule 2: IP=geoip:us,geoip:gb,geoip:de,geoip:nl,geoip:fr → Outbound: exit-vless"
echo "     Rule 3: Protocol=bittorrent → Outbound: block"
echo "     Full domain list: see $CONFIG_DIR/relay-config.json"
echo ""
echo "  7. VERIFY: ss -tlnp | grep 443  (should show xray on port 443)"
echo ""
echo "  8. TEST: Import share link into Hiddify/v2rayTun on phone:"
echo "     cat $SHARE_FILE"
echo ""
echo "  9. LOCK DOWN after everything works:"
echo "     ufw delete allow 2053/tcp  # close panel, use SSH tunnel:"
echo "     ssh -L 2053:127.0.0.1:2053 user@${RELAY_IP}"
echo "============================================================"
echo ""
echo -e "${CYAN}Client share link (copy to sing-box/Hiddify):${NC}"
echo "$SHARE_LINK"
echo ""
