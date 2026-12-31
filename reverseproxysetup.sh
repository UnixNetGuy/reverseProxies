#!/bin/bash
# reverseproxysetup.sh
# À exécuter sur reproxy1 ET reproxy2, avec ROLE et PRIORITY adaptés à chacun.
#
# Usage :
#   sudo ROLE=MASTER  PRIORITY=150 MY_IP=10.10.0.11 PEER_IP=10.10.0.12 ./01-proxy-setup.sh
#   sudo ROLE=BACKUP  PRIORITY=100 MY_IP=10.10.0.12 PEER_IP=10.10.0.11 ./01-proxy-setup.sh

set -euo pipefail
source ./vars.sh

: "${ROLE:?Définir ROLE=MASTER ou BACKUP}"
: "${PRIORITY:?Définir PRIORITY :150 pour MASTER, 100 pour BACKUP}"
: "${MY_IP:?Définir MY_IP :adresse IP reelle de ce noeud}"
: "${PEER_IP:?Définir PEER_IP :adresse IP reelle de l autre proxy}"

echo "== [] Paquets =="
apt update
apt install -y nginx keepalived certbot python3-certbot-dns-cloudflare ufw fail2ban

echo "== [] Autoriser le bind non-local (VIP) =="
if ! grep -q "^net.ipv4.ip_nonlocal_bind" /etc/sysctl.conf; then
    echo "net.ipv4.ip_nonlocal_bind = 1" >> /etc/sysctl.conf
fi
sysctl -p

echo "== [] Snippets nginx =="
mkdir -p /etc/nginx/snippets
cat > /etc/nginx/snippets/cloudflare-realip.conf << 'EOF'
set_real_ip_from 173.245.48.0/20;
set_real_ip_from 103.21.244.0/22;
set_real_ip_from 103.22.200.0/22;
set_real_ip_from 103.31.4.0/22;
set_real_ip_from 141.101.64.0/18;
set_real_ip_from 108.162.192.0/18;
set_real_ip_from 190.93.240.0/20;
set_real_ip_from 188.114.96.0/20;
set_real_ip_from 197.234.240.0/22;
set_real_ip_from 198.41.128.0/17;
set_real_ip_from 162.158.0.0/15;
set_real_ip_from 104.16.0.0/13;
set_real_ip_from 104.24.0.0/14;
set_real_ip_from 172.64.0.0/13;
set_real_ip_from 131.0.72.0/22;
real_ip_header CF-Connecting-IP;
EOF

cat > /etc/nginx/snippets/proxy-params.conf << 'EOF'
proxy_set_header Host $host;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_set_header CF-Connecting-IP $http_cf_connecting_ip;
proxy_http_version 1.1;
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection "upgrade";
proxy_connect_timeout 60s;
proxy_send_timeout 60s;
proxy_read_timeout 60s;
EOF

cat > /etc/nginx/snippets/ssl-params.conf << EOF
ssl_certificate     /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
ssl_protocols TLSv1.2 TLSv1.3;
ssl_ciphers HIGH:!aNULL:!MD5;
ssl_prefer_server_ciphers on;
ssl_session_cache shared:SSL:10m;
ssl_session_timeout 10m;
add_header Strict-Transport-Security "max-age=63072000" always;
EOF

echo "== [] nginx.conf =="
cat > /etc/nginx/nginx.conf << 'EOF'
user www-data;
worker_processes auto;
pid /run/nginx.pid;

events { worker_connections 1024; }

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    sendfile on;
    tcp_nopush on;
    keepalive_timeout 65;

    log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                     '$status $body_bytes_sent "$http_referer" '
                     '"$http_user_agent" cf_ip=$http_cf_connecting_ip';
    access_log /var/log/nginx/access.log main;
    error_log /var/log/nginx/error.log;

    gzip on;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml;

    include /etc/nginx/snippets/cloudflare-realip.conf;
    include /etc/nginx/conf.d/*.conf;
    include /etc/nginx/sites-enabled/*;
}
EOF
rm -f /etc/nginx/sites-enabled/default

echo "== [] keepalived =="
cat > /etc/keepalived/check_nginx.sh << 'EOF'
#!/bin/bash
systemctl is-active --quiet nginx || exit 1
curl -sf http://127.0.0.1/ -o /dev/null || exit 1
exit 0
EOF
chmod +x /etc/keepalived/check_nginx.sh

if [ -z "${KEEPALIVED_AUTH_PASS:-}" ]; then
    echo "!! Définis KEEPALIVED_AUTH_PASS (identique sur les deux nœuds) avant de relancer."
    exit 1
fi

cat > /etc/keepalived/keepalived.conf << EOF
vrrp_script chk_nginx {
    script "/etc/keepalived/check_nginx.sh"
    interval 2
    weight 20
    fall 3
    rise 2
}

vrrp_instance VI_1 {
    state ${ROLE}
    interface $(ip route show default | awk '/default/ {print $5; exit}')
    virtual_router_id 51
    priority ${PRIORITY}
    advert_int 1
    authentication {
        auth_type PASS
        auth_pass ${KEEPALIVED_AUTH_PASS}
    }
    virtual_ipaddress {
        ${VIP}/24
    }
    unicast_src_ip ${MY_IP}
    unicast_peer {
        ${PEER_IP}
    }
    track_script {
        chk_nginx
    }
}
EOF

echo "== [] UFW =="
ufw --force reset
ufw default deny incoming
ufw default allow outgoing

ufw allow 80/tcp
ufw allow 443/tcp

ufw allow from "$PEER_IP" to any proto vrrp
ufw allow from "$BASTION_IP" to any port 22 proto tcp
ufw --force enable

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

echo "== [] Démarrage des services =="
systemctl enable --now nginx
systemctl enable --now keepalived

echo "== [] hardening ssh"
cat > /etc/ssh/sshd_config << 'EOF'
Include /etc/ssh/sshd_config.d/*.conf
Port 25667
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
AllowUsers users
AllowTcpForwarding no
TCPKeepAlive no
AllowAgentForwarding no
#Subsystem sftp /usr/lib/openssh/sftp-server

EOF


echo ""
echo "Terminé. Vérifications à faire manuellement :"
echo "  - Certificat wildcard : certbot certonly --dns-cloudflare --dns-cloudflare-credentials /etc/letsencrypt/cloudflare.ini -d ${DOMAIN} -d '*.${DOMAIN}'"
echo "  - Déposer les sites-available/*.conf "
echo "  - ip a | grep ${VIP}   (doit apparaître seulement sur le nœud MASTER)"
