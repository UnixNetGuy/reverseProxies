#!/bin/bash
# reverseproxyhardening.sh
# s assurer que les cle public sont generee et copie vers les hotes distant pour ne pas se bloquer l acces
set -euo pipefail
source ./vars.sh


echo "== [] Paquets de base =="
apt update
apt install -y ufw fail2ban

echo "== [] Installation CrowdSec =="
curl -s https://install.crowdsec.net | bash
apt install -y crowdsec crowdsec-firewall-bouncer-iptables


echo "== [] Démarrage =="
systemctl enable --now crowdsec
systemctl enable --now crowdsec-firewall-bouncer

echo "== [] Setup nginx-bouncer"
apt install -y nginx lua5.1 libnginx-mod-http-lua luarocks gettext-base lua-cjson
apt install -y crowdsec-nginx-bouncer
sudo systemctl restart nginx

echo "== [] setup appsec =="
sudo cscli collections install \
    crowdsecurity/appsec-virtual-patching \
    crowdsecurity/appsec-generic-rules

sudo mkdir -p /etc/crowdsec/acquis.d
sudo tee /etc/crowdsec/acquis.d/appsec.yaml > /dev/null <<'EOF'
appsec_configs:
  - crowdsecurity/appsec-default
labels:
  type: appsec
listen_addr: 127.0.0.1:7422
source: appsec
EOF
sudo systemctl restart crowdsec

sudo sed -i 's|^APPSEC_URL=.*|APPSEC_URL=http://127.0.0.1:7422|' \
    /etc/crowdsec/bouncers/crowdsec-nginx-bouncer.conf
sudo systemctl restart nginx


echo ""
echo "Terminé. Vérifications :"
echo "  cscli metrics"
echo "  cscli bouncers list"
echo "  cscli decisions list"
echo ""

echo "== [] fail2ban =="
cat > /etc/fail2ban/jail.local << 'EOF'
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
backend  = systemd

[sshd]
enabled = true
EOF
systemctl enable --now fail2ban


echo "== [] hardening ssh =="
cat > /etc/ssh/sshd_config << 'EOF'
Port 22
Protocol 2
PermitRootLogin no
PasswordAuthentication no
ChallengeResponseAuthentication no
PubkeyAuthentication yes
LogLevel VERBOSE
MaxSessions 2
UsePAM yes
X11Forwarding no
ClientAliveInterval 300
ClientAliveCountMax 2
PermitEmptyPasswords no
LoginGraceTime 30
MaxAuthTries 3
#AllowUsers yourAlowedUser
AllowTcpForwarding no
TCPKeepAlive no
AllowAgentForwarding no
#Subsystem sftp /usr/lib/openssh/sftp-server
EOF



echo ""
echo "Terminé pour cet hôte."
