# Tableau de bord Tesla — règles du projet

Application web installable (PWA) qui affiche un tableau de bord de voyage sur iPhone et Mac, pour une Tesla Model Y.
Le propriétaire du projet apprend le développement : explique les choix en français, simplement.

## Architecture
- HTML/CSS/JavaScript **sans outil de build ni dépendance npm** (Node n'est pas installé). Modules ES natifs.
- `src/lib/` : calculs purs, sans accès au réseau ni au navigateur. **Tout calcul doit vivre ici et être testé.**
- `src/sources/` : sources de données (GPS du téléphone, OpenStreetMap, Open-Meteo, Tesla, simulation).
- `src/ui.js` : affichage uniquement, aucun calcul métier.
- `src/carte.js` : affichage de la carte de navigation (Mapbox GL JS chargé depuis le site de Mapbox, même clé que les limitations).
- `src/app.js` : relie les sources, les calculs et l'affichage.
- Répartition des données (choix validé) :
  - téléphone (GPS) → vitesse, cap, distance ;
  - Mapbox Map Matching → limitation de vitesse (source principale, clé saisie dans l'app, 1 requête / 3 s max, coupé à 90 000 requêtes/mois) ;
  - OpenStreetMap (Overpass) → limitation de vitesse en secours (pas de clé, quota atteint ou Mapbox injoignable) ;
  - Open-Meteo → vent ;
  - Tesla via **Teslemetry** (`src/sources/teslemetry.js`, décodage `src/lib/teslemetry.js` et `src/lib/teslaStream.js`) → navigation (DestinationName, DestinationLocation, RouteLine, MinutesToArrival, MilesToArrival, RouteTrafficMinutesDelay, ExpectedEnergyPercentAtTripArrival), batterie, puissance en secours du boîtier, rapport de boîte (Gear), voyant de préchauffage (BatteryHeaterOn) ; seule source Tesla (MyTeslaMate abandonné) : flux SSE gratuit, plusieurs abonnés possibles (pas de conflit avec TeslaMate), champs choisis dans la console Teslemetry (`CHAMPS_TESLEMETRY`). Teslemetry n'autorise pas les pages web (pas de CORS) : passage par un relais Cloudflare Worker (`relais/teslemetry-worker.js`, sans secret, adresse saisie dans les Réglages).
  - Boîtier Teslogic V2 (`src/sources/teslogic.js`, décodage `src/lib/can.js` ; Bluetooth, trames CAN, gratuit) → **prioritaire** pour puissance, vitesse, batterie, régulateur et limitation de vitesse lue par la voiture (Mapbox reste interrogé pour le nom de la rue). Safari iPhone n'a pas le Bluetooth web d'origine : utiliser l'extension Safari **beacio** (`navigator.bluetooth` standard, aucun code à ajouter), app ouverte dans un onglet Safari (les extensions ne marchent pas depuis l'écran d'accueil ; « Masquer la barre d'outils » pour gagner de la place). Connexion au toucher de « Démarrer le trajet » ou de la pastille « Voiture ».
- Historique des trajets (`src/lib/historique.js`, stockage local, export CSV, météo incluse, page `historique.html`) : une ligne par étape, fin automatique au dernier mouvement, nouveau trajet au redémarrage après mise en P (boîtier ou champ Teslemetry `Gear`) / voiture endormie (5 min), 10 min d'immobilité sans rapport connu, ou toujours après 30 min (`nouveauTrajetAuDepart` dans `src/lib/trip.js`) ; sauvegarde en ligne optionnelle par un second Worker Cloudflare + base D1 (`relais/sauvegarde-worker.js`, protégé par un mot de passe gardé en secret Cloudflare ; synchronisation : `src/lib/sauvegarde.js`, `src/sources/sauvegarde.js`). Les trajets de démo ne sont jamais envoyés. Suppression d'un trajet (bouton 🗑 de `historique.html`) : effacé en ligne et noté dans la table `supprimes` du Worker, que les autres appareils lisent pour le retirer aussi (le Worker refuse ensuite de le réenregistrer).
- Changement de borne à la voix : raccourci Siri → Worker `relais/borne-worker.js` (fabriqué par `outils/assembler-worker.py` à partir de `relais/borne-worker.modele.js` et de `src/lib/geo.js`, `navigation.js`, `bornes.js` ; relancer le script après modification, un test le vérifie). Lit la navigation en cache Teslemetry (gratuit), envoie `navigation_gps_request` seulement vers une borne de `data/bornes.json` (base IRVE, `outils/bornes.py`). Secrets Cloudflare : `MOT_DE_PASSE`, `TESLEMETRY_JETON`.
- Zones de danger (radars fixes de vitesse) : liste officielle du Ministère de l'Intérieur (data.gouv.fr), fabriquée par `outils/radars.py` (relancer une fois par an) dans `data/radars.json` et les ressources du paquet Swift ; calcul `src/lib/radars.js` / `Radars.swift` : zone seulement pour un radar devant, sur la route où roule la voiture (clés de route OSM du radar, cherchées par le script via Overpass) et sur l'itinéraire Tesla s'il y en a un. **Légal seulement sous forme de zone** : ne jamais afficher la position, la distance ni le type d'un radar. Son à l'entrée de zone (`src/son.js`, `Son.swift`), distinct des bips de la voiture.
- Écran de navigation : toucher l'écran bascule compteur seul ↔ écran partagé carte + compteurs ; une destination saisie dans la Tesla l'ouvre automatiquement, sa suppression le ferme. Pastilles des Superchargeurs Tesla et stations Electra à moins de 40 km (`src/lib/stations.js` / `Stations.swift`, liste `data/bornes.json` copiée dans les ressources du paquet Swift par `outils/bornes.py`).
- Le streaming Tesla est facturé par signal : ne jamais ajouter de champ Tesla sans le signaler et estimer son coût.

- **App iPhone native (en cours, réécriture complète en Swift)** : dossier `ios/`. `ios/TableauDeBordCore/` = portage Swift de `src/lib/`, sauf `bornes.js` qui ne sert qu'à la commande Siri restée sur Cloudflare (mêmes calculs, mêmes tests dans `Tests/`, lancés par `swift test`, sans Xcode). Toute correction d'un calcul doit être faite dans les deux versions tant que l'app web existe. App : `ios/TableauDeBord.xcodeproj` (SwiftUI, iOS 18+, Xcode 27 ; sources `ios/TableauDeBord/`, logique de conduite testée dans `Conduite.swift` du paquet). Différences avec le web : Teslemetry lu directement (pas de relais), boîtier en Core Bluetooth (pas de beacio), GPS actif écran verrouillé, carte Apple Plans (MapKit, sans clé), clés dans le trousseau. Argument de lancement `-demo` = mode démo (comme `?demo=1`). Sauvegarde en ligne : même Worker et même base D1 que l'app web (l'app envoie l'en-tête Origin de la page web, exigé par le Worker) ; heures des trajets arrondies à la milliseconde (clé entière de la table).

## Règles de modification
- Changements minimaux : ne modifier que ce que la demande concerne. Pas de refactoring ni de « nettoyage » non demandé.
- Ne pas modifier `src/lib/` sans mettre à jour ou ajouter les tests correspondants dans `tests/`.
- Avant de dire qu'une tâche est finie : ouvrir `tests/index.html` dans le navigateur et vérifier que **tous les tests passent**.
- Ne jamais commiter sans que l'utilisateur l'ait demandé.
- Ne jamais écrire de jeton, mot de passe ou clé API dans le code ou dans git. Les secrets se saisissent dans l'app et restent dans le stockage local du navigateur.
- Le mode démo (`?demo=1`) doit toujours fonctionner : c'est lui qui permet de tester sans rouler.

## Lancer en local
`python3 serveur.py` (serveur sans cache, pour voir chaque modification immédiatement), puis http://localhost:8173 (démo : http://localhost:8173/?demo=1, tests : http://localhost:8173/tests/).
