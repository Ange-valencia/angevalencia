# Rapport - Mise à jour automatique de l'administration AngeValencia

Date : 9 décembre 2026
Périmètre : application web d'administration (Flutter Web) et API existante.
Système de paiement : non modifié (seul l'affichage des réglages a reçu l'anti-cache en lecture).

## Cause exacte

L'application d'administration ne possédait **aucun mécanisme de rafraîchissement automatique** des écrans de données. Chaque écran chargeait ses données une seule fois à l'ouverture (`initState` + `FutureBuilder`) et ne les rechargeait qu'après une action interne à l'écran ou un tirer-pour-rafraîchir. De plus, les requêtes GET n'étaient ni marquées anti-cache ni bornées en durée.

Reproduction en production avant correction (liste Produits ouverte, produit créé côté serveur) :

- requêtes `/admin/products` pendant 30 s : **0** ;
- empreinte de l'écran : identique avant/après ;
- aucun rechargement sans action manuelle.

## Corrections apportées

- **Nouveau mixin `AutoRefresh`** (`mobile_admin/lib/core/auto_refresh.dart`) :
  - rafraîchissement toutes les 15 s tant que l'écran est visible et l'application au premier plan ;
  - pause automatique si l'écran est masqué ou l'application en arrière-plan ;
  - reprise immédiate au retour au premier plan ;
  - verrou anti-réentrance (une requête lente ne bloque pas définitivement le mécanisme) ;
  - rechargement *silencieux* : l'écran n'est reconstruit que si les données ont réellement changé (aucun clignotement, aucun doublon).
- **Appliqué à** : Produits, Commandes, détail de commande, Catégories, Clients, Fournisseurs, Codes oubliés, Robot de stock, la tuile « Centre de communication » du tableau de bord, et le formulaire produit (30 s, uniquement si l'administrateur n'a rien saisi).
- **Garde-fous contre la perte de données** : une réponse automatique partie avant une action manuelle est ignorée ; les champs déjà modifiés ne sont jamais écrasés ; les emplacements d'images ne sont resynchronisés que si aucune saisie/envoi n'est en cours.
- **Anti-cache** : `ApiClient.get` accepte `noCache` (paramètre `_ts`) et `timeout` ; middleware API `Cache-Control: no-store, no-cache, must-revalidate` sur `/api/*` (les endpoints qui gèrent eux-mêmes leur cache, comme les médias, ne sont pas écrasés).
- **Stock réel** : `stock_on_hand`, `stock_available` et `in_stock` sont lus depuis le serveur et affichés dans la liste des produits.

## Fichiers modifiés (commit `c23d3b5`, 18 fichiers)

Backend : `backend/app/main.py` (middleware anti-cache).

Admin : `core/api_client.dart`, `core/auto_refresh.dart` (nouveau), `models.dart`, `screens/{products,product_form,orders,order_detail,categories,clients,suppliers,pin_resets,stock_robot,dashboard,communication_center,payment_settings}_screen.dart`, `test/communication_test.dart`, `test/auto_refresh_test.dart` (nouveau).

## Tests réalisés et résultats réels

| Test | Résultat |
|---|---|
| `flutter analyze` | 0 erreur (8 avertissements de style préexistants) |
| `flutter test` (9 fichiers, un par un) | ✅ tous passent, dont `auto_refresh_test` (6 tests) |
| Production, bundle final (empreinte `510f893c…` identique au compilé) : ajout d'un produit côté serveur | ✅ écran mis à jour automatiquement (5 requêtes de sondage) |
| Production : modification du prix | ✅ nouvel affichage |
| Production : suppression | ✅ retour exact à l'empreinte initiale (aucun doublon ni résidu) |
| Production : formulaire produit ouvert, prix modifié 555 → 666 côté serveur | ✅ champ mis à jour après 35 s, saisies en cours jamais écrasées |
| Visuel aux formats smartphone 390×844, tablette 1024×768, ordinateur 1440×900 | ✅ aucun débordement ni élément coupé |
| API en ligne après déploiement | ✅ `/health` sain, en-têtes `no-store` actifs |

Note : le réseau vers le serveur était lent pendant la session ; les temps d'attente des scripts de test ont été augmentés en conséquence, sans changement de comportement de l'application.

## Limites restantes

1. Le rafraîchissement est périodique (15 s, 30 s pour le formulaire) : une modification peut mettre jusqu'à 15 s à apparaître. Ce n'est pas du temps réel instantané (pas de WebSocket).
2. Pas de verrou optimiste côté serveur : si deux administrateurs enregistrent le même produit en même temps, le dernier enregistrement gagne. La saisie en cours n'est jamais écrasée localement, et un message prévient si le produit a changé ailleurs.
3. Le sélecteur de fichier natif du navigateur n'est pas pilotable en mode sans écran : l'envoi d'images a été vérifié par l'API réelle et l'affichage client, pas par un clic dans la fenêtre de fichiers.
4. Les champs Flutter ne synchronisent leur valeur dans le DOM qu'après focus : certaines lectures de test nécessitent un clic préalable sur le champ.
5. Les adresses DuckDNS restent en attente du jeton du compte.

## Commits

```
c23d3b5 Admin : rafraîchissement automatique des données (produits, commandes, détails)
```

## URL publiques actives

- Client : https://angevalencia-client.2-29-14-242.sslip.io
- Administration : https://angevalencia-admin.2-29-14-242.sslip.io
