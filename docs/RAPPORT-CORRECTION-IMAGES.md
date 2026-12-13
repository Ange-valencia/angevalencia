# Rapport — correction des images produits

Date : 13 décembre 2026
Périmètre : upload des photos (Android/desktop), stockage serveur, affichage admin,
catalogue et fiche produit client.

## 1. Cause racine de l'échec sur téléphone Android

Le sélecteur natif de l'application admin renvoyait un **chemin de fichier nu**
(`/data/user/0/.../cache/...jpg`). Or `webview_flutter_android` convertit chaque
valeur reçue avec `Uri.parse(...)` avant de la transmettre à la WebView
(`WebChromeClientProxyApi.onShowFileChooser`). Un chemin sans scheme n'est pas
une URI lisible par la WebView : le fichier choisi n'arrivait jamais dans le
formulaire, sans message d'erreur explicite.

Deuxième verrou : la WebView était configurée avec
`setAllowFileAccess(false)` et `setAllowContentAccess(false)`. Même avec une URI
`file:///...` correcte, la WebView ne pouvait pas ouvrir le fichier local.

## 2. Correctifs appliqués

### Application admin (natif)

- `mobile_admin/lib/main.dart` : le sélecteur renvoie désormais
  `Uri.file(file.path).toString()` (URI `file:///...` complète). En cas d'échec,
  un message est affiché et l'erreur est journalisée.
- `mobile_admin/lib/core/remote_shell_io.dart` : l'accès aux fichiers locaux
  (`setAllowFileAccess` / `setAllowContentAccess`) est activé **uniquement**
  lorsque l'application configure un sélecteur de fichiers. Sans sélecteur,
  l'accès reste verrouillé.
- `mobile_admin/lib/screens/product_form_screen.dart` : une sélection annulée
  affiche « Aucune image sélectionnée » au lieu d'un silence.
- Version admin : `1.2.0+21` (versionCode 21).

### Backend

- `backend/app/api/uploads.py` :
  - l'image **source reçue est conservée telle quelle** dans
    `<id>/source.<ext>` avec son Content-Type d'origine ;
  - l'image optimisée JPEG reste servie par défaut (`<id>/optimized.jpg`) ;
  - écriture atomique (fichier temporaire puis `os.replace`) : une lecture
    concurrente ne voit jamais un fichier partiel ;
  - nouvelle variante `GET /api/media/{id}?variant=original` pour récupérer la
    source exacte.
- `backend/app/models.py` + `backend/app/bootstrap.py` : colonnes
  `original_mimetype`, `original_storage_path`, `original_data`, avec migration
  automatique au démarrage.
- `backend/app/api/admin.py` : un `PUT` produit qui omet `delivery_delay_text`
  ne provoque plus d'erreur 500 (valeur par défaut « 3 jours », comme à la
  création).
- `backend/scripts/_images_smoke_test.py` : couverture étendue (source exacte,
  variante `original`, 403 client, 404, régression PUT).
- `scripts/deployer-serveur.sh` : sauvegarde vérifiable des médias en plus de la
  base (copie depuis le conteneur, comparaison du nombre de fichiers, empreintes
  SHA-256) ; fonctionne aussi quand le catalogue ne contient aucune photo.

## 3. Vérifications

### Backend (local, jeu de tests isolé)

`27/27` contrôles OK, dont : JPG/PNG/WebP/HEIC, source conservée à l'identique,
Content-Type exact de la source, miniatures `thumb`/`card`, variante inconnue
400, GIF/texte/corrompu 415, dépassement de taille 413, upload client 403,
média absent 404, normalisation des URLs et catalogue.

### Serveur réel (après déploiement)

Quatre uploads réels via l'API admin :

| Média | Source | Content-Type source | Image servie | Source identique | Miniature |
|---|---|---|---|---|---|
| 1 | `source.jpeg` | `image/jpeg` | `image/jpeg` | oui | 200 |
| 2 | `source.png` | `image/png` | `image/jpeg` | oui | 200 |
| 3 | `source.webp` | `image/webp` | `image/jpeg` | oui | 200 |
| 4 | `source.heif` | `image/heif` | `image/jpeg` | oui | 200 |

- Fichiers présents sur disque (`optimized.jpg`, `source.*`, `w640.jpg`),
  lignes `media` cohérentes, aucune donnée binaire en base.
- Source et image optimisée toujours servies après redémarrage de l'API.
- Upload PNG via l'**interface admin réelle** (Playwright) : création d'un
  produit, envoi par la galerie, `POST /api/admin/products` 200, réouverture du
  produit, image principale et miniature 200. Données de test supprimées ensuite.

### Interface admin web

Publication `20261212-153641` (URL de release et URL permanente) : HTTP 200.
Test réel après publication : 3 images (médias 9, 10, 12), enregistrement 200,
association en base, fichiers sur disque, toujours valides après redémarrage.

### Interface client

Tests réels (Playwright, tactile) : miniature du catalogue, image principale de
la fiche, balayage de la galerie (médias 10 → 9 → 12), offres flash, promo,
recherche, aucune erreur HTTP. Vérification finale avec un vrai compte client :
accueil et fiche sans requête média cassée ni erreur.

### Nettoyage

Base revenue au niveau de référence : 1 produit, 0 média, 0 association
d'image, 3 utilisateurs. Le produit réel et les comptes existants sont
identiques champ par champ à la sauvegarde. Seules les tables de télémétrie
(`robot_audit_events`, `stock_metrics`) ont des lignes supplémentaires dues au
robot. Les médias de test renvoient 404 après redémarrage.

Sauvegarde de déploiement : `/srv/angevalencia/backups/remote-ui-20261213-223317`
(base + médias + empreintes).

## 4. Déploiement et APK

- API et Caddy redéployés, `/health` et `/api/app-config` à 200.
- Web admin : `20261212-153641` ; web client inchangé : `20261212-122204`.
- **APK admin** : `1.2.0+21` (versionCode 21, mode release, signé avec la clé de
  développement locale comme les builds précédents).
  - SHA-256 : `0bcf9c44f8dc2682dddd71d2cf86f6f91a960dcb15d9d0f5b9e5edef13536c15`
  - Taille : 59 120 372 octets.
- **APK client** : aucun rebuild nécessaire (voir ci-dessous).

### Pourquoi le rebuild de l'APK admin était indispensable

Le correctif se situe dans le **code natif** embarqué dans l'APK : la valeur
renvoyée par le sélecteur de fichiers et les réglages de la WebView
(`setAllowFileAccess` / `setAllowContentAccess`). Ces éléments ne peuvent pas
être modifiés par le bundle web publié sur le serveur. Sans nouvel APK, un
téléphone déjà équipé de l'ancienne version continuerait d'envoyer un chemin nu.

### Pourquoi l'APK client n'a pas été reconstruit

Le shell natif du client est inchangé et le client ne fait que **lire** les
images (aucun sélecteur de fichiers). Le backend et le web suffisent ; un
rebuild n'aurait apporté aucun correctif.

## 5. Limite de validation

L'émulateur Android disponible ne démarre pas dans cet environnement
(blocage QEMU2, aucun appareil `adb`). La preuve du correctif natif est donc
double : analyse statique du plugin (`Uri.parse` sur la valeur du sélecteur) et
présence des nouveaux libellés dans le `libapp.so` de l'APK produit. Une
confirmation sur un téléphone réel reste nécessaire à l'installation.

## 6. URLs de téléchargement

- Admin : https://2-29-14-242.sslip.io/AngeValencia-Admin-v1.2.0+21.apk
- Admin (alias) : https://2-29-14-242.sslip.io/AngeValencia-Admin.apk
- Client (inchangé) : https://2-29-14-242.sslip.io/AngeValencia-Client-v1.2.0+20.apk
- Client (alias) : https://2-29-14-242.sslip.io/AngeValencia-Client.apk
