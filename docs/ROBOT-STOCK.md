# Robot intelligent de gestion de stock — AngeValencia

Robot autonome en arrière-plan intégré au backend FastAPI existant (aucune
deuxième application, aucune fonctionnalité existante remplacée). Il surveille,
gère, analyse et optimise les stocks en permanence. **L'administrateur conserve
le contrôle des achats et des dépenses.**

## Activation
Rubrique admin **« ROBOT INTELLIGENT DE STOCK »** (`mobile_admin`, écran
`StockRobotScreen`, route API `/api/admin/stock-robot/*`). Boutons **Activer**,
**Suspendre**, **Lancer un cycle maintenant**. Le robot démarre automatiquement
avec le serveur s'il est `active` et **reprend correctement après redémarrage**
(état persistant `robot_state`, ticks idempotents, salve de réconciliation).

Produit suivi : `products.stock_tracking = true` (réglable via
`PUT /api/admin/stock-robot/products/{id}/tracking`). Les produits non suivis
conservent le comportement historique (aucun blocage).

## Modèle (additif, tables `stock_*`, `product_variants`, `inventory_*`, `robot_*`)
- `product_variants` : stock individuel par variante (produit + taille + couleur),
  `on_hand`, `reserved`, `damaged`, `available`, `sku`, seuils.
- `stock_movements` : **journal append-only** (date, type, quantité, deltas
  avant/après, origine, référence, justification, acteur, `idempotency_key`
  unique, `reversal_of_id`). Protection DB contre UPDATE/DELETE. Correction =
  contre-mouvement. Aucune édition.
- `stock_reservations`, `stock_returns`, `reorder_proposals`, `stock_alerts`,
  `stock_metrics`, `inventory_sessions`, `inventory_counts`, `robot_state`,
  `robot_audit_events` (append-only).

## Règles de stock (transactionnel, anti-double-déduction)
1. **Réservation** à la création d'une commande (`order:{id}:item:{id}:reserve`),
   blocage si disponible insuffisant (`409`), verrouillage `SELECT FOR UPDATE`,
   tout-ou-rien.
2. **Commande confirmée** (paiement produit `success` OU statut `achat_chine`
   OU expédition) → conversion réservation→vente `sale` (`:sale`), `on_hand -= q`,
   `reserved -= q`. Idempotent (`order.stock_confirmed`, clé unique).
3. **Annulation `annulee`** → libération réservations + réintégration d'une vente
   non partie (`order_cancel`), `:cancel-reintegrate`.
4. **Expiration** → salve robot libère réservations non confirmées (`reservation_ttl_minutes`).
5. **Retour `retour_entrepot`** (manuel ou auto après `collection_grace_days`=14j)
   → `stock_returns` en `pending_validation` ; **réintégration `return_in`
   seulement après validation d'état** (`good` ; `damaged`/`defective`/`missing`
   non réintégrés). Auto retour après 14 j (D2).
6. **Tailles/couleurs/autres variantes** gérées individuellement.
7. Synchronisation backend ↔ catalogue (`ProductOut.stock_*`, `variants`,
   `in_stock`) ↔ admin. Le produit suivi sans stock n'est pas vendable.

## Intelligence (données réelles uniquement, jamais inventées)
Par variante & produit, recalculé chaque cycle dans `stock_metrics` :
vitesse de vente `velocity_per_day`, `units_sold_7/30/90d`, produits qui se
vendent vite, **stagnants**, **dormants**, **rupture prévue**
(`predicted_stockout_date`, `days_of_stock`), **quantité optimale de réappro**
(`lead_time + review + safety` − disponible), **anomalies** (rupture, sur-réservation,
pic de ventes inhabituel, **écart cache↔journal**), `data_sufficient`
(prévision `null` + `0` si historique insuffisant ; amélioration progressive).

## Réapprovisionnement intelligent
Détection risque → calcul quantité → `reorder_proposals` `pending_approval` →
présentation admin → **attente autorisation explicite** (`approve`/`reject`).
**Jamais** de paiement, commande fournisseur ou dépense automatique.

## Inventaire & sécurité
Inventaire permanent + historique complet + traçabilité. `inventory_sessions`
(+`inventory_counts`) → comptage physique → `apply` → ajustements
`inventory_adjust` pour écarts (théorique vs réel). Détection écarts. `require_admin`.
Append-only. Idempotence. Transactions.

## Fiabilité
Boucle asyncio serveur (fonctionne admin fermé), intervalle configurable
(`PUT /api/admin/stock-robot/config`), état `active|stopped|error`, `last_error`,
`ticks_count`, `restarts_count`, `last_tick_at`, audit `robot_audit_events`,
reprise après redémarrage.

## API admin (`require_admin`, `/api/admin/stock-robot`)
`GET /status`, `POST /start|/suspend|/stop|/tick`, `GET|PUT /config`,
`GET /products`, `GET /variants`, `GET /critical`, `GET /soon-out`,
`GET /best-sellers`, `GET /fast-moving`, `GET /stagnant`, `GET /dormant`,
`GET /stockout-predictions`, `GET /anomalies`, `GET /alerts`, `POST /alerts/{id}/acknowledge|/resolve`,
`GET /proposals`, `GET /recommendations`, `POST /proposals/{id}/approve|/reject`,
`POST /stock-in`, `POST /adjust`, `POST /movements/{id}/reverse`, `POST /variant`,
`PUT /products/{id}/tracking`, `GET /movements`, `GET /history`, `GET /audit`,
`GET /returns`, `POST /returns/{id}/validate`,
`GET /inventory/sessions`, `POST /inventory/sessions`, `GET /inventory/sessions/{id}`,
`POST /inventory/sessions/{id}/counts`, `POST /inventory/sessions/{id}/apply`,
`GET /reports/daily`, `GET /reports/monthly`.

## Correction — modèle d'approvisionnement AngeValencia
C'est **l'administrateur** qui commande lui-même les marchandises auprès de ses
fournisseurs, **réceptionne**, puis **ajoute/renseigne** dans l'app. Le robot ne
passe jamais de commande fournisseur, ne paie rien, n'engage aucune dépense.

- **Ajout après réception** : `POST /api/admin/products` (`mobile_admin` formulaire)
  avec nom, description, photos, **prix de vente**, **prix d'achat**
  (`purchase_price_xof`), tailles, couleurs et autres variantes, fournisseur,
  **quantité réellement réceptionnée** (`initial_stock` produit-level sans
  variante, ou `variants[].quantity` par taille/couleur). Suivi stock activé ;
  **le robot enregistre automatiquement les entrées de stock** (`stock_in`
  append-only + `supplier_receipts`) et **actualise les quantités disponibles** ;
  puis surveille ventes/mouvements, anticipe ruptures, recommande quantités.
- Entrées complémentaires : `POST /api/admin/stock-robot/stock-in` (+fournisseur,
  prix d'achat, délai constaté).
- **Module fournisseurs** (`/api/admin/suppliers`, rubrique admin *Fournisseurs*)
  — infos seulement : nom, coordonnées, **produits achetés**, **prix d'achat**
  (`supplier_products`), **historique des approvisionnements** (`supplier_receipts`,
  append-only), **délais de livraison constatés** (`lead_time_days_observed`,
  `lead_time_days_actual`, `lead_time_days`). Le robot analyse (délai, prix,
  couverture, recommandation enrichie `supplier_*`, `reorder_unit_cost_xof`) mais
  **ne commande jamais**.
- **Contrôle total des achats** : aucun achat automatique, aucun paiement
  fournisseur automatique, aucune commande sans intervention admin. Le robot est
  un **gestionnaire intelligent de stock, pas un acheteur autonome**. Les
  recommandations attendent l'autorisation admin.
