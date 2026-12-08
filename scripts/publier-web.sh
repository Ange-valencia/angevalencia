#!/usr/bin/env bash
# Publication des interfaces Flutter Web (Client / Admin) sur le serveur.
#
# Aucun APK n'est reconstruit : on publie un bundle versionné sous
# /web/<app>/<release>/ puis on bascule /api/app-config vers cette version.
#
# Usage :
#   scripts/publier-web.sh --app both --activate
#   scripts/publier-web.sh --app client --release 2026-11-07-a
#   scripts/publier-web.sh --app admin --disable
#
# Prérequis : flutter dans le PATH, accès SSH au serveur, curl.
set -euo pipefail

SERVER_HOST="${SERVER_HOST:-2.29.14.242}"
SERVER_USER="${SERVER_USER:-root}"
SSH_KEY="${SSH_KEY:-/home/ange-eudes/.ssh/raven_ia_ed25519}"
REMOTE_DIR="${REMOTE_DIR:-/srv/angevalencia}"
PUBLIC_HOST="${PUBLIC_HOST:-2-29-14-242.sslip.io}"
FLUTTER_BIN="${FLUTTER_BIN:-/home/ange-eudes/development/flutter/bin}"
KEEP_RELEASES="${KEEP_RELEASES:-5}"

APP="both"
RELEASE=""
MODE="keep"

while [ $# -gt 0 ]; do
  case "$1" in
    --app) APP="${2:?}"; shift 2 ;;
    --release) RELEASE="${2:?}"; shift 2 ;;
    --activate) MODE="on"; shift ;;
    --disable) MODE="off"; shift ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) echo "Option inconnue: $1" >&2; exit 1 ;;
  esac
done

case "$APP" in client|admin|both) ;; *) echo "--app doit être client, admin ou both" >&2; exit 1 ;; esac

RELEASE="${RELEASE:-$(date +%Y%m%d-%H%M%S)}"
case "$RELEASE" in
  *[!A-Za-z0-9._-]*) echo "Release invalide: $RELEASE" >&2; exit 1 ;;
esac
export PATH="$FLUTTER_BIN:$PATH"

log() { printf '\033[0;32m[web]\033[0m %s\n' "$1"; }
err() { printf '\033[0;31m[web]\033[0m %s\n' "$1" >&2; exit 1; }

ssh_cmd() { ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=15 "$SERVER_USER@$SERVER_HOST" "$@"; }

build_app() {
  local app="$1" dir="$2"
  local base="/web/${app}/${RELEASE}/"
  log "Build Flutter Web $app (base=$base)"
  ( cd "$dir" && flutter build web --release \
      --base-href "$base" \
      --pwa-strategy=none \
      --no-web-resources-cdn )
  [ -f "$dir/build/web/index.html" ] || err "build web $app introuvable"
}

upload_app() {
  local app="$1" dir="$2"
  local dest="$REMOTE_DIR/dist/web/${app}/${RELEASE}"
  log "Upload $app -> $dest"
  ssh_cmd "mkdir -p '$dest'"
  tar -C "$dir/build/web" -czf - . | ssh_cmd "tar -xzf - -C '$dest'"
}

update_config() {
  local payload="$1"
  log "Mise à jour atomique de app_config.json"
  printf '%s' "$payload" | ssh_cmd "cat > '$REMOTE_DIR/.app_config.json.tmp'"
  ssh_cmd "python3 - <<'PY'
import json, os
src = '$REMOTE_DIR/.app_config.json.tmp'
dst = '$REMOTE_DIR/app_config.json'
with open(src, 'r', encoding='utf-8') as fh:
    new = json.load(fh)
try:
    with open(dst, 'r', encoding='utf-8') as fh:
        old = json.load(fh)
    if isinstance(old, dict):
        for key, value in old.items():
            new.setdefault(key, value)
except Exception:
    pass
with open(src, 'w', encoding='utf-8') as fh:
    json.dump(new, fh, ensure_ascii=False, indent=2)
os.replace(src, dst)
PY"
}

prune_app() {
  local app="$1"
  ssh_cmd "python3 - <<PY
import os, shutil
root = '$REMOTE_DIR/dist/web/$app'
keep = $KEEP_RELEASES
if os.path.isdir(root):
    entries = sorted(
        (e for e in os.listdir(root) if os.path.isdir(os.path.join(root, e))),
        reverse=True,
    )
    for name in entries[keep:]:
        if name == '$RELEASE':
            continue
        shutil.rmtree(os.path.join(root, name), ignore_errors=True)
PY"
}

merge_config_json() {
  # Construit la config locale à partir de la config distante actuelle,
  # puis renvoie le JSON à publier. $1 = app, $2 = état enabled.
  local app="$1" enabled="$2"
  local current
  current="$(curl -fsS --max-time 15 "https://${PUBLIC_HOST}/api/app-config" 2>/dev/null || echo '{}')"
  python3 - "$app" "$enabled" "$RELEASE" "$PUBLIC_HOST" "$current" <<'PY'
import json, sys

app, mode, release, host, current = sys.argv[1:6]
apps = ["client", "admin"] if app == "both" else [app]
try:
    cfg = json.loads(current)
except Exception:
    cfg = {}
if not isinstance(cfg, dict):
    cfg = {}
cfg.setdefault("version", 1)

for name in apps:
    remote = cfg.setdefault(name, {}).setdefault("remote_ui", {})
    # En mode "off" on ne touche pas à l'URL : l'arrêt d'urgence ne dépend
    # pas d'un bundle présent ou d'un build réussi.
    if mode != "off":
        remote["url"] = f"https://{host}/web/{name}/{release}/"
        remote["version"] = release
    remote.setdefault("min_shell_version_code", 9)
    remote.setdefault("fallback_to_native", True)
    if mode == "on":
        remote["enabled"] = True
    elif mode == "off":
        remote["enabled"] = False

print(json.dumps(cfg, ensure_ascii=False))
PY
}

verify() {
  local app="$1"
  local code
  code="$(curl -fsS -o /dev/null -w '%{http_code}' --max-time 20 "https://${PUBLIC_HOST}/web/${app}/${RELEASE}/" || true)"
  log "HTTP /web/${app}/${RELEASE}/ = ${code}"
  [ "$code" = "200" ] || err "Le bundle $app n'est pas accessible"
}

# Arrêt d'urgence : ne dépend d'aucun build ni upload. Si le code ne compile
# plus, l'UI distante peut être désactivée immédiatement (retour natif).
if [ "$MODE" = "off" ]; then
  CONFIG_JSON="$(merge_config_json "$APP" "off")"
  update_config "$CONFIG_JSON"
  log "UI web désactivée pour : $APP (retour natif immédiat)"
  log "Config active : https://${PUBLIC_HOST}/api/app-config"
  exit 0
fi

if [ "$APP" = "client" ] || [ "$APP" = "both" ]; then
  build_app client /home/ange-eudes/angevalencia/mobile
fi
if [ "$APP" = "admin" ] || [ "$APP" = "both" ]; then
  build_app admin /home/ange-eudes/angevalencia/mobile_admin
fi

if [ "$APP" = "client" ] || [ "$APP" = "both" ]; then
  upload_app client /home/ange-eudes/angevalencia/mobile
fi
if [ "$APP" = "admin" ] || [ "$APP" = "both" ]; then
  upload_app admin /home/ange-eudes/angevalencia/mobile_admin
fi

# Vérifier l'accessibilité AVANT de basculer la config : une erreur de build
# ou d'upload ne doit jamais exposer une URL cassée aux clients.
if [ "$APP" = "client" ] || [ "$APP" = "both" ]; then
  verify client
  prune_app client
fi
if [ "$APP" = "admin" ] || [ "$APP" = "both" ]; then
  verify admin
  prune_app admin
fi

CONFIG_JSON="$(merge_config_json "$APP" "$MODE")"
update_config "$CONFIG_JSON"

# Les adresses permanentes (dist/sites/<app>) suivent la même publication.
# PERMANENT_SITES=0 pour ne pas les republier.
if [ "${PERMANENT_SITES:-1}" = "1" ]; then
  "$(dirname "$0")/publier-web-permanent.sh" --app "$APP"
fi

log "Publication web terminée : release $RELEASE"
log "Config active : https://${PUBLIC_HOST}/api/app-config"
