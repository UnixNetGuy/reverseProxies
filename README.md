# 2. Reverse reverseproxy Haute Disponibilité

## 2.1 Architecture

```
                     VIP 10.10.0.10
                    /              \
          serverman1 (MASTER)    serverman2 (BACKUP)
          10.10.0.11              10.10.0.12
             nginx                  nginx
          keepalived              keepalived
```

- **nginx** : routage par `Host`, terminaison TLS, reverseproxy vers les backends internes.
- **keepalived (VRRP)** : bascule automatique de la VIP en cas de défaillance du nœud MASTER, basée sur un script de vérification de l'état réel de nginx .


## 2.2 Fichiers nginx clés

| Fichier | Rôle |
|---|---|
| `/etc/nginx/nginx.conf` | Config globale, logs, inclusion des snippets |
| `/etc/nginx/snippets/cloudflare-realip.conf` | Restaure l'IP client réelle depuis l'en-tête `CF-Connecting-IP` |
| `/etc/nginx/snippets/reverseproxy-params.conf` | En-têtes reverseproxy_pass standards, support WebSocket |
| `/etc/nginx/snippets/ssl-params.conf` | Paramètres TLS partagés |
| `/etc/nginx/sites-available/*.conf` | Un fichier par application, symlinké dans `sites-enabled/` |

**Règle de fonctionnement** : chaque nouvelle application = un nouveau fichier `sites-available/<app>.crp.com.conf`, déployé **identiquement sur serverman1 et serverman2**.



**copier la conf dans sites-enabled**

```bash
ln -s /etc/nginx/sites-available/nextcloud.devopsien.org.conf /etc/nginx/sites-enabled/
```

## 2.3 keepalived

`/etc/keepalived/keepalived.conf` (serverman1, MASTER — priorité 150) :
```
vrrp_script chk_nginx {
    script "/etc/keepalived/check_nginx.sh"
    interval 2
    weight 20
    fall 3
    rise 2
}

vrrp_instance VI_1 {
    state MASTER
    interface eth0
    virtual_router_id 51
    priority 150
    advert_int 1
    authentication {
        auth_type PASS
        auth_pass <secret_partagé>
    }
    virtual_ipaddress {
        10.10.0.10/24
    }
    track_script {
        chk_nginx
    }
}
```
serverman2 : identique, `state BACKUP`, `priority 100`.

---

script de vérification check_nginx.sh :

`check_nginx.sh` :
```bash
#!/bin/bash
systemctl is-active --quiet nginx || exit 1
curl -sf http://127.0.0.1/ -o /dev/null || exit 1
exit 0
```


## 2.4 troobleshooting — Split-brain VRRP

**Symptôme observé** : la VIP apparaissait simultanément sur serverman1 et serverman2 (`ip a` positif sur les deux nœuds).

**Cause** : le trafic VRRP (protocole IP 112, ni TCP ni UDP) était bloqué par UFW — chaque nœud ne recevait plus les annonces de l'autre et s'auto-promouvait MASTER indépendamment.

**Correctif appliqué** :
```bash
ufw allow from 10.10.0.11 to any proto vrrp   # sur serverman2
ufw allow from 10.10.0.12 to any proto vrrp   # sur serverman1
```


## 2.5 Certificats TLS

- Émission via **Let's Encrypt DNS-01** (plugin `certbot-dns-cloudflare`), certificat **wildcard** (`*.corp.com`) — pas de réémission par sous-domaine.
- Émis sur serverman1 et serverman2
- Renouvellement automatique via le timer systemd de certbot.

```bash
certbot certonly   --dns-cloudflare   --dns-cloudflare-credentials /etc/letsencrypt/cloudflare.ini   --dns-cloudflare-propagation-seconds 30   -d *.yourcorp.com   --agree-tos -m you@yourcorp.com   --non-interactive
nginx -t && systemctl reload nginx
```

## 2.6 Firewall (UFW) serverman1 / serverman2

| Règle | Source | Port | Notes |
|---|---|---|---|
| HTTPS/HTTP | `any' | 80, 443 | Trafic web réel |
| VRRP | IP du reverseproxy pair | proto vrrp | Keepalived |
| SSH | `10.10.0.5` (bastion01) | 22678 | Administration uniquement |


## 2.7 Test de bascule 

ce script va permettre de simuler une panne d'un des serveurs, afin d'observer la tolerance de panne.

```bash
watch -n1 curl -s -o /dev/null -w "%{http_code}\n" https://app.corp.com
# sur le MASTER :
systemctl stop keepalived
# confirmer bascule sur le BACKUP en 1-3s, sans interruption de service
systemctl start keepalived   # reprise du rôle MASTER (préemption par priorité)
```

Pour avoir une vue sur le processus d'election du master et backup server:

```bash
journalctl -u keepalived -n 50
```

Fichier de migration de confs nginx:

![alt text](<Screenshot from 2026-09-25 16-29-20.png>) 
![alt text](<Screenshot from 2026-09-25 16-29-34.png>) 
![alt text](<Screenshot from 2026-09-25 16-29-45.png>)