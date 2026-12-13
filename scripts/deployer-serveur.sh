#!/usr/bin/env bash
# Déploiement serveur de l'architecture remote-UI (API + Caddy).
#
# Ne touche PAS aux APK ni à app_versions.json : la diffusion des APK reste
# une décision explicite. Les bundles Flutter Web sont publiés séparément par
# scripts/publier-web.sh.
#
# Usage :
#   scripts/deployer-serveur.sh
#   scripts/deployer-serveur.sh --skip-caddy
#
# Prérequis : ssh/scp, accès root au serveur, curl.
set -euo pipefail

SERVER_HOST="${SERVER_HOST:-2.29.14.242}"
SERVER_USER="${SERVER_USER:-root}"
SSH_KEY="${SSH_KEY:-/home/ange-eudes/.ssh/raven_ia_ed25519}"
REMOTE_DIR="${REMOTE_DIR:-/srv/angevalencia}"
PUBLIC_HOST="${PUBLIC_HOST:-2-29-14-242.sslip.io}"
LOCAL_BACKEND="${LOCAL_BACKEND:-$(cd "$(dirname "$0")/../backend" && pwd)}"
LOCAL_ROOT="${LOCAL_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REMOTE_DIR/backups/remote-ui-$STAMP"
SYNC_CADDY=1

while [ $# -gt 0 ]; do
  case "$1" in
    --skip-caddy) SYNC_CADDY=0; shift ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "Option inconnue: $1" >&2; exit 1 ;;
  esac
done

BACKEND_FILES=(
  requirements.txt
  app/api/admin.py
  app/api/app_config.py
  app/api/auth.py
  app/api/catalog.py
  app/api/chat.py
  app/api/uploads.py
  app/bootstrap.py
  app/chat/__init__.py
  app/chat/robot.py
  app/config.py
  app/main.py
  app/models.py
  app/schemas.py
)

log() { printf '\033[0;32m[deploy]\033[0m %s\n' "$1"; }
err() { printf '\033[0;31m[deploy]\033[0m %s\n' "$1" >&2; exit 1; }
ssh_cmd() { ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=15 "$SERVER_USER@$SERVER_HOST" "$@"; }

for f in "${BACKEND_FILES[@]}"; do
  [ -f "$LOCAL_BACKEND/$f" ] || err "Fichier local manquant : $LOCAL_BACKEND/$f"
done

# 1. Sauvegarde de la configuration et de la base (copie SQLite cohérente).
log "Sauvegarde serveur -> $BACKUP"
ssh_cmd "set -e
  mkdir -p '$BACKUP/backend'
  [ -f '$REMOTE_DIR/Caddyfile' ] && cp -a '$REMOTE_DIR/Caddyfile' '$BACKUP/Caddyfile' || true
" || err "Sauvegarde serveur impossible"
for f in "${BACKEND_FILES[@]}"; do
  ssh_cmd "mkdir -p '$BACKUP/backend/$(dirname "$f")'"
  ssh_cmd "[ -f '$REMOTE_DIR/backend/$f' ] && cp -a '$REMOTE_DIR/backend/$f' '$BACKUP/backend/$f' || true"
done
ssh_cmd "python3 - <<'PY'
import os, sqlite3
src = '$REMOTE_DIR/angevalencia.db'
dst = '$BACKUP/angevalencia.db'
if os.path.exists(src):
    con = sqlite3.connect(src)
    out = sqlite3.connect(dst)
    con.backup(out)
    out.close()
    con.close()
    print('DB backup OK')
else:
    print('DB absente, pas de sauvegarde')
PY" || err "Sauvegarde de la base impossible"

# Les photos vivent sous MEDIA_STORAGE_DIR dans le conteneur API (par défaut
# /data/media), et pas nécessairement dans $REMOTE_DIR/media sur l'hôte.
# Lire le chemin réellement configuré, copier depuis le conteneur, puis vérifier
# le nombre de fichiers et écrire des sommes de contrôle dans le backup.
ssh_cmd "set -e
  MEDIA_DIR=\$(docker inspect angevalencia-api --format '{{range .Config.Env}}{{println .}}{{end}}' | sed -n 's/^MEDIA_STORAGE_DIR=//p' | tail -n 1)
  [ -n \"\$MEDIA_DIR\" ] || MEDIA_DIR=/data/media
  if docker exec angevalencia-api test -d \"\$MEDIA_DIR\"; then
    mkdir -p '$BACKUP/media'
    docker cp \"angevalencia-api:\$MEDIA_DIR/.\" '$BACKUP/media/'
    SRC_COUNT=\$(docker exec angevalencia-api find \"\$MEDIA_DIR\" -type f | wc -l)
    DST_COUNT=\$(find '$BACKUP/media' -type f | wc -l)
    [ \"\$SRC_COUNT\" = \"\$DST_COUNT\" ] || { echo 'Média backup incomplet' >&2; exit 1; }
    (cd '$BACKUP/media' && find . -type f -print0 | sort -z | xargs -0 -r sha256sum) > '$BACKUP/media.sha256'
    echo \"Médias sauvegardés : \$DST_COUNT fichiers depuis \$MEDIA_DIR\"
  else
    echo \"Dossier média absent : \$MEDIA_DIR\" >&2
    exit 1
  fi
  test -f '$BACKUP/media.sha256'  # un catalogue sans photo produit un fichier vide
" || err "Sauvegarde vérifiable des médias impossible"

# 2. Envoi des fichiers backend remote-UI.
log "Envoi des fichiers backend"
for f in "${BACKEND_FILES[@]}"; do
  ssh_cmd "mkdir -p '$REMOTE_DIR/backend/$(dirname "$f")'"
  scp -i "$SSH_KEY" -q "$LOCAL_BACKEND/$f" "$SERVER_USER@$SERVER_HOST:$REMOTE_DIR/backend/$f"
done

# Le conteneur actif n'est pas reconstruit par docker restart. Installer le
# décodeur HEIC/HEIF déclaré dans requirements avant le redémarrage, puis
# vérifier l'import dans le même environnement Python que l'API.
log "Installation du décodeur HEIC/HEIF dans l'API"
ssh_cmd "docker exec angevalencia-api python -m pip install --disable-pip-version-check 'pillow-heif>=1.0.0' >/dev/null && docker exec angevalencia-api python -c 'import pillow_heif; print(\"pillow-heif OK\")'" \
  || err "Installation/validation de pillow-heif impossible"

# 3. Caddyfile (route /web/* + en-têtes de sécurité).
if [ "$SYNC_CADDY" = "1" ]; then
  log "Envoi du Caddyfile"
  scp -i "$SSH_KEY" -q "$LOCAL_ROOT/deploy/Caddyfile" "$SERVER_USER@$SERVER_HOST:$REMOTE_DIR/Caddyfile"
fi

# 4. Redémarrage API (create_all crée la table handoff_codes).
log "Redémarrage de l'API"
ssh_cmd "docker restart angevalencia-api >/dev/null"

log "Attente de /health"
for _ in $(seq 1 120); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "https://$PUBLIC_HOST/health" || true)"
  [ "$code" = "200" ] && break
  sleep 2
done
[ "$code" = "200" ] || err "L'API n'est pas revenue saine (HTTP $code)"

# 5. Rechargement Caddy.
if [ "$SYNC_CADDY" = "1" ]; then
  log "Redémarrage de Caddy"
  ssh_cmd "docker restart angevalencia-caddy >/dev/null"
  sleep 3
fi

# 6. Vérifications.
log "Vérification /api/app-config"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "https://$PUBLIC_HOST/api/app-config" || true)"
[ "$code" = "200" ] || err "/api/app-config indisponible (HTTP $code)"
curl -fsS --max-time 15 "https://$PUBLIC_HOST/api/app-config" | python3 -c "
import json, sys
cfg = json.load(sys.stdin)
assert 'client' in cfg and 'admin' in cfg, cfg
print('config OK : client/admin présents')
"

log "Déploiement serveur terminé (sauvegarde : $BACKUP)"
log "Étape suivante : scripts/publier-web.sh --app both --activate"
