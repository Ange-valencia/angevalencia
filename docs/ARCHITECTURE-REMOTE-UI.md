# Architecture durable — Shell natif + UI web distante

Date : 2026-11-07

## Objectif

Permettre de modifier les interfaces et les règles commerciales sans reconstruire
les APK, tout en conservant les fonctions Android natives et les applications
existantes (client et admin).

## Décision

**Application hybride : shell natif Flutter + interface Flutter Web hébergée sur
le serveur, chargée dans une WebView Android.**

Ce n'est ni une TWA (Trusted Web Activity), ni une WebView d'un site arbitraire :

- le shell natif reste maître de la sécurité (domaines autorisés, navigation) ;
- l'UI web est **le même code Flutter** que l'UI native, compilé pour le Web ;
- le serveur pilote l'activation, la version et l'URL de l'UI web ;
- si l'UI web est indisponible, le shell retombe sur l'UI native embarquée.

### Composants

```
APK (shell Flutter natif)
├── démarrage / splash
├── GET /api/app-config  ──────────────►  FastAPI (Hetzner)
├── POST /api/auth/handoff ────────────►  code usage unique (60 s)
├── WebView ── https://…/web/client/<release>/  (Flutter Web)
│     ├── même UI que le natif (catalogue, commandes, panier, compte…)
│     └── échange le code contre un JWT (localStorage WebView)
├── fonctions natives : retour Android, liens tel/WhatsApp, sélecteur de
│   fichiers, mise à jour APK, notifications push (évolution)
└── fallback : UI native embarquée si WebView/config indisponible
```

Le serveur sert :

| Endpoint / chemin            | Rôle                                        |
|------------------------------|---------------------------------------------|
| `GET /api/app-config`        | drapeaux, URL/version de l'UI web, min shell |
| `POST /api/auth/handoff`     | émet un code de transfert de session        |
| `POST /api/auth/handoff/exchange` | échange le code contre un JWT          |
| `GET /api/app-version`       | version APK et URL de téléchargement        |
| `/web/client/<release>/`     | bundle Flutter Web client                   |
| `/web/admin/<release>/`      | bundle Flutter Web admin                    |

## Ce qui nécessite encore un APK

| Élément | Rebuild APK ? |
|---|---|
| Écrans, navigation, textes, couleurs, formulaires | Non (web) |
| Règles métier, prix, catégories, délais, paiement | Non (API/config) |
| Activation/désactivation de l'UI web | Non (config) |
| Version de l'UI web (rollback inclus) | Non (config + bundles) |
| Nouveau plugin natif (FCM, biométrie, caméra avancée…) | Oui |
| Changement de permission Android / SDK / signature | Oui |
| Nouveau pont natif (fichiers, partage, deep links) | Oui |

## Compatibilité des fonctions actuelles

| Fonction | En WebView | Stratégie |
|---|---|---|
| Catalogue, commandes, panier, profil | Oui | API HTTP/JWT identique |
| Connexion OTP / admin | Oui | login dans la WebView ou handoff natif |
| Session persistante | Oui | localStorage WebView + handoff one-time |
| Bouton retour Android | Oui | pont JS `avCanGoBack` / `avGoBack` |
| Liens `tel:`, WhatsApp, `mailto:` | Oui | interceptés par le shell → app externe |
| Upload photo produit (admin) | Oui | sélecteur natif exposé à la WebView |
| Mise à jour APK | Natif uniquement | `AppUpdater` dans le shell |
| Notifications push FCM | Non (aujourd'hui) | notifications in-app/API conservées ; FCM restera natif |
| Géolocalisation | Désactivée | non nécessaire |
| Fonctionnement hors ligne | Limité | config en cache 7 j + fallback natif ; les données nécessitent le réseau (comportement inchangé) |
| Ouverture de fichiers locaux | Non | non utilisé dans l'UI web |

## Transfert de session (handoff)

1. Le shell possède déjà un JWT (SharedPreferences).
2. Avant de charger la WebView : `POST /api/auth/handoff` → code aléatoire
   (32 octets), stocké **haché** en base, TTL 60 s, usage unique.
3. Le code est ajouté au **fragment** d'URL (`#handoff=…`), jamais envoyé au
   serveur ni journalisé par Caddy.
4. L'UI web échange le code contre un JWT puis efface le fragment.
5. En cas d'échec, l'UI web affiche l'écran de connexion normal.

Le JWT natif et le JWT web restent indépendants : un fallback natif ne
déconnecte pas l'utilisateur.

## Sécurité

- HTTPS obligatoire ; hôtes autorisés en dur dans le shell
  (`angevalencia.duckdns.org`, `2-29-14-242.sslip.io`) ;
- aucune URL arbitraire chargée même si `/api/app-config` est compromis ;
- WebView : JS activé (requis par Flutter), contenu mixte interdit, accès
  fichiers/contenu désactivé, fenêtres multiples désactivées, géoloc désactivée ;
- navigation hors domaine bloquée ; schémas externes ouverts par l'OS ;
- handoff à usage unique, haché, expirant, non journalisé ;
- en-têtes HSTS, `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy`,
  `Permissions-Policy` ajoutés dans Caddy ;
- config distante en `Cache-Control: no-store` ;
- builds web sans CDN externe (`--no-web-resources-cdn`) et sans service worker
  (`--pwa-strategy=none`) pour éviter les interfaces figées.

### Points de vigilance restants

- Les JWT sont dans SharedPreferences / localStorage (pas de
  `flutter_secure_storage`). À durcir dans une itération dédiée, sans casser
  les sessions existantes.
- Les APK de release sont signés avec la clé de debug (dette existante).
  Changer de clé casserait les mises à jour : migrer vers un keystore de release
  avant toute diffusion élargie.
- CSP stricte non activée pour ne pas casser CanvasKit/skwasm ; à introduire
  après tests avec `Content-Security-Policy-Report-Only`.

## Résilience et performance

- délai de chargement de la WebView : 45 s puis écran d'erreur avec
  « Réessayer » et « Continuer en mode natif » ;
- handshake `window.avReady` pour éviter un écran blanc silencieux ;
- config distante mise en cache 7 jours : si le réseau tombe, la dernière UI
  connue reste utilisable ;
- rechargement automatique quand la version change (sans réinstaller l'APK) ;
- la WebView Flutter Web (CanvasKit/skwasm) est plus lourde qu'une UI native :
  surveiller la mémoire sur les Android d'entrée de gamme.

## Publication d'une nouvelle interface

```bash
# Build + upload + bascule de la config (aucun APK)
scripts/publier-web.sh --app both --activate

# Publier sans activer (répétition/staging)
scripts/publier-web.sh --app client --release test-1

# Désactiver l'UI web (retour immédiat au natif)
scripts/publier-web.sh --app client --disable
```

Le script :

1. compile `mobile` et/ou `mobile_admin` pour le Web avec
   `--base-href /web/<app>/<release>/` ;
2. envoie le bundle dans `/srv/angevalencia/dist/web/<app>/<release>/` ;
3. met à jour `/srv/angevalencia/app_config.json` de façon atomique ;
4. vérifie le HTTP 200 et conserve les 5 dernières releases (rollback).

### Rollback

- **UI** : relancer la publication d'une release précédente, ou remettre son URL
  dans `app_config.json` puis recharger l'app (reprise au prochain démarrage).
- **Fonctionnalité/natif** : `RemoteUiSettings.min_shell_version_code` permet de
  réserver l'UI web à un shell minimum. `enabled=false` force le natif.

## Migration réalisée

1. Backend : `/api/auth/handoff` + `/api/auth/handoff/exchange`, modèle
   `handoff_codes`, TTL configurable, nettoyage et anti-rejeu.
2. Client et Admin : consommation du handoff au démarrage, cache de config,
   rechargement de la WebView lors d'un changement de version.
3. Shell : durcissement WebView, schémas externes, handshake, timeouts.
4. Déploiement : `scripts/publier-web.sh`, `scripts/deployer-serveur.sh`,
   `deploy/Caddyfile`, en-têtes de sécurité, bundles versionnés.
5. Isolation native/Web : `app_updater` a une implémentation `_io` et un stub
   Web ; les plugins natifs (`open_filex`, `permission_handler`, `dart:io`) ne
   sont plus compilés dans les bundles Web.
6. Compatibilité Web JS **et** Wasm : les ponts Web utilisent
   `dart.library.js_interop` (et non plus `dart.library.html`).
7. Handoff client fiabilisé : le JWT natif est chargé avant la résolution de
   l'UI distante, sinon la WebView s'ouvrait déconnectée au premier lancement.
8. Publication sûre : le bundle est vérifié en HTTP **avant** la bascule de
   config ; `--disable` ne construit rien et coupe l'UI immédiatement ; la
   purge conserve toujours la release publiée.

## État déployé (2026-11-07)

| Composant | État |
|---|---|
| API `/api/app-config`, `/api/auth/handoff*` | déployée sur Hetzner, vérifiée |
| Table `handoff_codes` | créée automatiquement |
| Caddy `/web/*` + en-têtes de sécurité | actif |
| Bundles Web client/admin | release `2026-11-07-r1` publiée |
| Config distante | `enabled=true`, `min_shell_version_code=9` |
| APK shell `1.1.0+9` | buildés, téléchargeables, **rollout activé** |
| `app_versions.json` | `1.1.0` / code `9` depuis le 2026-11-07 |

URLs de test manuel des APK shell :

- Client : https://angevalencia.duckdns.org/AngeValencia-Client-v1.1.0.apk
- Admin : https://angevalencia.duckdns.org/AngeValencia-Admin-v1.1.0.apk

Le rollout est actif : les utilisateurs en `1.0.7+8` reçoivent l'invitation à
installer `1.1.0+9` (mise à jour non obligatoire, même signature que les
versions précédentes). Après installation, le shell 9 active l'UI web ; les
appareils encore en 8 continuent d'utiliser l'UI native embarquée.

### Vérifications exécutées

- smoke test backend : émission/échange client **et** admin, rejeu et code
  expiré refusés, `/api/app-config` en `no-store` ;
- production : handoff réel (émission → échange → rejeu refusé → code inconnu
  refusé), config et bundles servis en HTTP 200 ;
- `flutter analyze` + `flutter test` : OK sur les deux apps (20 tests client,
  10 tests admin) ;
- `flutter build web` client + admin : OK, `window.avReady` présent ;
- rendu réel vérifié en navigateur headless (Firefox/Playwright) : interface
  dessinée, pas d'écran blanc ;
- APK : `versionCode=9`, `versionName=1.1.0`, mêmes signatures de debug que
  les versions précédentes (mise à jour possible sans désinstallation).

### Exploitation

```bash
# Déployer/mettre à jour l'API remote-UI + Caddy (sauvegarde automatique)
scripts/deployer-serveur.sh

# Publier une nouvelle interface (aucun APK)
scripts/publier-web.sh --app both --activate --release 2026-11-08-r1

# Arrêt d'urgence : retour immédiat au natif, sans build ni upload
scripts/publier-web.sh --app both --disable
```

Sauvegardes serveur : `/srv/angevalencia/backups/remote-ui-<horodatage>/`
(Caddyfile, fichiers backend remplacés, copie cohérente de la base SQLite).

### Rollback

- **UI** : les 5 dernières releases restent sous
  `/srv/angevalencia/dist/web/<app>/` ; remettre l'URL d'une release précédente
  dans `/srv/angevalencia/app_config.json` (ou republier depuis le commit
  correspondant), puis laisser l'app recharger.
- **Urgence** : `scripts/publier-web.sh --app both --disable` (effet immédiat
  au prochain démarrage/reprise, sans APK).
- **Natif** : `min_shell_version_code` réserve l'UI web à un shell minimum ;
  `enabled=false` force le retour à l'UI native embarquée.

### Suivi du rollout

1. Rollout activé le 2026-11-07 : `app_versions.json` pointe vers
   `latest_version=1.1.0`, `version_code=9` et les APK `*-v1.1.0.apk`
   (sauvegarde : `/srv/angevalencia/backups/app_versions-20261107-041620.json`).
2. Valider sur appareil réel : login, handoff, retour Android, liens
   WhatsApp/tel, upload photo admin, mise à jour depuis `1.0.7+8`.
3. Optionnel : migrer la signature release vers un keystore dédié avant toute
   diffusion élargie (changer de clé casse les mises à jour).
