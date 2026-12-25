# StrasseBrowser

**StrasseBrowser** est un navigateur web pour Android, iOS et Windows. Il réunit la navigation par onglets, les outils de lecture et les principales fonctions de confidentialité dans une interface adaptée aux téléphones et aux ordinateurs.

## Télécharger

Les versions publiées et les paquets disponibles sont accessibles depuis la page des versions du projet.

- [Versions et téléchargements StrasseBrowser](https://github.com/Pyramid888/StrasseBrowser/releases)
- [Fichiers des dernières compilations](https://github.com/Pyramid888/StrasseBrowser/actions)

| Appareil | Format | Installation |
|---|---|---|
| Android | APK | Télécharger le fichier puis l'ouvrir sur l'appareil. Autoriser l'installation de cette application lorsque Android le demande. |
| iPhone et iPad | IPA | Nécessite une méthode de signature et d'installation compatible avec iOS. |
| Windows | Installeur EXE | Télécharger puis lancer l'installeur. |
| Windows | Archive ZIP | Extraire le dossier avant de lancer l'application. |

La disponibilité d'un paquet dépend des versions effectivement publiées. Un fichier IPA non signé ne peut pas être installé directement comme une application signée depuis l'App Store.

## Fonctionnalités

### Navigation

- Navigation par onglets, groupes et conteneurs.
- Historique, favoris, collections et téléchargements.
- Suggestions de recherche et plusieurs moteurs de recherche.
- Mode Lecteur, traduction et lecture à voix haute.
- Affichage mobile ou version ordinateur des sites.
- Outils de recherche dans la page, impression et export PDF.

### Confidentialité

- Blocage des publicités et de nombreux traqueurs.
- Navigation HTTPS uniquement.
- Anti-fingerprinting et gestion des autorisations par site.
- Mode Secret avec sessions de navigation séparées.
- Chiffrement local des données prises en charge par StrasseVault.
- Synchronisation chiffrée lorsqu'un serveur compatible est configuré.

### Mode Isolement

Le Mode Isolement applique les restrictions disponibles dans le moteur web de l'appareil. Avec GeckoView sur Android, il désactive les moteurs JIT JavaScript, WebGL, WebRTC et plusieurs interfaces liées aux périphériques. Les protections disponibles ne sont pas identiques sur iOS et Windows, car WKWebView et WebView2 n'exposent pas les mêmes commandes de sécurité.

StrasseBrowser bloque également les adresses locales explicites reconnues par ses filtres Android et Windows, comme les adresses de bouclage, les plages IPv4 privées et certains noms d'hôtes locaux. Ce contrôle ne remplace pas un pare-feu système et ne garantit pas la détection d'un nom public qui serait résolu dynamiquement vers une adresse privée.

## Utilisation

Au premier démarrage, suivez les indications affichées par l'application pour configurer le stockage protégé et les fonctions de sécurité disponibles sur votre appareil.

Sur mobile, la barre d'adresse et les commandes de navigation sont placées au bas de l'écran. Le compteur d'onglets ouvre le gestionnaire d'onglets ; un appui prolongé crée un nouvel onglet. Un balayage horizontal sur la barre inférieure permet de passer rapidement d'un onglet à l'autre.

Sur Windows, les onglets et la barre de navigation restent en haut de la fenêtre. La barre latérale donne accès aux onglets, à l'historique et aux favoris. Les raccourcis clavier disponibles sont indiqués dans les menus.

## StrasseVault

StrasseVault protège les données prises en charge par le coffre local à l'aide d'une clé maître, d'Argon2id et d'un chiffrement authentifié. La clé est protégée par les mécanismes de stockage sécurisé du système et la phrase secrète du coffre.

Le verrouillage de StrasseVault efface la copie de la clé maître conservée en mémoire par l'application. La suppression d'un fichier ne peut toutefois pas garantir l'effacement physique de tous ses blocs sur un SSD, dans les sauvegardes ou dans les instantanés du système.

Les fonctions disponibles et les modalités d'authentification peuvent varier selon le système, la version de celui-ci et le matériel.

## Aide et signalement

Pour signaler un problème ou proposer une amélioration :

- [Signaler un bug](https://github.com/Pyramid888/StrasseBrowser/issues/new)
- [Consulter les problèmes connus](https://github.com/Pyramid888/StrasseBrowser/issues)
- [Consulter le dépôt du projet](https://github.com/Pyramid888/StrasseBrowser)

Lors d'un signalement, indiquez le type d'appareil, la version du système, la version de StrasseBrowser et les étapes permettant de reproduire le problème. Ne publiez jamais de mot de passe, de phrase secrète, de jeton ou de clé privée.

## Logiciels tiers

StrasseBrowser s'appuie notamment sur Flutter, GeckoView, WebKit, WebView2 et plusieurs bibliothèques tierces. Chaque composant reste soumis à sa propre licence. Consultez les fichiers du dépôt et les licences des dépendances pour connaître les conditions applicables.


Copyright (c) Pyramid888. All rights reserved.

