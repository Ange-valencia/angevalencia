# Rapport de mise en service — Assistance Angevalencia (chat intelligent)

- **Date** : 2026-12-07
- **Serveur** : `2-29-14-242.sslip.io` (`/srv/angevalencia`, conteneurs `angevalencia-api` + `angevalencia-caddy`)
- **Commits déployés** : `16f0768` (chat complet) + `81c2fc3` (correctif migration `order_items.variant_id`)
- **Release web publiée** : `20261207-114417` (client + admin, activée)
- **APK** : non reconstruits (conformément à la demande) — voir §7.

---

## 1. Vérifications avant déploiement

### 1.1 Code enregistré et cohérent
- Arbre Git propre après commit `16f0768` (28 fichiers), puis `81c2fc3` pour le correctif de migration.
- Diff serveur → local des fichiers déployés (`main.py`, `models.py`, `bootstrap.py`, `api/uploads.py`) : uniquement les ajouts du chat, aucune divergence parasite. Les fichiers `app_config.py`, `config.py`, `schemas.py`, `auth.py` étaient déjà identiques (md5).
- Tests relancés avant déploiement : smoke backend du chat (dont vrai upload photo) OK, smoke handoff existant OK, suites Flutter complètes OK (27 tests client, 17 tests admin), builds web OK.
- **Correctif préalable au script de déploiement** : `scripts/deployer-serveur.sh` ne listait pas les nouveaux fichiers (`app/api/chat.py`, `app/chat/*`, `app/api/uploads.py`, `app/bootstrap.py`). Liste étendue avant exécution — sans cela, l'API déployée aurait échoué à démarrer.

### 1.2 Migrations et risques sur les données existantes
- Le déploiement du chat est **additif uniquement** : création de 3 tables (`conversations`, `chat_messages`, `chat_robot_config`) par `create_all`, seed idempotent de la configuration du robot. Aucun `ALTER TABLE` sur une table existante pour le chat.
- **Incident découvert pendant les vérifications (préexistant, sans lien avec le chat)** : comparaison systématique du schéma des modèles vs la base de production ⇒ **une seule colonne manquante** : `order_items.variant_id`. Conséquence en production avant correctif : toute lecture/création de ligne de commande échouait (HTTP 500 dès qu'une commande avec articles était lue — le robot de suivi de commande compris). La production ne contenait à ce jour aucune commande (0).
- **Correctif appliqué et redéployé** (commit `81c2fc3`) : migration additive idempotente dans `bootstrap.py` (`ALTER TABLE order_items ADD COLUMN variant_id INTEGER` si absente), redéploiement backend complet, colonne vérifiée présente en production après coup. Aucune donnée existante modifiée par cette migration (colonne nullable, table alors vide).

### 1.3 Sauvegarde vérifiable (avant toute opération)
Sauvegarde pré-déploiement créé sur le serveur : `/srv/angevalencia/backups/chat-predeploy-20261207-113957/`
- `angevalencia.db` : copie cohérente via l'API de backup SQLite ; `PRAGMA integrity_check` sur la copie = `ok`.
- `backend-app.tar.gz` (code backend complet), `Caddyfile`, `app_config.json`, `docker-compose.yml`.
- `DB_MANIFEST.json` : compteurs de la copie (users 3, products 1, orders 0, payments 0, notifications 0, media 0, stock_movements 0, categories 6, transport_companies 3).
- `SHA256SUMS.txt` vérifié par `sha256sum -c` sur chaque fichier : **tous OK** (ex. `angevalencia.db` = `8ab96fef45e4d61d6dd8b167a26c3307f55acd10748bb27f56e56bd10a84888d`). Manifeste rapatrié localement pour contrôle.
- Le script de déploiement a en outre créé ses propres sauvegardes : `backups/remote-ui-20261207-114021` (chat) et `backups/remote-ui-20261207-115211` (correctif migration), chacune avec copie de la base.

### 1.4 Configuration backend / variables d'environnement
Vérifié dans le conteneur `angevalencia-api` (valeurs sensibles non reproduites ici) :
- `DATABASE_URL` = SQLite `/data/angevalencia.db` ; `API_PREFIX=/api` ; `DEBUG=False`.
- `SECRET_KEY` défini (non par défaut), `ADMIN_PASSWORD`/`ADMIN_PHONE` définis, Brevo configuré (API key + expéditeur).
- Aucune variable nouvelle n'est requise par le chat (dépendances inchangées : stdlib + FastAPI/SQLAlchemy/Pillow déjà présents).

### 1.5 Non-régression commandes / paiements / stocks
- Revue du code du chat : **aucune écriture** sur `orders`, `order_items`, `payments`, `products`, variantes ou mouvements de stock ; aucun appel au moteur de stock. Le chat écrit uniquement `conversations`, `chat_messages`, `chat_robot_config`, `notifications`, `media` (photos), et lit catalogue/commandes/paiements.
- La seule refactorisation touchant l'existant est l'extraction de `store_uploaded_image()` dans `api/uploads.py` (comportement identique, endpoint admin inchangé).
- Après déploiements : compteurs inchangés (voir §4), endpoints existants en 200 (`/health`, `/api/app-config`, `/api/transport/cities`, `/api/catalog/categories`), `GET /api/admin/orders` = 200 après le correctif de migration.

---

## 2. Déploiement backend (réel)
Exécuté via `scripts/deployer-serveur.sh` (sauvegarde automatique, envoi des fichiers, redémarrage API, attente `/health`, redémarrage Caddy, contrôle `/api/app-config`) — **deux fois** : déploiement chat, puis redéploiement du correctif `variant_id`.
Résultat vérifié sur le serveur :
- Tables créées : `conversations` (14 colonnes), `chat_messages` (13 colonnes), `chat_robot_config` avec la ligne unique `(id=1, enabled=1, default_mode='robot')`.
- Démarrage propre dans les logs (`Application startup complete`, conteneur `healthy`), aucune erreur.
- Routes du chat actives : `401` sans jeton sur `/api/chat/conversations`, `/api/admin/chat/conversations`, `/api/admin/chat/stats` (et non 404).
- Intégrité de la base après déploiements : `integrity_check = ok`, aucune violation de clés étrangères.

## 3. Publication web et activation (réelle)
Exécuté via `scripts/publier-web.sh --app both --activate` :
- Builds Flutter Web client + admin de la release **`20261207-114417`**, uploadés sur le serveur, HTTP 200 vérifiés **avant** bascule de configuration.
- `/api/app-config` publique pointe désormais, pour client et admin, sur `https://2-29-14-242.sslip.io/web/{client,admin}/20261207-114417/`, `enabled=true`, `min_shell_version_code=9` (les APK actuels, build ≥ 18, sont éligibles), `fallback_to_native=true`.
- Présence des nouvelles rubriques confirmée dans les bundles publiés (`Assistance Angevalencia` dans le bundle client, `Centre de communication` dans le bundle admin).

Les applications existantes récupèrent cette configuration et affichent l'UI distante mise à jour (aucun nouvel APK nécessaire dans ce mode).

---

## 4. Données existantes après déploiement
Compteurs de production après déploiements (et après nettoyage du test réel, §5) :

| Table | Avant | Après |
|---|---|---|
| users | 3 (2 admins, 1 client) | 3 (inchangé) |
| products | 1 | 1 |
| orders / order_items / payments | 0 / 0 / 0 | 0 / 0 / 0 |
| notifications | 0 | 0 |
| media | 0 | 0 |
| stock_movements / product_variants | 0 / 0 | 0 / 0 |
| categories | 6 | 6 |
| conversations / chat_messages | — (tables créées) | 0 / 0 |

Aucune donnée réelle n'a été remplacée ni supprimée.

## 5. Test réel bout-en-bout (production, HTTPS public)
Méthode : deux comptes **clients de test jetables** créés pour le test (A/B), commande fixture appartenant à A, compte **admin réel existant** ; jetons de session courts (10 min) générés côté serveur pour ce test uniquement, puis détruits. Toutes les données de test ont été **supprimées après le test** et les compteurs vérifiés revenus à l'état initial (ci-dessus).

**27 vérifications, toutes réussies** :
- Client A : création de conversation (accueil du robot reçu) ; question prix → **prix réel du produit en production** (« Bijoux pour femme », 3 500 FCFA) répondu par le robot ; question sur **sa** commande fixture (`CMD-9901`) → vrai statut de suivi renvoyé ; **photo uploadée puis envoyée**, acquittement du robot + conversation signalée en attente d'humain ; lecture des réponses marquant « lu » ; **notification in-app** bien créée.
- Admin : conversation retrouvée par recherche dans le centre ; photo visible ; accusés « reçu » puis « lu » corrects ; **réponse personnelle** → reprise automatique de la main (mode humain) et message bien visible côté client ; actions robot `track_order` (suivi réel envoyé) et `transmit_info` (texte dicté transmis) fonctionnelles ; mode robot réactivé → réponse automatique avec le prix réel.
- **Mode assistance** : la réponse du robot n'apparaît pas côté client avant validation (compteur inchangé) ; brouillon présent côté admin ; après validation, le message devient visible côté client.
- **Arrêt du robot** : retour au mode humain ; question produit suivante du client → **aucune réponse** du robot (compteur inchangé).
- **Isolation entre clients** : le client B reçoit **404** en tentant de lire la conversation de A ; B interrogeant le code de commande de A → le robot répond ne pas retrouver cette commande parmi les siennes et ne divulgue aucun statut ; B demandant « suivi de ma commande » → le robot confirme n'en trouver aucune sur son compte (il ne voit que les siennes).

## 6. Ce qui fonctionne (état réel actuel)
- Backend chat déployé et sain : conversations écrites client⇄admin, photos, reçus envoyé/reçu/lu, notifications in-app, 3 modes (humain/robot/assistance), transfert vers l'humain, actions robot sur ordre admin, statistiques du centre, configuration globale du robot.
- Applications client et admin **existantes** : affichent la nouvelle UI via l'UI distante publiée et activée (release `20261207-114417`) — onglet « Assistance » côté client, tuile « Centre de communication » côté admin.
- Robot branché sur les vraies données de production (prix catalogue réel vérifié en test réel), sans invention.
- Correctif de migration `order_items.variant_id` déployé : le schéma de production est désormais complet par rapport aux modèles (0 colonne manquante d'après la comparaison avant correctif qui n'en signalait qu'une, ajoutée depuis et vérifiée par `PRAGMA table_info`).

## 7. Limites connues et problèmes restants
1. **APK non reconstruits (choix demandé)** : les applications déjà installées voient le chat via l'UI distante. En mode natif/fallback (UI distante coupée ou en échec), l'écran natif intégré ne sera visible qu'après la prochaine publication d'APK incluant ce code.
2. **Pas de push distant (type FCM)** — il n'en existe pas dans ce projet : les notifications sont in-app (polling existant) et les écrans de chat interrogent le serveur toutes les ~6 s quand ils sont ouverts. Côté admin, l'alerte « nouveau message » passe par le badge du dashboard et l'écran du Centre (interrogation quand il est ouvert), pas par une notification système dédiée.
3. **Le robot ne « lit » pas le contenu des photos** : il acquitte la réception et transfère à un humain (volontairement, pour ne rien inventer).
4. **Robot déterministe (règles), sans LLM externe** : il répond correctement aux intentions prévues (produits/prix/stock/tailles/couleurs, commandes du client, livraison, paiements, FAQ) et transfère à un humain hors de ces cas, plutôt que d'improviser.
5. **Incident préexistant corrigé au passage** : la colonne `order_items.variant_id` manquait en production depuis avant le chat ; elle est ajoutée. Les autres limitations ci-dessus sont des choix d'architecture documentés, pas des régressions.

## 8. Retour arrière (rollback) si nécessaire
- Sauvegardes : `/srv/angevalencia/backups/chat-predeploy-20261207-113957/` (base + code + manifestes SHA-256 vérifiés), `backups/remote-ui-20261207-114021/`, `backups/remote-ui-20261207-115211/`.
- UI web : `scripts/publier-web.sh --app both --disable` coupe immédiatement l'UI distante (retour au natif des APK) sans toucher aux données.
- Backend : restaurer les fichiers depuis `backend-app.tar.gz` de la sauvegarde pré-déploiement et la base `angevalencia.db` correspondante, puis redémarrer le conteneur. Les tables du chat étant additives, elles peuvent aussi rester en place sans effet si l'ancien code est restauré (l'ancien code les ignore).

---
*Rapport généré le 2026-12-07 à l'issue des vérifications et du test réel ci-dessus. Commits : `16f0768`, `81c2fc3`. Release web : `20261207-114417`.*
