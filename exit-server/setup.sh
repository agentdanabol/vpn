#!/usr/bin/env bash
# =============================================================================
# Exit Server (Foreign VPS) Setup Script
# Installs 3X-UI panel with Xray-core for VLESS + Reality + XTLS-Vision
# =============================================================================
# Usage: sudo bash setup.sh
# Requirements: Ubuntu 22.04/24.04 LTS, sudo access, 1+ CPU, 512MB+ RAM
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

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------
[[ $EUID -ne 0 ]] && err "Run with sudo: sudo bash setup.sh"

# Resolve the real user's home directory (not /root when using sudo)
REAL_HOME="${SUDO_USER:+$(eval echo ~"$SUDO_USER")}"
REAL_HOME="${REAL_HOME:-$HOME}"

log "Exit server setup starting..."
echo ""

# ---------------------------------------------------------------------------
# 1. System update & dependencies
# ---------------------------------------------------------------------------
log "Updating system packages..."
apt-get update -qq && apt-get upgrade -y -qq
apt-get install -y -qq curl wget unzip jq socat cron ufw

# ---------------------------------------------------------------------------
# 2. Firewall
# ---------------------------------------------------------------------------
log "Configuring firewall..."
ufw --force reset >/dev/null 2>&1
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment "SSH"
ufw allow 443/tcp comment "VLESS Reality"
ufw allow 2053/tcp comment "3X-UI Panel (close after setup)"
ufw --force enable
log "Firewall configured (22/tcp, 443/tcp, 2053/tcp open)"
warn "Port 2053 is open for initial 3X-UI setup. Close it after configuration:"
warn "  ufw delete allow 2053/tcp"
warn "  Then access panel via SSH tunnel: ssh -L 2053:127.0.0.1:2053 root@SERVER_IP"

# ---------------------------------------------------------------------------
# 3. Sysctl tuning
# ---------------------------------------------------------------------------
log "Applying network optimizations..."
cat > /etc/sysctl.d/99-xray.conf << 'SYSCTL'
# TCP optimizations
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_max_syn_backlog = 8192
net.core.somaxconn = 8192
net.ipv4.ip_forward = 1

# Buffer sizes
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
SYSCTL
sysctl --system -q

# ---------------------------------------------------------------------------
# 4. Generate Reality key pair
# ---------------------------------------------------------------------------
log "Installing Xray-core for key generation..."
bash -c "$(curl -sL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install

log "Generating Reality X25519 key pair..."
KEYS=$(xray x25519)
PRIVATE_KEY=$(echo "$KEYS" | awk '/Private/{print $NF}')
PUBLIC_KEY=$(echo "$KEYS" | awk '/Public/{print $NF}')

[[ -z "$PRIVATE_KEY" ]] && err "Failed to generate X25519 keys. Check xray installation."
[[ -z "$PUBLIC_KEY" ]] && err "Failed to parse public key from xray output."

UUID=$(xray uuid)
SHORT_ID=$(openssl rand -hex 4)

log "Generated credentials:"
echo -e "  ${CYAN}UUID:${NC}        $UUID"
echo -e "  ${CYAN}Private Key:${NC} $PRIVATE_KEY"
echo -e "  ${CYAN}Public Key:${NC}  $PUBLIC_KEY"
echo -e "  ${CYAN}Short ID:${NC}    $SHORT_ID"

# Save credentials
CREDS_FILE="$REAL_HOME/exit-server-credentials.env"
cat > "$CREDS_FILE" << EOF
# Exit Server Credentials - $(date -Iseconds)
# KEEP THIS FILE SECURE. You will need these values for relay server setup.
EXIT_SERVER_IP=$(curl -s4 ifconfig.me || curl -s4 icanhazip.com)
EXIT_UUID=$UUID
EXIT_PRIVATE_KEY=$PRIVATE_KEY
EXIT_PUBLIC_KEY=$PUBLIC_KEY
EXIT_SHORT_ID=$SHORT_ID
EXIT_SNI=www.microsoft.com
EXIT_PORT=443
EOF
chmod 600 "$CREDS_FILE"
[[ -n "${SUDO_USER:-}" ]] && chown "$SUDO_USER:$SUDO_USER" "$CREDS_FILE"
log "Credentials saved to $CREDS_FILE"

# Verify credentials were saved correctly
if ! grep -q "EXIT_PRIVATE_KEY=." "$CREDS_FILE"; then
    err "Private key was not saved to credentials file! Raw xray output was: $KEYS"
fi

# ---------------------------------------------------------------------------
# 5. Stop standalone xray (we'll use 3X-UI's built-in xray)
# ---------------------------------------------------------------------------
systemctl stop xray 2>/dev/null || true
systemctl disable xray 2>/dev/null || true

# ---------------------------------------------------------------------------
# 6. Install 3X-UI panel
# ---------------------------------------------------------------------------
log "Installing 3X-UI panel..."
bash <(curl -sL https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh) << INPUT
y
INPUT

warn "3X-UI installed. Default panel: http://$(curl -s4 ifconfig.me):2053"
warn "CHANGE the default login credentials immediately!"
warn "Let's Encrypt SSL: NOT required for 3X-UI panel. Skip/cancel if prompted."
warn "You can access the panel via SSH tunnel instead (see NEXT STEPS)."
echo ""

# ---------------------------------------------------------------------------
# 7. Create Xray inbound config via template
# ---------------------------------------------------------------------------
log "Preparing Xray configuration template..."
CONFIG_DIR="$REAL_HOME/xray-configs"
mkdir -p "$CONFIG_DIR"

cat > "$CONFIG_DIR/inbound-vless-reality.json" << EOF
{
  "remark": "vless-reality-exit",
  "port": 443,
  "protocol": "vless",
  "settings": {
    "clients": [
      {
        "id": "$UUID",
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
      "dest": "www.microsoft.com:443",
      "xver": 0,
      "serverNames": [
        "www.microsoft.com",
        "microsoft.com"
      ],
      "privateKey": "$PRIVATE_KEY",
      "shortIds": [
        "$SHORT_ID",
        ""
      ]
    }
  },
  "sniffing": {
    "enabled": true,
    "destOverride": [
      "http",
      "tls",
      "quic"
    ]
  }
}
EOF

[[ -n "${SUDO_USER:-}" ]] && chown -R "$SUDO_USER:$SUDO_USER" "$CONFIG_DIR"
log "Xray inbound template saved to $CONFIG_DIR/inbound-vless-reality.json"

# ---------------------------------------------------------------------------
# 8. Auto-update cron
# ---------------------------------------------------------------------------
log "Setting up weekly Xray-core auto-update..."
cat > /etc/cron.weekly/update-xray << 'CRON'
#!/bin/bash
bash -c "$(curl -sL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
x-ui restart
CRON
chmod +x /etc/cron.weekly/update-xray

# ---------------------------------------------------------------------------
# 9. Summary
# ---------------------------------------------------------------------------
echo ""
echo "============================================================"
echo -e "${GREEN} EXIT SERVER SETUP COMPLETE${NC}"
echo "============================================================"
echo ""
echo "  Server IP:    $(curl -s4 ifconfig.me)"
echo "  VLESS Port:   443"
echo "  UUID:         $UUID"
echo "  Public Key:   $PUBLIC_KEY"
echo "  Short ID:     $SHORT_ID"
echo "  SNI:          www.microsoft.com"
echo ""
echo "  3X-UI Panel:  http://$(curl -s4 ifconfig.me):2053"
echo ""
echo "  Credentials:  $CREDS_FILE"
echo ""
echo "============================================================"
echo -e "${YELLOW} NEXT STEPS:${NC}"
echo ""
echo "  1. RESET 3X-UI PASSWORD (script auto-install may set random creds):"
echo "     x-ui setting -username admin -password admin"
echo "     x-ui restart"
echo ""
echo "  2. OPEN 3X-UI PANEL: http://$(curl -s4 ifconfig.me):2053"
echo "     - Let's Encrypt SSL: skip it, not needed for admin panel"
echo "     - Login with admin/admin, then change password immediately"
echo ""
echo "  3. SECURITY HARDENING in Panel Settings:"
echo "     - Change Panel Port to a random number (e.g. 58431)"
echo "     - Set Panel Root URL Path (e.g. /mysecretpanel)"
echo "     - Set Subscription URL Path (e.g. /mysecretsubscription)"
echo "     - Save & Restart Panel"
echo "     - Update firewall: ufw allow <NEW_PORT>/tcp && ufw delete allow 2053/tcp"
echo ""
echo "  4. ADD INBOUND in 3X-UI → Inbounds → + Add Inbound:"
echo "     - Protocol: vless, Port: 443"
echo "     - Client section: ID = $UUID, Flow = xtls-rprx-vision"
echo "     - Authentication: x25519"
echo "     - decryption: none, encryption: none"
echo "     - Transmission: tcp, Security: reality, uTLS: chrome"
echo "     - Target: www.microsoft.com:443"
echo "     - SNI: www.microsoft.com,microsoft.com"
echo "     - Private Key: $PRIVATE_KEY"
echo "     - Short IDs: $SHORT_ID"
echo "     - Verify: ss -tlnp | grep 443  (should show xray on port 443)"
echo ""
echo "  5. COPY CREDENTIALS to relay server:"
echo "     scp $CREDS_FILE root@RELAY_IP:~/"
echo ""
echo "  6. RUN relay-server/setup.sh on the Russian VPS"
echo ""
echo "  7. LOCK DOWN after relay is set up:"
echo "     ufw delete allow 443/tcp"
echo "     ufw allow from RELAY_IP to any port 443 proto tcp  # only relay can connect"
echo "     ufw delete allow 2053/tcp  # close panel, use SSH tunnel instead:"
echo "     ssh -L 2053:127.0.0.1:2053 root@$(curl -s4 ifconfig.me)"
echo "============================================================"
