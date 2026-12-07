# Assistance Angevalencia — chat intelligent intégré

Communication **100 % écrite** entre les clients et la boutique, directement
dans l'application. Aucun appel vocal ou vidéo n'existe ni ne doit être
ajouté : le système ne transporte que du texte et des photos jointes.

Ce système remplace WhatsApp comme canal d'assistance client (le bouton
WhatsApp de l'application client a été retiré).

## Les trois modes (transfert robot ⇄ administrateur)

Chaque conversation a un mode, réglable par l'administrateur dans le
Centre de communication :

1. **`human` — Mode humain** : seul l'administrateur répond. Le robot est muet.
2. **`robot` — Mode robot** : le robot répond automatiquement, uniquement
   à partir des données réelles (voir invariants ci-dessous).
3. **`assistance` — Mode assistance** : le robot prépare des réponses
   (**brouillons**). Rien n'est envoyé au client tant que l'administrateur
   n'a pas validé, modifié ou rejeté chaque brouillon.

Un réglage **global** (Centre de communication → carte Robot) active/coupe
le robot pour toute la boutique ; s'il est coupé, le mode effectif partout
est `human` et les actions robot sont refusées (HTTP 409).

Transferts automatiques vers l'humain (`needs_human=True`, le robot cesse
ensuite de répondre) :

- le client demande à parler à une personne (« parler à un administrateur »…) ;
- problème/réclamation détecté (casse, défaut, colis perdu, remboursement…) ;
- photo envoyée sans explication (le robot ne prétend pas « voir » la photo) ;
- deux incompréhensions consécutives du robot.

Quand l'administrateur répond personnellement dans une conversation en mode
`robot`, il reprend immédiatement le contrôle (bascule en mode humain).
Le bouton **« Arrêter le robot »** fait la même chose explicitement.

## Invariants du robot (`backend/app/chat/robot.py`)

- **Jamais de donnée inventée** : prix (`pricing.effective_price_xof` :
  flash > promo > base), tailles/couleurs/variantes réelles du produit,
  stock = quantités réelles des variantes suivies ; pour un produit non
  suivi en stock, le robot dit explicitement que la quantité n'est pas
  suivie en temps réel au lieu d'en inventer une.
- **Commandes autorisées uniquement** : le robot ne lit que les commandes
  du client de la conversation (code `CMD-…`/`AV-…`, statut de suivi réel,
  compagnie, code de récupération si le colis est arrivé, paiements,
  frais de transport, articles). Un code inconnu → réponse honnête, jamais
  de statut inventé.
- **Contexte conversationnel** : dernier produit et dernière commande
  évoqués sont mémorisés — « Et les tailles ? », « C'est dispo en L ? »
  fonctionnent sans répéter le nom du produit.
- **Formulations ivoiriennes tolérées** : normalisation (accents,
  apostrophes) + synonymes courants (« ça coûte combien », « dispo »,
  « la robe là »…), réponses naturelles en français.
- **Questions fréquentes** traitées depuis les décisions boutique :
  livraison en étapes UTB/CTE/SBTA + délai affiché (D3), garde du colis
  14 jours et remboursement produit uniquement (D2), paiement Orange
  Money/Wave en deux temps avec les numéros configurés.
- **Aucune diffusion spontanée** : les messages sortants du robot n'ont
  que deux déclencheurs — (a) un message du client en mode robot,
  (b) une action explicite de l'administrateur (`robot-actions` :
  `contact_client`, `transmit_info`, `track_order`, `answer_questions`).
  En mode assistance, même ces actions « répondre » passent par un
  brouillon validé par l'admin.

Le robot est un moteur de règles déterministe (aucun service LLM externe,
aucune clé API) : il ne peut pas halluciner de données absentes de la base.

## Espace client (`mobile/`)

- Onglet **« Assistance »** dans la navigation principale (badge des
  réponses non lues), entrée équivalente dans **Mon compte** (remplace
  l'ancien bouton WhatsApp), et boutons contextuels
  « Poser une question sur ce produit » (fiche produit) et
  « Question sur cette commande » (détail commande) qui ouvrent une
  conversation pré-contextualisée (le robot répond alors déjà avec les
  vraies infos du produit/de la commande).
- Écrans : `SupportConversationsScreen` (historique, reprise d'une
  conversation fermée) et `SupportChatScreen` (bulles orange/blanc du
  thème AngeValencia : client à droite en orange, robot/équipe à gauche).
- Envoi de **photos** (galerie ou appareil photo) avec légende optionnelle,
  upload compressé côté serveur (`/api/chat/upload`, même pipeline que les
  photos produits), affichage et plein écran.
- **Reçus** sous ses messages : *Envoyé* (accusé serveur) → *Reçu*
  (l'application du destinataire a récupéré le message) → *Lu*
  (lecture explicite du destinataire). Mécanisme côté serveur :
  `delivered_at` au `GET .../messages` du destinataire, `read_at` au
  `POST .../read`.
- **Notifications** : chaque réponse de l'équipe/du robot crée une
  notification in-app (`type=chat_message`) reprise par le service de
  notifications existant ; le badge de l'onglet compte les non-lus.
- « Parler à un administrateur » à tout moment (icône personne dans la
  barre de la conversation).

Temps réel : comme le reste du projet (pas de WebSocket dans la stack),
les écrans interrogent le serveur toutes les ~6 s pendant qu'une
conversation est ouverte (`GET` complet + marquage lu), 15–30 s pour les
listes/badges. L'expérience est celle d'une messagerie instantanée.

## Centre de communication admin (`mobile_admin/`)

Tuile **« Centre de communication »** du dashboard (badge du nombre de
conversations en attente) :

- **Statistiques** : en attente, messages non lus, brouillons à valider,
  réponses robot du jour, conversations, messages du jour.
- **Robot global** : activation générale, mode par défaut des nouvelles
  conversations, modification du message d'accueil.
- **Recherche** (nom/téléphone/e-mail/sujet) et **filtres par statut**
  (Toutes, En attente, Non lues, Attente client, Robot, Humain,
  Assistance, Fermées) ; les conversations en attente ou transférées
  (`needs_human`) sont signalées visuellement.
- **Détail** : identité du client, contexte produit/commande, historique
  complet, photos, reçus de ses propres réponses.
- **Contrôle du robot par conversation** : sélecteur Humain/Robot/
  Assistance, bouton « Arrêter le robot » (interruption immédiate),
  boutons d'actions sur ordre — *Faire répondre le robot*, *Suivi de
  commande* (réel), *Contacter le client*, *Transmettre une info* — et
  validation des brouillons du mode assistance (Valider / Modifier /
  Rejeter).

## API (`backend/app/api/chat.py`, robot : `backend/app/chat/robot.py`)

Montage dans `main.py` : `/api/chat` (client) et `/api/admin/chat` (admin).

Client (`require_client`) :

| Méthode | Route | Rôle |
|---|---|---|
| GET | `/chat/conversations` | mes conversations (+ non-lus) |
| POST | `/chat/conversations` | créer (sujet, `initial_message`, `product_id`, `order_id`) |
| GET | `/chat/conversations/{id}` | détail + messages (marque « reçu ») |
| GET | `/chat/conversations/{id}/messages?after_id=` | messages suivants |
| POST | `/chat/conversations/{id}/messages` | envoyer texte/photo (+ réponse robot selon mode) |
| POST | `/chat/conversations/{id}/read` | marquer lu |
| POST | `/chat/conversations/{id}/request-admin` | demander un administrateur |
| POST | `/chat/conversations/{id}/close` \| `/reopen` | fermer / reprendre |
| POST | `/chat/upload` | photo jointe (multipart) |

Admin (`require_admin`) :

| Méthode | Route | Rôle |
|---|---|---|
| GET | `/admin/chat/conversations?q=&status=&mode=` | liste filtrée |
| GET | `/admin/chat/conversations/{id}` | détail + brouillons |
| POST | `/admin/chat/conversations/{id}/messages` | répondre (reprise si mode robot) |
| POST | `/admin/chat/conversations/{id}/read` | marquer lu |
| POST | `/admin/chat/conversations/{id}/mode` | human\|robot\|assistance |
| POST | `/admin/chat/conversations/{id}/robot/stop` | arrêt immédiat du robot |
| POST | `/admin/chat/conversations/{id}/robot/reply-now` | faire répondre le robot |
| POST | `/admin/chat/conversations/{id}/robot-actions` | contact_client, transmit_info, track_order, answer_questions |
| POST | `/admin/chat/conversations/{id}/drafts/{mid}/approve` \| `/reject` | valider (avec édition possible) / rejeter un brouillon |
| POST | `/admin/chat/conversations/{id}/close` \| `/reopen` | fermer / rouvrir |
| GET/PUT | `/admin/chat/robot-config`, POST `/robot/toggle` | réglages globaux du robot |
| GET | `/admin/chat/stats` | statistiques du centre |

Modèles (`backend/app/models.py`) : `Conversation` (client, sujet, statut,
mode, `needs_human`, contextes produit/commande, dernier message),
`ChatMessage` (expéditeur `client|admin|robot|system`, `status`
`sent|draft|discarded`, `delivered_at`, `read_at`, média joint),
`ChatRobotConfig` (ligne unique : activation globale, mode par défaut,
accueil). Tables créées par `create_all` + seed dans `bootstrap.py`.

## Mise en service

1. Déployer le backend (les nouvelles tables/conversations sont créées
   automatiquement au démarrage ; `chat_robot_config` est seedée).
2. Publier les interfaces web : `scripts/publier-web.sh --app both --activate`
   (l'UI distante servie aux APK est un build Flutter Web de ce même code,
   donc l'Assistance devient visible sans nouvel APK).
3. Pour le natif uniquement, reconstruire les APK via les scripts de build
   habituels.
4. Vérifier : `backend/scripts/_chat_smoke_test.py` (robot, modes, reçus,
   actions admin, garde-fous) et `flutter test` dans `mobile/` et
   `mobile_admin/`.

Hors périmètre assumé : appels vocaux/vidéo (exclus par la mission),
push distant type FCM (le projet n'en utilise pas : notifications in-app
+ polling), robot conversationnel libre hors données de la boutique
(le robot doit rester véridique plutôt que créatif).
