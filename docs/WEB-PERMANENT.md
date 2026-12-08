# Adresses web permanentes

Deux adresses stables ouvrent les applications web (aucune installation) :

- **Client** : https://angevalencia-client.2-29-14-242.sslip.io
- **Administration** : https://angevalencia-admin.2-29-14-242.sslip.io

## Fournisseur

`sslip.io` : DNS gratuit, sans compte ni abonnement. Le nom contient l'IP du
serveur (`2-29-14-242` = 2.29.14.242), résolu vers cette IP. Les adresses ne
changent pas au redémarrage ; elles ne changeraient que si l'IP publique du
serveur changeait (il faudrait alors adapter les noms et le Caddyfile).

## Fonctionnement

- Caddy (`/srv/angevalencia/Caddyfile`) sert chaque sous-domaine à la racine :
  - `dist/sites/client` pour l'app client ;
  - `dist/sites/admin` pour l'app admin.
- `/api/*`, `/media/*` et `/health` sont relayés vers l'API existante : les deux
  apps utilisent la même base de données que les applications Android.
- HTTPS automatique (Let's Encrypt) par Caddy, certificats conservés dans le
  volume Docker `caddy_data` (renouvellement automatique, conteneurs
  `restart: unless-stopped`).
- Les URL versionnées `.../web/<app>/<release>/` et les APK existants ne sont
  pas modifiés.

## Publication d'une nouvelle version

`scripts/publier-web.sh` republie aussi les adresses permanentes à la fin de
chaque publication (désactivable avec `PERMANENT_SITES=0`). Le script dédié :

```bash
scripts/publier-web-permanent.sh --app both
```

La bascule de `dist/sites/<app>` est atomique : l'ancienne version est servie
jusqu'à la fin de la copie, puis remplacée. L'URL, elle, ne change jamais.

## Sécurité

L'interface admin est un simple client : toutes les données et actions
passent par `/api/admin/*`, protégées par authentification JWT (aucun accès
anonyme). L'admin est aussi marquée `noindex, nofollow`.
