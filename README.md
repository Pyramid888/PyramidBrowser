# StrasseBrowser

**StrasseBrowser** est un navigateur web pour Android, iOS et Windows. Il regroupe les onglets, les favoris, les outils de lecture et les protections de confidentialité dans une interface adaptée au téléphone comme au PC.

## Télécharger

- [Versions et téléchargements StrasseBrowser](https://github.com/Pyramid888/StrasseBrowser/releases)
- [Dernières compilations et artefacts de test](https://github.com/Pyramid888/StrasseBrowser/actions)

| Appareil | Format | Installation |
|---|---|---|
| Android | APK universel | Télécharger le fichier puis l'ouvrir sur l'appareil. Autoriser l'installation de cette application lorsque Android le demande. |
| iPhone et iPad | IPA non signée | Nécessite une méthode de signature et d'installation compatible avec iOS. Un IPA non signé n'est pas installable directement depuis l'App Store. |
| Windows | Installeur EXE | Télécharger puis lancer l'installeur. |
| Windows | Archive ZIP | Extraire le dossier puis lancer StrasseBrowser.exe. |

La disponibilité des paquets dépend de la dernière compilation publiée. Les artefacts GitHub Actions sont destinés aux tests ; les versions stables se trouvent dans Releases.

## Interface

### Windows

L'interface de bureau reprend certains choix visuels de Firefox Nova (Firefox 157) sans copier ses ressources : onglets-bulles arrondis, sélection légèrement surélevée, champ d'adresse incurvé, boutons ronds, surfaces mauves discrètes et palette chaude en thème clair comme sombre. La barre latérale, les onglets verticaux, les groupes, l'écran partagé et les raccourcis clavier restent disponibles.

Le **mode compact** réduit la hauteur des onglets et de la barre d'outils pour laisser plus de place aux pages web. Il est activable dans Paramètres > Affichage.

### Android et iOS

L'interface mobile privilégie les commandes accessibles au pouce, dans l'esprit de Samsung Internet : barre de navigation inférieure flottante, accès rapide au retour, à l'avance, à l'accueil, aux favoris, aux onglets et au menu, ainsi qu'un panneau d'outils en grille. Les actions affichées dans la barre et le menu sont personnalisables.

Dans Paramètres > Affichage, la barre d'adresse peut rester en bas ou être déplacée en haut. Le balayage horizontal sur la barre inférieure permet de passer d'un onglet à l'autre. Le gestionnaire d'onglets propose plusieurs présentations.

## Navigation

- Onglets, groupes, conteneurs et restauration de session.
- Gestionnaire d'onglets en grille, liste et pile sur mobile.
- Barre latérale, onglets verticaux et affichage partagé sur Windows.
- Historique, favoris, collections, notes et téléchargements.
- Suggestions de recherche, moteurs configurables et accès rapide.
- Mode Lecteur, traduction, lecture à voix haute, impression et export PDF.
- Version ordinateur des sites, recherche dans la page et lecture vidéo.
- Raccourcis clavier sur Windows et barre d'outils personnalisable sur mobile.

## Confidentialité et sécurité

- Filtrage publicitaire et anti-traqueurs fondé sur les listes installées.
- Navigation HTTPS uniquement et protections contre plusieurs formes de fingerprinting.
- Autorisations de site et gestion des cookies selon les possibilités du moteur.
- Profils de navigation séparés, conteneurs et sessions privées non persistantes.
- Verrouillage automatique de StrasseVault après cinq minutes d'inactivité ou lorsque l'application passe en arrière-plan.

### StrasseVault

StrasseBrowser sépare le stockage standard de l'espace privé :

- **Mode Standard** : ouverture habituelle, sans phrase secrète. Les données utilisent une clé aléatoire protégée par le stockage sécurisé du système et une base SQLCipher indépendante.
- **StrasseVault** : espace distinct pour les onglets privés, mots de passe, favoris secrets et téléchargements scellés. La clé maître est protégée par une phrase secrète dérivée avec Argon2id et peut être déverrouillée par biométrie ou authentification système lorsque la plateforme le permet.

Les écritures de l'enveloppe de clé sont vérifiées avant remplacement. StrasseVault conserve temporairement l'enveloppe précédente pour revenir en arrière si le remplacement est interrompu, ainsi qu'une copie exacte du nouveau document vérifié. Si le fichier principal est tronqué ou altéré après son écriture, cette copie permet de le restaurer sans réactiver l'ancienne phrase secrète. Les copies de récupération sont supprimées après un déverrouillage authentifié réussi. Le verrouillage ferme les services privés, scelle la base et efface les copies de clé conservées en mémoire par l'application.

La suppression d'un fichier ne garantit toutefois pas l'effacement physique de tous ses blocs sur un SSD, dans les sauvegardes ou dans les instantanés du système.

### Mode Isolement

Le bouton Bouclier permet d'activer le Mode Isolement en navigation standard ; StrasseVault le force automatiquement. Les restrictions dépendent du moteur :

- **Android — GeckoView** : restrictions sur JIT JavaScript, WebGL, WebRTC, plusieurs interfaces de capteurs et les autorisations accordées aux pages. Le filtre Shield intégré reste actif dans le coffre.
- **iOS — WKWebView** : blocage de plusieurs interfaces web, de WebGL/WebRTC et des accès médias par scripts et règles WebKit. WKWebView ne fournit pas de commande publique équivalente pour désactiver son JIT.
- **Windows — WebView2** : environnements séparés pour les onglets secrets, avec restrictions de démarrage sur JIT, WebGL, polices distantes et trafic WebRTC UDP. Certaines options moteur ne peuvent être appliquées qu'à la création d'un environnement ; les protections de page sont appliquées séparément.

Le filtre réseau refuse les hôtes locaux connus et de nombreuses plages IPv4/IPv6 non publiques présentes directement dans l'URL. Pour les navigations lancées depuis la barre d'adresse, il vérifie aussi les réponses du résolveur système et bloque un nom si l'une des adresses obtenues est non publique. Cette vérification reste une pré-vérification : elle ne peut pas épingler la résolution utilisée ensuite par WebView, ni contrôler uniformément les redirections, les liens ouverts depuis la page et les sous-ressources. Elle ne constitue donc **pas une protection complète contre le DNS rebinding** et ne remplace pas un pare-feu système ou un proxy réseau appliquant la politique à chaque requête.

## Extensions

La compatibilité est différente selon le moteur :

| Plateforme | Formats et limites |
|---|---|
| Android — GeckoView | WebExtensions Firefox et modules XPI pris en charge par GeckoView, avec contrôle des autorisations. |
| Windows — WebView2 | Extensions Chromium Manifest V3 depuis un dossier décompressé ou une archive ZIP. Les CRX et XPI ne sont pas importés directement. |
| iOS — WKWebView | Scripts utilisateurs .js, listes de règles WebKit et sous-ensemble statique de scripts de contenu convertis depuis ZIP. Les services d'arrière-plan, API privilégiées, fenêtres contextuelles et extensions Firefox/Chromium complètes ne sont pas pris en charge. |

Les extensions tierces sont réservées à l'espace standard ; elles ne sont pas injectées dans les onglets StrasseVault. Le filtre Shield intégré reste actif dans le coffre. Sur Windows, WebView2 ne fournit pas toutes les interfaces natives d'un navigateur complet pour les boutons et fenêtres contextuelles d'extensions.

## Limites par plateforme

Les moteurs ne proposent pas les mêmes API. Certaines fonctions de WebKit sur iOS, les options de démarrage de WebView2 sur Windows et les API d'extensions sur mobile sont donc limitées ou différentes. Les builds automatisés valident la compilation et les tests logiciels, mais ne remplacent pas une validation manuelle sur chaque modèle d'appareil et chaque version du système.

## Aide et signalement

- [Signaler un bug](https://github.com/Pyramid888/StrasseBrowser/issues/new)
- [Consulter les problèmes connus](https://github.com/Pyramid888/StrasseBrowser/issues)
- [Consulter le dépôt](https://github.com/Pyramid888/StrasseBrowser)

Lors d'un signalement, indiquez l'appareil, la version du système, la version de StrasseBrowser et les étapes pour reproduire le problème. Ne publiez jamais de mot de passe, de phrase secrète, de jeton ou de clé privée.

## Logiciels tiers

StrasseBrowser s'appuie notamment sur Flutter, GeckoView, WebKit, WebView2 et plusieurs bibliothèques tierces. Chaque composant reste soumis à sa propre licence. Consultez les fichiers du dépôt et les licences des dépendances pour connaître les conditions applicables.

Copyright (c) Pyramid888. All rights reserved.
