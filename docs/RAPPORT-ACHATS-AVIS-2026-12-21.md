# Rapport — « Mes achats », paiement en attente et avis clients vérifiés

**Date :** 21 décembre 2026  
**Dépôt :** `/home/ange-eudes/angevalencia` (branche `main`, base `fc96d6c`)  
**Statut :** modifications **non commitées** (aucune étape, aucun discard, aucun stash).  
**Périmètre :** backend FastAPI, client Flutter (`mobile/`), administration Flutter (`mobile_admin/`).

---

## 1. Résumé exécutif

| Élément | État |
|---|---|
| Sauvegarde vérifiable avant intervention | ✅ effectuée et checksums vérifiés |
| Historique « Mes achats » + 8 filtres + fiches détaillées | ✅ opérationnel |
| Zone distincte « En attente de paiement » | ✅ opérationnelle (commande réelle, panier non validé intact) |
| Avis réservés aux achats réellement payés **et** reçus | ✅ appliqué côté serveur |
| Rappel d’avis à J+5, unique, optionnel et ignorable | ✅ opérationnel |
| Administration « Avis clients » (stats, filtres, modération motivée) | ✅ opérationnelle |
| Migration SQLite rétrocompatible + données préservées | ✅ appliquée, `integrity_check = ok` |
| Mécanismes de paiement | **inchangés** |
| Trading Robot | **non touché** |
| APK / déploiement / base de production | **non modifiés** |

---

## 2. Sauvegarde préalable (vérifiable)

Dossier : `/home/ange-eudes/backup-angevalencia-achats-avis-20261221T132108Z/`

Contenu :
- `projet-source.tar.gz` — source complète avant modification ;
- `angevalencia.db` — copie de la base `backend/angevalencia.db` ;
- `modifications-locales.patch` — modifications préexistantes non commitées (`backend/app/api/reviews.py`, `backend/app/models.py`), **préservées et étendues** ;
- `modifications-indexees.patch` — diff indexé ;
- `git-status.txt`, `commit.txt` ;
- `SHA256SUMS.txt` — **tous les checksums vérifiés** ;
- base de sauvegarde : `integrity_check = ok`, 39 tables, mêmes effectifs qu’avant intervention.

Un fichier `angevalencia.db` racine (0 octet) avait été accidentellement peuplé lors d’un import ; il a été **restauré à son état initial (0 octet)** depuis la sauvegarde. La base active utilisée reste `backend/angevalencia.db`.

---

## 3. Fichiers modifiés

### Backend (16 fichiers modifiés / 2 ajoutés)

| Fichier | Rôle |
|---|---|
| `backend/app/api/reviews.py` | endpoints avis, éligibilité, tri, résumé, modération, stats admin |
| `backend/app/api/orders.py` | filtres additifs d’historique + annulation sûre des commandes impayées |
| `backend/app/api/notifications.py` | création paresseuse du rappel J+5 + endpoint de rafraîchissement idempotent |
| `backend/app/api/catalog.py` | moyenne, nombre et répartition publiés dans le catalogue (avis masqués exclus) |
| `backend/app/bootstrap.py` | migration SQLite additive et rétrocompatible |
| `backend/app/models.py` | `Notification.product_id` (colonne avis préexistante conservée) |
| `backend/app/schemas.py` | schémas avis/éligibilité/modération, `rating_distribution`, `NotificationOut.product_id` |
| `backend/app/review_reminders.py` | **nouveau** — générateur de rappel unique à J+5 après réception confirmée |
| `backend/scripts/_achats_avis_smoke_test.py` | **nouveau** — 41 contrôles fonctionnels sur base SQLite isolée |

Diff backend : `+436 / −113` environ (dont les modifications locales préexistantes intégrées).

### Client Flutter `mobile/` (7 fichiers modifiés / 6 ajoutés)

| Fichier | Rôle |
|---|---|
| `mobile/lib/models.dart` | `ReviewSummary`, `ReviewEligibility`, `ProductReview`, `AppNotification.productId/isReviewReminder`, champs notation produit |
| `mobile/lib/screens/orders_screen.dart` | « Mes achats », vue « En attente de paiement », 8 filtres, fiches, annulation |
| `mobile/lib/screens/order_detail_screen.dart` | fiche détaillée + reprise de paiement + CTA avis éligible |
| `mobile/lib/screens/account_screen.dart` | raccourcis « Mes achats » / « En attente de paiement » |
| `mobile/lib/screens/cart_screen.dart` | raccourci vers la zone « En attente de paiement » |
| `mobile/lib/screens/notifications_screen.dart` | ouverture produit depuis un rappel d’avis, icône dédiée |
| `mobile/lib/screens/product_detail_screen.dart` | section avis, moyenne, répartition, tri, badge « Achat vérifié » |
| `mobile/lib/core/order_filters.dart` | **nouveau** — 8 filtres et détection « en attente » |
| `mobile/lib/widgets/rating_stars.dart` | **nouveau** — étoiles (saisie + moyenne) et badge vérifié |
| `mobile/test/order_filters_test.dart` | **nouveau** — 6 tests |
| `mobile/test/reviews_test.dart` | **nouveau** — 7 tests |
| `mobile/test/review_notification_test.dart` | **nouveau** — 4 tests |
| `mobile/test/responsive_achats_avis_test.dart` | **nouveau** — 6 tests (3 formats × 2 écrans) |

Diff `mobile/lib` : `+970 / −106` environ.

### Administration Flutter `mobile_admin/` (2 fichiers modifiés / 2 ajoutés)

| Fichier | Rôle |
|---|---|
| `mobile_admin/lib/models.dart` | `Review`, `ReviewStats`, `ReviewBoard`, libellés de notes |
| `mobile_admin/lib/screens/dashboard_screen.dart` | tuile « Avis clients » |
| `mobile_admin/lib/screens/reviews_screen.dart` | **nouveau** — liste, produit, note, commentaire, achat vérifié, masquage avec motif, compteurs, moyennes, filtres, stats par produit |
| `mobile_admin/test/reviews_test.dart` | **nouveau** — 8 tests dont 3 formats d’écran |

Diff `mobile_admin/lib` : `+129 / 0` environ.

---

## 4. Migration de base de données (rétrocompatible)

Appliquée à `backend/angevalencia.db` via `bootstrap.py`. Toutes les opérations sont **additives** (`ALTER TABLE ... ADD COLUMN`, chacune protégée par une inspection de schéma) :

```text
reviews.public_name         VARCHAR(80)
reviews.verified_purchase   BOOLEAN NOT NULL DEFAULT TRUE
reviews.is_hidden           BOOLEAN NOT NULL DEFAULT FALSE
reviews.hidden_reason       TEXT
notifications.product_id    INTEGER REFERENCES products(id)
```

Rétrocompatibilité :
- colonnes ajoutées avec valeurs par défaut, aucune suppression ni réécriture ;
- `public_name` est backfillé depuis le prénom de l’utilisateur pour les avis préexistants ;
- exceptions `OperationalError` absorbées si une table est absente sur une installation très ancienne ;
- aucune commande, ligne de commande, produit ou notification existante supprimée.

**Vérification après migration :**

```text
integrity_check : ok
tables : 39
users 6 | orders 1 | order_items 1 | products 21 | reviews 0 | notifications 3
reviews      : id, product_id, user_id, rating, comment, created_at, updated_at,
               public_name, verified_purchase, is_hidden, hidden_reason
notifications: id, user_id, order_id, type, title, body, is_read, created_at,
               updated_at, product_id
```

---

## 5. Les 12 cas fonctionnels — vérifiés

| # | Cas exigé | Contrôle réel | Résultat |
|---|---|---|---|
| 1 | Plusieurs commandes par client, séparation payée / en attente | `client avec plusieurs commandes`, `filtre pending_only` | ✅ |
| 2 | Historique complet + 8 rubriques de filtrage | `historique: toutes`, `filtre en attente`, `payée`, `annulées` + `order_filters_test.dart` (8 libellés exacts) | ✅ |
| 3 | Fiche détaillée (date, quantité, prix, transporteur) | `historique: fiche détaillée`, `transporteur et statut`, test client dédié | ✅ |
| 4 | Zone « En attente de paiement » distincte sans créer de faux paiement | `un code de transaction saisi ne prouve pas le paiement`, `commande créée mais non payée est en attente` | ✅ |
| 5 | Avis seulement après achat payé **et** reçu | `refus avis sur commande en attente`, `achat vérifié éligible`, `client sans achat vérifié non éligible` | ✅ |
| 6 | Aucun avis faux / doublon | `refus faux avis`, `doublon empêché (un avis par client/produit)`, upsert | ✅ |
| 7 | Étoiles 1→5, commentaire optionnel | `publication avis avec commentaire`, `publication sans commentaire`, 5 libellés testés | ✅ |
| 8 | Identité publique sans données personnelles | `identité publique sans e-mail ni téléphone`, `coordonnées jamais exposées` (`public_name` filtré) | ✅ |
| 9 | Rappel à J+5 après réception confirmée | `notification après cinq jours`, `notification cible le produit` | ✅ |
| 10 | Rappel unique, optionnel, ignorable | `pas de notification répétitive`, `notification ignorable (marquée lue)` | ✅ |
| 11 | Administration : liste, produit, note, commentaire, vérifié, masquage **avec motif**, compteurs, moyennes, filtres | 8 contrôles backend + 8 tests admin (`masquage sans motif refusé`, `avis négatif conservé`, stats/filtres) | ✅ |
| 12 | Annulation sûre des seules commandes impayées, historique préservé | `commande payée non annulable` (409), `commande en attente annulable`, `historique préservé`, `filtre annulées` | ✅ |

**Règles de sécurité appliquées :**
- éligibilité = `Payment.status == "success"` **ET** `Order.paid_at` **ET** réception confirmée (`status ∈ {recuperee, retiree}` ou événement de suivi `retiree`) ;
- un avis masqué ne peut **pas** être republié par le client (pas de contournement de modération) ;
- un avis négatif n’est jamais supprimé : il est conservé et seulement masqué avec motif ;
- l’annulation n’écrit ni `Payment.status`, ni `paid_at` ; elle passe par `stock_engine.cancel_order`.

---

## 6. Vérification smartphone / tablette / ordinateur

Deux suites dédiées exécutent les nouveaux écrans aux trois formats :

| Format | Taille logique | Client | Administration |
|---|---|---|---|
| Smartphone | 360 × 780 | ✅ Mes achats + avis | ✅ Avis clients |
| Tablette | 820 × 1180 | ✅ Mes achats + avis | ✅ Avis clients |
| Ordinateur | 1440 × 900 | ✅ Mes achats + avis | ✅ Avis clients |

Chaque cas vérifie : rendu des libellés clés, présence des étoiles/badge, absence de `RenderFlex overflow` et `tester.takeException() == null`.

**Deux vrais défauts de mise en page ont été trouvés puis corrigés au cours de cette vérification :**
1. code de commande + badge « En attente de paiement » débordaient de 137 px sur smartphone → `Flexible` + ellipsis sur le code, badge sur 2 lignes maximum ;
2. ligne identité du client (`Alice` + « Achat vérifié » + date) débordait de 112 px dans l’admin → `Wrap` avec `spaceBetween`.

---

## 7. Tests et résultats finaux

```text
# Backend — base SQLite isolée
cd backend && .venv/bin/python scripts/_achats_avis_smoke_test.py
→ 41 contrôles réussis.

# Client Flutter — nouvelle suite (17 tests)
cd mobile && /home/ange-eudes/development/flutter/bin/flutter test --no-pub \
  test/order_filters_test.dart test/reviews_test.dart \
  test/review_notification_test.dart
→ All tests passed!

# Client Flutter — suite complète
cd mobile && /home/ange-eudes/development/flutter/bin/flutter test --no-pub
→ 53 passent, 1 échec PRÉEXISTANT (voir §8).

# Client Flutter — analyse
cd mobile && /home/ange-eudes/development/flutter/bin/flutter analyze --no-pub
→ 0 erreur (20 infos/warnings, majoritairement prefer_const_constructors préexistants).

# Administration Flutter — suite complète
cd mobile_admin && /home/ange-eudes/development/flutter/bin/flutter test --no-pub
→ 34 tests, All tests passed!

# Administration Flutter — analyse
cd mobile_admin && /home/ange-eudes/development/flutter/bin/flutter analyze --no-pub
→ 0 erreur (11 infos/warnings préexistants).
```

> **SDK de test :** utiliser `/home/ange-eudes/development/flutter/bin/flutter` (3.47.1), conforme à `mobile/.dart_tool/package_config.json`.  
> Le SDK `/home/ange-eudes/flutter_sdk/flutter/bin/flutter` (3.50.1) provoque une erreur de compilation dans `semantics.dart` (`SemanticsRole.slider` non couvert) : il ne doit **pas** être utilisé pour les tests.

---

## 8. Limites et points connus

1. **Échec préexistant non lié :** `mobile/test/auth_layout_test.dart:74` cherche `disponibles en Côte d’Ivoire` (apostrophe typographique `’`) alors que `mobile/lib/screens/auth_screen.dart:301` contient `Côte d\'Ivoire` (apostrophe droite). Les deux fichiers sont **identiques à HEAD** ; aucune modification n’a été faite pour masquer ce défaut.
2. **Paiement non modifié :** la confirmation officielle reste exclusivement `POST /api/admin/payments/{payment_id}/confirm` (`Payment.status = "success"` + `Order.paid_at`). Le client ne peut pas autocertifier un paiement.
3. **Panier :** reste local/en mémoire et non validé ; seule la commande serveur avec `tracking_status = "attente_paiement"` alimente la zone d’attente.
4. **Rappel :** généré paresseusement lors de `GET /api/notifications` (et via `POST /api/notifications/review-reminders`), une seule fois par `(order_id, product_id)`, 5 jours après la réception confirmée. Le client peut le fermer avec `POST /api/notifications/{id}/read` sans être obligé de noter.
5. **Administration à distance :** si `admin.remote_ui.enabled` est activé, l’UI native est court-circuitée ; la valeur par défaut est `False` et la source de l’UI distante n’est pas dans ce dépôt.
6. **Aucun APK reconstruit**, aucun déploiement effectué, aucune base de production modifiée. Seule la base locale `backend/angevalencia.db` a reçu la migration additive.
7. **Toutes les modifications restent non commitées** ; aucune étape de git n’a été altérée et les modifications locales préexistantes ont été conservées.

---

## 9. Fichiers de cette livraison

Le présent rapport est exportable tel quel :

```text
/home/ange-eudes/angevalencia/docs/RAPPORT-ACHATS-AVIS-2026-12-21.md
```

Sauvegarde restaurable :

```text
/home/ange-eudes/backup-angevalencia-achats-avis-20261221T132108Z/SHA256SUMS.txt
```
