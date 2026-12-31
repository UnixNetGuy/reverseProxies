#!/bin/bash
# vars.sh — à sourcer en début de chaque script : `source ./vars.sh`
# Adapte ces valeurs à ta topologie réelle avant d'exécuter quoi que ce soit.

DOMAIN="yourcorp.com"
ADMIN_EMAIL="ops@yourcorp.com"

# --- IPs internes ---
VIP="192.168.200.180"
PROXY1_IP="192.168.200.171"
PROXY2_IP="192.168.200.145"
BASTION_IP="192.168.100.118"
KEEPALIVED_AUTH_PASS="bofote"

# --- Cloudflare (rafraîchir depuis https://www.cloudflare.com/ips-v4 si besoin) ---
CLOUDFLARE_RANGES=(
    173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22
    141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20
    197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13
    104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
)
