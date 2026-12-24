# Rapport final de publication — 23 décembre 2026

## Décision : **PUBLICATION ARRÊTÉE** (problème critique détecté)

Conformément à la consigne « *Si un problème critique existe, arrête la publication et explique-le* », **aucun déploiement n’a été effectué** : ni backend, ni web, ni APK, ni base de production, ni configuration distante.

---

## 1. Ce qui a été vérifié (sans modification de la production)

### 1.1 Fonctionnalités réellement opérationnelles sur le périmètre testé
Toutes les vérifications ont été faites avec le SDK approprié `/home/ange-eudes/development/flutter` (3.47.1 / Dart 3.13.1) ; l’erreur de framework `SemanticsRole.slider` du SDK 3.50.1 n’a plus été rencontrée.

| Domaine | Preuve réelle | Résultat |
|---|---|---|
| Achats / Historique / En attente | `backend/scripts/_achats_avis_smoke_test.py` (API FastAPI + SQLite isolée), `mobile/test/order_filters_test.dart`, `mobile/test/responsive_achats_avis_test.dart` | ✅ 8 filtres, fiche détaillée, séparation non payé/payé, annulation impayée seule, historique préservé |
| Avis réservés aux achats payés + reçus | smoke backend : refus 403 sur attente de paiement et achat non reçu ; éligibilité après confirmation officielle + réception ; 1 avis/client/produit | ✅ |
| Rappel J+5 facultatif, non répétitif | smoke backend : 1 notification à J+5, ciblée produit, appels répétés = toujours 1, marquée lue = ignorable | ✅ |
| Affichage avis/étoiles fiches produit | `mobile/test/reviews_test.dart` + écran produit (moyenne, répartition, tri, badge « Achat vérifié ») | ✅ |
| Administration « Avis clients » | `mobile_admin/test/reviews_test.dart` (8 tests) + smoke backend (modération avec motif obligatoire, avis négatif conservé, stats/filtres) | ✅ |
| Confidentialité | smoke backend : pas d’e-mail ni de téléphone dans `user_name` ; `_public_name` filtre `@` et ≥6 chiffres, repli « Client AngeValencia » | ✅ |
| Formats smartphone / tablette / ordinateur | tests dédiés client (6) et admin (3) : 360×780, 820×1180, 1440×900 | ✅ |

### 1.2 Résultats complets des suites
- **Backend** : `_achats_avis_smoke_test.py` **41/41 OK** ; `_chat_smoke_test.py`, `_handoff_smoke_test.py`, `_images_smoke_test.py`, `_sync_smoke_test.py` **OK** ; `_tracking_smoke_test.py` **échec** (script obsolète : attend l’ancien flux auto-confirmé `tracking_status="confirmee"` et `paid_at` non nul, alors que le dépôt local utilise `attente_paiement` + confirmation admin).
- **Client** (`/home/ange-eudes/development/flutter/bin/flutter test --no-pub`) : **53 réussis / 1 échec préexistant** (`auth_layout_test.dart:74`, apostrophe `’` vs `'`, inchangé depuis HEAD). `flutter analyze` : **0 erreur**.
- **Administration** (`/home/ange-eudes/development/flutter/bin/flutter test --no-pub`) : **34 réussis / 0 échec**. `flutter analyze` : **0 erreur**.
- **Sauvegarde locale** : `/home/ange-eudes/backup-angevalencia-achats-avis-20261221T132108Z/SHA256SUMS.txt` → `sha256sum -c` **tous OK** ; migration locale appliquée à `backend/angevalencia.db` (`integrity_check=ok`, 39 tables, données préservées).

### 1.3 Régression paiements / commandes
Aucune régression dans le périmètre testé : le code de transaction saisi ne valide jamais un paiement, `Payment.status` et `Order.paid_at` ne sont écrits que par la confirmation admin officielle, l’annulation client ne touche aucun paiement confirmé (409) et conserve l’historique.

---

## 2. Problème critique bloquant la publication

**Le backend de production n’est pas sur la même base de référence que le code testé.** Inspection en lecture seule de `root@2.29.14.242` (`/srv/angevalencia/backend`, `/srv/angevalencia/angevalencia.db`, `/api/app-config`, `/api/app-version`) :

| Élément | Code testé (dépôt local) | Production en ligne |
|---|---|---|
| Étapes de suivi (`app/tracking.py`) | `attente_paiement`, `payee`, `preparee`, `remise_transporteur`, `disponible_agence`, `retiree` | `confirmee`, `preparee`, `remise_livreur`, `en_livraison`, `arrivee_destination` |
| Création de commande (`app/api/orders.py`) | `tracking_status="attente_paiement"`, paiement `pending`, confirmation admin | `tracking_status="confirmee"` immédiat, notification « Commande confirmée » avec délai |
| Confirmation paiement produit | passe `order.status="payee"` + `set_tracking_status("payee")` | ne modifie **pas** le statut logistique |
| Paiement transport `POST /{id}/pay-shipping` | `410` (réglé à la compagnie au retrait) | collecte active `Payment(type="shipping")` |
| Schéma `reviews` / `notifications` | colonnes de modération, `verified_purchase`, `public_name`, `product_id` | **absentes** (migration non appliquée) |
| `/api/app-config` | `remote_ui.enabled = False` par défaut | **`remote_ui.enabled = True`** pour client et admin → les APK installés chargent les bundles web distants |
| `/api/app-version` | — | `latest_version = "0.0.0"` (mise à jour automatique volontairement désactivée) |
| Données production | — | `users 3`, `orders 0`, `order_items 0`, `products 1`, `reviews 0`, `notifications 15`, `integrity_check = ok` |

**Conséquence bloquante :**
1. Copier le backend testé en production **modifierait les mécanismes de paiement** (auto-confirmation → validation admin, paiement transport actif → 410) et **le vocabulaire de suivi des commandes**, ce qui viole explicitement « *Ne touche pas aux paiements existants* » et « *Ne modifie pas les commandes historiques* ».
2. Publier uniquement les APK / bundles web sans le backend laisserait les nouvelles fonctions **inopérantes en production** (`/api/reviews/products/{id}/summary`, `/api/admin/reviews`, `/api/orders/{id}/cancel` inexistants ; libellés de suivi incompatibles).
3. De plus, `remote_ui.enabled = True` en production signifie qu’un nouvel APK natif seul ne suffirait pas : les utilisateurs chargeraient l’ancien bundle web `20261216-015743`.

---

## 3. État des livrables / liens APK

**Aucun nouvel APK n’a été publié.** Versions en ligne avant cette tentative (inchangées, **pas** une mise à jour des fonctionnalités Achats/Avis) :

| Application | Version en ligne | Lien actuel (non mis à jour) |
|---|---|---|
| Client | `1.2.0+20` (16 déc.) | https://2-29-14-242.sslip.io/AngeValencia-Client.apk |
| Administration | `1.2.0+21` (16 déc.) | https://2-29-14-242.sslip.io/AngeValencia-Admin.apk |

Les bump de version `1.2.1+22` engagés avant la détection du blocage ont été **annulés** ; la compilation client lancée a été **interrompue** ; les `pubspec.yaml` sont revenus à leur état initial (`1.2.0+20`, `1.2.0+21`).

---

## 4. Préservation et périmètre non touché
- Données clients, commandes et produits de production : **aucune écriture** (inspection en lecture seule uniquement).
- Paiements existants, commandes historiques : **inchangés**.
- Projets `trading-robot-*` : **non touchés** (conteneurs laissés en l’état).
- Modifications locales préexistantes et non commitées : **conservées** (`git status` identique à avant la tentative, hors rapport ci-dessous).
- Serveur de production : **aucun fichier modifié, aucun conteneur redémarré, aucun déploiement**.

---

## 5. Décision requise pour débloquer la publication
Deux options s’offrent à vous, à choisir explicitement :

1. **Aligner la production sur le dépôt local** (déployer `tracking.py` 6 étapes + `orders.py` avec confirmation admin et `pay-shipping` en 410 + migration) : active exactement le code testé (41 contrôles + 87 tests Flutter), **mais modifie les mécanismes de paiement** — nécessite votre autorisation explicite séparée, avec sauvegarde préalable de `/srv/angevalencia/angevalencia.db` et du backend.
2. **Adapter les nouvelles fonctionnalités à la base de production** sans toucher aux paiements ni au suivi existant : migration additive + endpoints avis/rappel/modération/filtres/annulation adaptés au vocabulaire `confirmee`/`arrivee_destination`, puis publication web + APK. Nécessite une phase de validation dédiée sur un clone de la production avant mise en ligne.

Dans les deux cas : sauvegarde complète avant toute écriture, vérification `integrity_check` et comptes avant/après, publication atomique des bundles web + APK, puis contrôle HTTP de disponibilité.

---

## 6. Rapports associés
- `docs/RAPPORT-ACHATS-AVIS-2026-12-21.md` — détail complet des fonctionnalités, migration, 12 cas fonctionnels et tests.
- `docs/RAPPORT-PUBLICATION-2026-12-23.md` — présent rapport (arrêt de publication).
