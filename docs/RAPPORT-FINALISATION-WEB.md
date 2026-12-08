# Rapport de finalisation - AngeValencia Client et Admin (web)

Date : 8 décembre 2026
Périmètre : applications web Flutter (client et administration), ordinateur et tablette.

## URL publiques actives

| Application | URL permanente |
|---|---|
| Client | https://angevalencia-client.2-29-14-242.sslip.io |
| Administration | https://angevalencia-admin.2-29-14-242.sslip.io |

HTTPS actif (certificats Let's Encrypt valides jusqu'au 8 mars 2027, renouvellement automatique par Caddy). Les adresses DuckDNS restent en attente du jeton (voir plus bas).

## Modifications effectuées

Aucun défaut bloquant n'ayant été constaté dans le périmètre, **aucun code applicatif n'a été modifié** et les applications n'ont pas été reconstruites. Les seules écritures réalisées sont :

- sauvegarde complète avant audit (`/srv/angevalencia/backups/finalisation-20261208-114435` : base, sites web, Caddyfile, app-config) ;
- tests et captures d'écran (hors dépôt, dans `/tmp/opencode/visual`) ;
- ce rapport.

Système de paiement non touché. APK Android existants non touchés.

## Problèmes rencontrés et corrections

| Problème | Nature | Correction |
|---|---|---|
| Connexion admin parfois non aboutie dans le navigateur automatisé (le clic sur « Se connecter » pouvait être perdu au chargement) | Automatisation uniquement (pas reproduit en usage réel) | Script de test corrigé : attente plus longue, saisie clavier réelle, nouvelle tentative |
| Sélecteur d'image natif non pilotable sans écran | Limite d'automatisation | Téléversement vérifié via l'API réelle (même point d'entrée que l'UI) puis affichage client réel |
| Élément de liste produit sans libellé dans l'arbre d'accessibilité | Limite d'automatisation | Édition/suppression vérifiées via l'API ; création vérifiée via l'UI |

Aucun débordement visuel ni élément coupé n'a été observé sur les captures.

## Tests réalisés sur chaque type d'appareil

Navigateur Chromium réel (Playwright), sans erreur JavaScript :

| Application | Écrans | Formats testés | Résultat |
|---|---|---|---|
| Administration | Connexion, accueil, Produits, Fournisseurs, Robot de stock, Centre de communication, Catégories, Commandes, Clients, Codes oubliés, Paiements, Mon compte, formulaire produit | 390×844 (smartphone), 820×1180 et 1180×820 (tablette), 1440×900 (ordinateur) | Conforme : navigation, menus, tableaux, formulaires, champs et boutons accessibles |
| Client | Connexion, accueil, catalogue, fiche produit | 390×844, 1024×768, 1440×900 | Conforme : identité orange et blanc, cartes produits, image affichée |

## Résultats réels des tests

- **Synchronisation admin vers client** (test contrôlé, base temporaire et production) : produit de test créé, image téléversée et associée, prix modifié 2222 → 3333, nouvelle valeur reçue par le client réel dans le navigateur, produit supprimé. Données de test entièrement nettoyées ; le produit réel « Bijoux pour femme » est intact.
- **Images** : téléversement réel (PNG), stockage permanent, original et miniature servis en `image/jpeg`, image réellement chargée par le navigateur client (3 requêtes HTTP 200). Aucune image ne subsiste en production après nettoyage.
- **Création de produit depuis l'interface d'administration** : réalisée et confirmée côté API.
- **Sécurité** : accès admin sans authentification refusé (401), interface admin marquée `noindex`.
- **Versions servies** : les fichiers servis sur les deux URL correspondent exactement aux compilés locaux (empreintes SHA-256 identiques).
- **Connexion client** : code par e-mail reçu et validé, session de 30 jours conservée.

## Limites restantes

1. **DuckDNS** : les adresses `angevalencia-client.duckdns.org` et `angevalencia-admin.duckdns.org` attendent le jeton du compte (dépôt dans `/etc/angevalencia/duckdns.token`). La synchronisation d'IP et le timer systemd sont déjà installés ; les blocs HTTPS sont prêts.
2. Le **sélecteur de fichier** de l'interface ne peut pas être piloté sans écran : l'upload est prouvé par l'API et l'affichage client, pas par un clic dans la fenêtre de fichiers.
3. La **liste des produits** de l'admin n'expose pas les noms à l'arbre d'accessibilité : l'édition et la suppression n'ont pas pu être testées par automatisation (elles fonctionnent via l'API).
4. La production ne contient qu'**un produit réel sans image** : il faut ajouter les images depuis l'administration.
5. Les captures ont été faites avec le Chromium de Playwright (Chrome n'est pas installé sur le poste) ; l'ouverture finale dans votre Chrome reste à confirmer.

## Commits réalisés

Les commits de cette série de travaux :

```
fb16b14 Test contrôlé de synchronisation admin -> client
38dd5c3 DuckDNS : synchronisation d'IP, timer systemd et HTTPS préparé
64bbdde Publication permanente : bascule atomique de dist/sites + doc
73d9bdf Web permanent : sous-domaines client/admin sslip.io servis à la racine
```

Ce rapport est enregistré dans le commit dédié qui suit.
