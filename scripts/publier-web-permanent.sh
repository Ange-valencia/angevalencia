#!/usr/bin/env bash
# Publication des interfaces Flutter Web sur les adresses PERMANENTES :
#   https://angevalencia-client.<suffixe>/   (app client)
#   https://angevalencia-admin.<suffixe>/    (app admin)
#
# Bascule atomique de dist/sites/<app> : l'URL ne change jamais, même après
# une nouvelle version ou un redémarrage du serveur.
#
# Usage :
#   scripts/publier-web-permanent.sh --app both
#   scripts/publier-web-permanent.sh --app client --no-build
#
# Prérequis : flutter dans le PATH, accès SSH au serveur, curl.
set -euo pipefail

SERVER_HOST="${SERVER_HOST:-2.29.14.242}"
SERVER_USER="${SERVER_USER:-root}"
SSH_KEY="${SSH_KEY:-/home/ange-eudes/.ssh/raven_ia_ed25519}"
REMOTE_DIR="${REMOTE_DIR:-/srv/angevalencia}"
PUBLIC_SUFFIX="${PUBLIC_SUFFIX:-2-29-14-242.sslip.io}"
FLUTTER_BIN="${FLUTTER_BIN:-/home/ange-eudes/development/flutter/bin}"

APP="both"
BUILD=1

while [ $# -gt 0 ]; do
  case "$1" in
    --app) APP="${2:?}"; shift 2 ;;
    --no-build) BUILD=0; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) echo "Option inconnue: $1" >&2; exit 1 ;;
  esac
done

case "$APP" in client|admin|both) ;; *) echo "--app doit être client, admin ou both" >&2; exit 1 ;; esac

export PATH="$FLUTTER_BIN:$PATH"
log() { printf '\033[0;32m[web-permanent]\033[0m %s\n' "$1"; }
err() { printf '\033[0;31m[web-permanent]\033[0m %s\n' "$1" >&2; exit 1; }
ssh_cmd() { ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=15 "$SERVER_USER@$SERVER_HOST" "$@"; }

publish() {
  local app="$1" dir="$2" host="angevalencia-${1}.${PUBLIC_SUFFIX}"
  if [ "$BUILD" = "1" ]; then
    log "Build $app (base /)"
    ( cd "$dir" && flutter build web --release \
        --base-href / \
        --pwa-strategy=none \
        --no-web-resources-cdn )
  fi
  [ -f "$dir/build/web/index.html" ] || err "build web $app introuvable"
  log "Bascule atomique -> $REMOTE_DIR/dist/sites/$app"
  ssh_cmd "rm -rf '$REMOTE_DIR/dist/sites/$app.new' && mkdir -p '$REMOTE_DIR/dist/sites/$app.new'"
  tar -C "$dir/build/web" -czf - . | ssh_cmd "tar -xzf - -C '$REMOTE_DIR/dist/sites/$app.new'"
  ssh_cmd "set -e
    rm -rf '$REMOTE_DIR/dist/sites/$app.old'
    if [ -d '$REMOTE_DIR/dist/sites/$app' ]; then
      mv '$REMOTE_DIR/dist/sites/$app' '$REMOTE_DIR/dist/sites/$app.old'
    fi
    mv '$REMOTE_DIR/dist/sites/$app.new' '$REMOTE_DIR/dist/sites/$app'
    rm -rf '$REMOTE_DIR/dist/sites/$app.old'"
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "https://$host/" || true)"
  log "https://$host/ = HTTP $code"
  [ "$code" = "200" ] || err "Adresse permanente $app inaccessible"
}

if [ "$APP" = "client" ] || [ "$APP" = "both" ]; then
  publish client /home/ange-eudes/angevalencia/mobile
fi
if [ "$APP" = "admin" ] || [ "$APP" = "both" ]; then
  publish admin /home/ange-eudes/angevalencia/mobile_admin
fi

log "Publication permanente terminée"
