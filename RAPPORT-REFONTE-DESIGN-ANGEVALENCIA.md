# Rapport de refonte visuelle — AngeValencia

**Date :** 15 décembre 2026  
**Périmètre :** application client Flutter (`mobile/`). L’administration, le backend, les paiements, les commandes et les stocks n’ont pas été modifiés.

## Audit et changements

L’interface reposait sur un thème beige et noir, avec des cartes compactes, une hiérarchie typographique faible et peu de repères de navigation sur l’accueil. Les écrans produits utilisaient des proportions fixes peu adaptées aux largeurs disponibles.

- **Identité visuelle :** nouvelle base Material 3 orange et blanc, fond gris très clair, typographie hiérarchisée, app bars alignées à gauche, champs, boutons, surfaces, menus et navigation harmonisés.
- **Accueil :** bandeau éditorial avec produit du catalogue, champ de recherche plus visible, raccourcis de catégories, section Offres Flash traitée comme un panneau premium et titres de section mieux structurés.
- **Cartes produits :** prix et promotions plus lisibles, délai de livraison, badges, surfaces arrondies, photos mises en valeur, action de consultation claire et animation d’apparition discrète.
- **Catalogue :** largeur maximale et proportions des cartes adaptées aux points de rupture mobile, tablette et grand écran.
- **Fiche produit :** galerie arrondie avec chargement en cache, indicateur de progression pour plusieurs photos et CTA panier fixe mieux détaché du contenu.
- **Navigation :** thème global appliqué aux barres, boutons, champs, navigation basse/latérale et surfaces de dialogue.
- **Parcours secondaires :** contraste corrigé des icônes des cinq onglets; panier, compte et commandes harmonisés avec des cartes plus lisibles, un récapitulatif panier mieux détaché et les miniatures du panier chargées avec le cache d’images.

Les actions existantes (recherche et suggestions, notifications, ouverture des catégories, navigation vers les détails, choix des variantes, avis et ajout au panier) sont conservées.

## Fichiers modifiés

- `mobile/lib/theme.dart`
- `mobile/lib/main.dart`
- `mobile/lib/core/responsive.dart`
- `mobile/lib/widgets/product_card.dart`
- `mobile/lib/screens/home_screen.dart`
- `mobile/lib/screens/home_shell.dart`
- `mobile/lib/screens/cart_screen.dart`
- `mobile/lib/screens/account_screen.dart`
- `mobile/lib/screens/orders_screen.dart`
- `mobile/lib/screens/product_list_screen.dart`
- `mobile/lib/screens/product_detail_screen.dart`

## Vérifications exécutées

- `dart format` sur les fichiers modifiés : terminé.
- `git diff --check` : aucune erreur d’espacement détectée.
- `flutter build web --no-pub` : **réussi**, artefact généré dans `mobile/build/web`.
- `flutter analyze --no-pub` : aucune erreur Dart; la commande termine avec 5 avertissements dans `app_updater_io.dart` et des suggestions `const` (dont certaines sur les fichiers touchés).
- `flutter test --no-pub` : **12 tests bloqués par l’environnement**. Le test runner ne peut pas ouvrir son socket local (`127.0.0.1`, erreur `Operation not permitted`), donc aucune suite widget n’a pu s’exécuter.
- Résolution de dépendances standard : **bloquée par l’absence de résolution réseau vers `pub.dev`**. Les contrôles ont ensuite été lancés avec `--no-pub` sur les dépendances déjà présentes.

La compilation Web confirme que l’application se construit après les derniers changements. Une validation visuelle interactive et l’exécution des tests widget nécessitent un environnement autorisant le navigateur/test runner à communiquer en local. Aucun APK n’a été reconstruit.

## Limites

Cette intervention modifie le code local du client. Elle ne publie pas le site ou l’application et ne constitue pas une vérification en production. Aucun parcours connecté avec un compte réel ni test visuel sur appareil n’a été exécuté ici.
