#!/usr/bin/env bash
# =============================================================================
# Generate Xray Reality key pair and UUID
# =============================================================================
# Usage: bash generate-keys.sh
# Requires: xray binary installed (or run on a server after setup)
# =============================================================================

set -euo pipefail

# Check if xray is available
if ! command -v xray &>/dev/null; then
    echo "Xray not found. Installing..."
    bash -c "$(curl -sL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
fi

echo "=== Xray Reality Credentials ==="
echo ""

# Generate X25519 key pair
KEYS=$(xray x25519)
PRIVATE_KEY=$(echo "$KEYS" | grep "Private" | awk '{print $3}')
PUBLIC_KEY=$(echo "$KEYS" | grep "Public" | awk '{print $3}')

# Generate UUID
UUID=$(xray uuid)

# Generate Short ID (random 8-char hex)
SHORT_ID=$(openssl rand -hex 4)

echo "UUID:         $UUID"
echo "Private Key:  $PRIVATE_KEY"
echo "Public Key:   $PUBLIC_KEY"
echo "Short ID:     $SHORT_ID"
echo ""
echo "--- For server config (keep private key secret!) ---"
echo "  privateKey: $PRIVATE_KEY"
echo "  shortIds:   [\"$SHORT_ID\", \"\"]"
echo ""
echo "--- For client config ---"
echo "  publicKey:  $PUBLIC_KEY"
echo "  shortId:    $SHORT_ID"
echo ""

# Generate share link template
echo "--- VLESS share link template ---"
echo "vless://${UUID}@<SERVER_IP>:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp#my-server"
