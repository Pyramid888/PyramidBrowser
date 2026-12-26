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
- Gestionnaire d'onglets en grille, liste et pile sur mobile.
- Barre latérale, onglets verticaux et affichage partagé sur Windows.
- Historique, favoris, collections et téléchargements.
- Suggestions de recherche et plusieurs moteurs de recherche.
- Mode Lecteur, traduction et lecture à voix haute.
- Affichage mobile ou version ordinateur des sites.
- Outils de recherche dans la page, impression et export PDF.

### Confidentialité

- Blocage des publicités et de nombreux traqueurs.
- Navigation HTTPS uniquement.
- Anti-fingerprinting et gestion des autorisations par site.
- Filtrage des destinations locales, privées et de plusieurs plages IPv4/IPv6 spéciales sur Android, iOS et Windows.
- Profils de navigation séparés et Mode Secret.
- Verrouillage automatique du coffre après cinq minutes d'inactivité ou lorsque l'application passe en arrière-plan.

### StrasseVault

StrasseBrowser possède deux espaces de stockage distincts :

- **Mode Standard** : ouverture habituelle du navigateur sans phrase secrète. Les données standard utilisent une clé aléatoire protégée par le stockage sécurisé du système et une base SQLCipher indépendante.
- **StrasseVault** : espace privé distinct pour les onglets sensibles, les mots de passe, les favoris secrets et les téléchargements scellés. Son accès est protégé par une phrase secrète dérivée avec Argon2id et peut être associé à la biométrie ou à l'authentification système lorsque la plateforme le permet.

Verrouiller StrasseVault ferme ses services privés, scelle sa base et efface la copie de clé conservée par l'application. La suppression d'un fichier ne peut toutefois pas garantir l'effacement physique de tous ses blocs sur un SSD, dans les sauvegardes ou dans les instantanés du système.

### Mode Isolement

Le bouton Bouclier de la barre d'adresse permet d'activer ou de désactiver le Mode Isolement en navigation standard. StrasseVault le force automatiquement.

Les restrictions dépendent des possibilités de chaque moteur :

- **Android — GeckoView** : désactivation des moteurs JIT JavaScript, de WebGL et de WebRTC, ainsi que de plusieurs interfaces de capteurs et périphériques.
- **iOS — WKWebView** : blocage de WebGL, de WebRTC, des accès médias et de plusieurs interfaces de capteurs par scripts de page et règles WebKit. WKWebView ne fournit pas de commande publique équivalente pour désactiver son JIT.
- **Windows — WebView2** : désactivation de JIT, WebGL et du trafic WebRTC UDP dans les environnements créés en mode isolé, avec blocage complémentaire des API de page et des polices web distantes. Lorsqu'il est activé dans une session standard déjà ouverte, les restrictions de page prennent effet immédiatement ; les options de démarrage du moteur prennent effet à la prochaine création de l'environnement, notamment au prochain démarrage du navigateur.

Le filtrage réseau bloque les noms locaux connus, les adresses de bouclage, les plages privées, les plages partagées et plusieurs préfixes réservés IPv4/IPv6. Il vérifie le nom ou l’adresse présents dans l’URL ; il ne valide pas l’adresse IP finalement utilisée après résolution DNS et ne protège donc pas contre toutes les formes de DNS rebinding. Il ne remplace pas un pare-feu système.

### Extensions

La compatibilité dépend du moteur web utilisé :

| Plateforme | Formats et fonctions |
|---|---|
| Android — GeckoView | WebExtensions Firefox, notamment les modules XPI pris en charge par GeckoView, avec validation des autorisations. |
| Windows — WebView2 | Extensions Chromium Manifest V3 depuis un dossier décompressé ou une archive ZIP. Les fichiers CRX et XPI ne sont pas importés directement. |
| iOS — WKWebView | Scripts utilisateurs .js limités par @match ou @include, listes de règles WebKit JSON et sous-ensemble statique de content_scripts convertis depuis ZIP. Les services d’arrière-plan, API privilégiées, permissions d’extension, fenêtres contextuelles et extensions Firefox/Chromium complètes ne sont pas pris en charge. |

Sur les versions antérieures à iOS 17, les conteneurs secondaires utilisent un stockage temporaire isolé : WKWebView ne permet pas d'y créer plusieurs profils persistants indépendants.

Les extensions tierces sont limitées à l'espace standard. Elles ne sont pas injectées dans les onglets StrasseVault ; leur gestion est bloquée pendant qu'un espace privé est ouvert. Le filtre de sécurité intégré reste actif dans le coffre. Sur Windows, WebView2 ne fournit pas les éléments d'interface d'un navigateur complet pour les boutons et fenêtres contextuelles d'extensions.

## Utilisation

Au démarrage normal, StrasseBrowser ouvre directement le Mode Standard. L'espace StrasseVault se déverrouille séparément au moment où il est utilisé.

Sur mobile, la barre d'adresse et les commandes de navigation sont placées au bas de l'écran. Le compteur d'onglets ouvre le gestionnaire d'onglets ; un appui prolongé crée un nouvel onglet. Un balayage horizontal sur la barre inférieure permet de passer rapidement d'un onglet à l'autre.

Sur Windows, les onglets et la barre de navigation restent en haut de la fenêtre. La barre latérale donne accès aux onglets, à l'historique et aux favoris. Les raccourcis clavier disponibles sont indiqués dans les menus.

## Aide et signalement

Pour signaler un problème ou proposer une amélioration :

- [Signaler un bug](https://github.com/Pyramid888/StrasseBrowser/issues/new)
- [Consulter les problèmes connus](https://github.com/Pyramid888/StrasseBrowser/issues)
- [Consulter le dépôt du projet](https://github.com/Pyramid888/StrasseBrowser)

Lors d'un signalement, indiquez le type d'appareil, la version du système, la version de StrasseBrowser et les étapes permettant de reproduire le problème. Ne publiez jamais de mot de passe, de phrase secrète, de jeton ou de clé privée.

## Logiciels tiers

StrasseBrowser s'appuie notamment sur Flutter, GeckoView, WebKit, WebView2 et plusieurs bibliothèques tierces. Chaque composant reste soumis à sa propre licence. Consultez les fichiers du dépôt et les licences des dépendances pour connaître les conditions applicables.

Copyright (c) Pyramid888. All rights reserved.
