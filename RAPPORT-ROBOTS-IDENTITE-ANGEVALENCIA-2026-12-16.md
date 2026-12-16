# Rapport — Robots et identité AngeValencia

**Date : 16 décembre 2026**  
**Périmètre : modifications locales dans `/home/ange-eudes/angevalencia`**

> Le message de mission reçu s'interrompt au milieu de la section logistique (après « Angevalen… »). Ce rapport couvre les demandes visibles; la suite du cahier des charges reste à recevoir.

## Changements réalisés

### Robot de stock

- L'audit confirme que le moteur existant surveille les quantités physiques, réservées et disponibles par variante, mesure les ventes réelles, signale ruptures/anomalies/stagnation et calcule les propositions avec les données disponibles.
- Les propositions restent soumises à décision humaine; entrées, ajustements, retours validés et corrections laissent une trace attribuée dans le journal.
- Ajout du rapport hebdomadaire, en complément des rapports quotidiens et mensuels, dans l'API et l'écran admin.
- Les transferts physiques entre entrepôts ne sont pas opérables : l'application ne possède pas de modèle d'emplacements; les types `transfer_in/out` sont seulement réservés dans le journal. Une configuration réelle des lieux est nécessaire avant d'enregistrer des transferts.
- Les retours endommagés sont exclus du stock vendable et tracés comme retours refusés. Il n'existe pas de workflow distinct de déclaration de casse pour un article déjà en stock; cette capacité n'a pas été inventée sans règle de rapprochement du stock physique.

### Robot d'assistance client

- Le moteur déterministe reste la source de vérité pour prix, promotions, variantes, stock, commandes et paiements.
- La recherche de produits tolère désormais une faute de frappe isolée et une question qui demande plusieurs détails produit renvoie l'ensemble des faits correspondants.
- Une voie facultative OpenAI-compatible a été ajoutée aux demandes non couvertes par les règles. Elle est désactivée par défaut; le modèle, l'URL et la clé sont lus uniquement depuis l'environnement serveur. L'administration indique si les paramètres sont configurés, sans exposer la clé.
- La voie générative reçoit la question courante expurgée des adresses e-mail, numéros, codes et longues séquences bancaires, ainsi que des informations publiques de la boutique et, le cas échéant, du produit déjà évoqué. Elle ne charge pas les commandes ni les profils clients. Les questions de commande et les cas sensibles restent traités localement ou transférés à un humain.
- Le robot génératif ne sera pas opérationnel tant que le fournisseur, le modèle et les variables serveur ne seront pas configurés. Aucun appel réel à un fournisseur n'a été lancé.

### Identité visuelle

- Remplacement de l'icône Flutter par défaut par un monogramme AV orange sur fond ivoire dans les icônes PWA et Android client/admin.
- Ajout du même monogramme dans les écrans de connexion, l'accueil client et les écrans de démarrage.
- Harmonisation de la palette orange, ivoire et graphite entre Client et Administration; mise à jour du thème PWA et des favicons.

## Vérifications effectuées

| Vérification | Résultat |
|---|---|
| Compilation Python `compileall` du backend | Réussie |
| Analyse Flutter Client | Aucune erreur Dart; 20 avertissements/infos de lint, analyser quitte avec code 1 |
| Analyse Flutter Administration | Aucune erreur Dart; 10 avertissements/infos de lint, analyser quitte avec code 1 |
| Build Web Client | Réussi |
| Build Web Administration | Réussi |
| `./gradlew --version` | Gradle 9.3.1 démarre sous Java 17 |
| Configuration de tâches Gradle hors ligne | Bloquée avant configuration du projet : « Could not determine a usable wildcard IP for this machine » |
| APK Android Client/Admin | Non reconstruits; le blocage Gradle de l'environnement n'est pas résolu |
| Tests Flutter widget et parcours admin/client connecté | Non exécutés |
| Test du fournisseur IA distant | Non exécuté; voie IA désactivée et sans identifiants configurés |
| Déploiement ou modification production | Aucun |

Flutter affiche aussi un avertissement d'asset CupertinoIcons pendant les builds Web, qui terminent avec succès.

## À fournir / points restant à trancher

1. La suite exacte de votre message interrompu.
2. Le fournisseur compatible OpenAI souhaité et le nom de modèle. Configurez ensuite la clé dans l'environnement serveur (jamais dans le chat, le code ou l'APK); les variables attendues figurent dans `backend/.env.example`.
3. Les noms/adresses des lieux de stockage si les transferts doivent être activés.
4. Le processus souhaité pour mettre en quarantaine puis sortir du stock les produits endommagés.
5. Pour distribuer la nouvelle identité aux installations Android, il faudra résoudre le blocage de détection d'interface réseau de Gradle puis reconstruire les deux APK. Les fichiers d'icônes sont déjà préparés.

Les changements sont locaux; aucune interface en production n'a été publiée. Aucun autre projet n'a été modifié.
