# Adresses DuckDNS (préparation)

Objectif : deux adresses stables et faciles à retenir, en plus des adresses
sslip.io déjà actives :

- https://angevalencia-client.duckdns.org
- https://angevalencia-admin.duckdns.org

Vérifié le 2026-12-08 : les deux noms ne résolvent pas (NXDOMAIN), donc libres
a priori. L'ancien `angevalencia.duckdns.org` ne répond plus.

## État

| Élément | État |
|---|---|
| Jeton DuckDNS | **en attente** (fourni par le propriétaire) |
| Synchronisation d'IP | installée : `angevalencia-duckdns.timer` (démarrage + toutes les 5 min) |
| Script | `/usr/local/bin/angevalencia-duckdns-sync` (source : `scripts/duckdns-sync.py`) |
| HTTPS | à activer quand les noms résoudront (blocs prêts dans `deploy/Caddyfile.duckdns-extra`) |

## Dépôt du jeton (jamais dans Git, jamais affiché)

Sur le serveur, en root :

```bash
install -d -m 700 /etc/angevalencia
install -m 600 /dev/null /etc/angevalencia/duckdns.token
# coller le jeton (une seule ligne), par exemple avec un éditeur :
nano /etc/angevalencia/duckdns.token
```

Le script lit ce fichier (chemin surchargeable par `DUCKDNS_TOKEN_FILE`) et
n'écrit jamais le jeton dans ses journaux. L'URL de mise à jour DuckDNS
contient le jeton : elle n'est jamais journalisée.

## Fonctionnement

- `angevalencia-duckdns.timer` lance la synchronisation 45 s après le
  démarrage puis toutes les 5 minutes (aucune action tant que le jeton est
  absent).
- Le script envoie une requête de mise à jour sans paramètre `ip` : DuckDNS
  enregistre l'IP source, c'est-à-dire l'IP publique du serveur
  (2.29.14.242 aujourd'hui).
- Il vérifie ensuite la résolution DNS des deux noms et compare à l'IP
  publique courante (`api.ipify.org`). Code retour 1 si un nom n'est pas
  synchronisé (visible dans le journal).

## Contrôle

```bash
systemctl status angevalencia-duckdns.timer
systemctl start angevalencia-duckdns.service
journalctl -u angevalencia-duckdns.service -n 20 --no-pager
```

## HTTPS une fois les noms créés

1. Vérifier : `getent hosts angevalencia-client.duckdns.org`
2. Ajouter les blocs de `deploy/Caddyfile.duckdns-extra` à
   `/srv/angevalencia/Caddyfile`.
3. `docker restart angevalencia-caddy` puis vérifier le certificat :
   `echo | openssl s_client -connect angevalencia-client.duckdns.org:443 -servername angevalencia-client.duckdns.org 2>/dev/null | openssl x509 -noout -subject -dates`

Caddy obtient et renouvelle les certificats Let's Encrypt automatiquement
(volume Docker `caddy_data` persistant).
