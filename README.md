# StrasseBrowser

**StrasseBrowser** est un navigateur web multiplateforme conçu pour réunir navigation, personnalisation et outils de confidentialité dans une seule application.

- **Android** — moteur GeckoView
- **iOS** — moteur WKWebView
- **Windows** — moteur Microsoft Edge WebView2

L'interface s'adapte aux appareils mobiles et aux ordinateurs. Le projet est développé par **Pyramid888**.

## Fonctionnalités

| Catégorie | Fonctionnalités |
|---|---|
| Navigation | Barre d'adresse, suggestions, plusieurs moteurs de recherche et navigation par onglets |
| Organisation | Groupes d'onglets, onglets épinglés, restauration de session, profils et conteneurs séparés |
| Personnalisation | Thèmes, couleurs, barre d'outils et menus configurables, raccourcis clavier sur ordinateur |
| Lecture | Mode Lecteur, lecture à voix haute, traduction de pages et outils vidéo |
| Productivité | Favoris, historique, téléchargements, collections, notes, impression et export PDF |
| Confidentialité | Blocage des publicités et traqueurs, navigation HTTPS, protections contre le pistage et mode Secret |
| Données | Gestionnaire de mots de passe, remplissage assisté et synchronisation chiffrée |
| Extensions et outils | Extensions Gecko sur Android, scripts et règles sur iOS, outils de développement selon la plateforme |

### Disponibilité par plateforme

| Fonctionnalité | Android | iOS | Windows |
|---|:---:|:---:|:---:|
| Navigation et onglets | Oui | Oui | Oui |
| Groupes d'onglets | Oui | Oui | Oui |
| Onglets verticaux | — | — | Oui |
| Profils et conteneurs | Oui | Partiel | Oui |
| Mode Lecteur et lecture à voix haute | Oui | Oui | Oui |
| Picture-in-Picture | Oui | Oui | Oui |
| Traduction de pages | Oui | Oui | Oui |
| Favoris, historique et téléchargements | Oui | Oui | Oui |
| Synchronisation chiffrée | Oui | Oui | Oui |
| Extensions Gecko (.xpi) | Oui | — | — |
| Scripts et règles personnalisés | — | Oui | — |

La disponibilité de certaines fonctions dépend du système, de sa version et des capacités du moteur web utilisé.

## Télécharger

Les fichiers générés par les workflows sont disponibles dans les artefacts de chaque exécution GitHub Actions ou Codemagic.

| Plateforme | Paquet | Informations |
|---|---|---|
| Android | APK | Installation sur un appareil Android compatible |
| iOS | IPA | L'IPA non signé nécessite une méthode de signature et d'installation compatible |
| Windows | Installeur EXE | Installation utilisateur avec raccourcis |
| Windows | ZIP portable | Dossier de l'application à extraire avant lancement |

Pour récupérer un fichier depuis GitHub : ouvrez **Actions**, sélectionnez une exécution terminée, puis téléchargez l'artefact correspondant dans la section **Artifacts**.

## Configuration de Google OAuth

Les identifiants d'application sont conservés pour rester compatibles avec les clients OAuth existants.

| Plateforme | Identifiant |
|---|---|
| Android — application ID | `com.pyramid.browser` |
| iOS — bundle identifier | `com.pyramid.browser` |

### Android

1. Ouvrez votre projet dans [Google Cloud Console](https://console.cloud.google.com/).
2. Dans **Google Auth Platform** ou **APIs & Services → Credentials**, créez ou modifiez un client OAuth de type **Android**.
3. Renseignez le nom de package `com.pyramid.browser`.
4. Ajoutez l'empreinte SHA-1 correspondant à la signature de l'application.
5. Pour obtenir l'empreinte utilisée par le workflow Android, téléchargez l'artefact `StrasseBrowser-Google-OAuth-SHA1` ou consultez le résumé de l'exécution GitHub Actions.

Si vous changez de clé de signature, ajoutez également la nouvelle empreinte SHA-1 dans Google Cloud.

### iOS

Créez ou modifiez un client OAuth de type **iOS** et utilisez le bundle identifier `com.pyramid.browser`. La signature et les profils de provisionnement Apple restent nécessaires pour distribuer une application iOS signée.

## Compiler le projet

### Prérequis

- Flutter stable et Dart
- Python 3
- Android Studio et Android SDK pour Android
- Xcode et CocoaPods sur macOS pour iOS
- Visual Studio avec les outils de développement Desktop en C++ pour Windows

### Préparation

Depuis la racine du dépôt :

```bash
flutter create --org com.pyramid --project-name pyramid_browser --platforms=android,ios,windows .
python scripts/set_ios_bundle_identifier.py
python -m pip install Pillow
python scripts/generate_platform_icons.py
flutter pub get
python scripts/patch_android_plugin_compile_sdk.py
dart run build_runner build --delete-conflicting-outputs
```

Le script `set_ios_bundle_identifier.py` conserve le bundle identifier iOS `com.pyramid.browser` après la génération des fichiers Xcode par Flutter.

### Générer les applications

```bash
# Android
flutter build apk --release

# Windows
flutter build windows --release

# iOS — nécessite un environnement macOS et une configuration de signature adaptée
flutter build ipa --release
```

Pour créer l'installeur Windows, le projet utilise Inno Setup et le script `installer/windows/StrasseBrowser.iss`.

Les workflows Codemagic fournissent également des configurations dédiées à Android, à l'IPA iOS non signé, à l'IPA iOS signé et à Windows.

## Architecture

| Dossier | Rôle |
|---|---|
| `lib/core` | Constantes, thèmes et utilitaires |
| `lib/data` | Base de données locale, modèles et dépôts |
| `lib/data/strasse_vault.dart` | Chiffrement et protection des données locales |
| `lib/engine` | Intégration des moteurs web natifs |
| `lib/services` | Téléchargements, synchronisation, traduction, lecture et confidentialité |
| `lib/state` | État applicatif et gestion des services |
| `lib/ui` | Interfaces mobiles, bureau et composants partagés |
| `android` | Intégration Android et GeckoView |
| `packages/pyramid_webkit` | Plugin iOS basé sur WKWebView |
| `windows` | Intégration Windows et WebView2 |
| `assets` | Icônes, traductions et ressources embarquées |
| `tools` | Services complémentaires auto-hébergeables |

## Services complémentaires

Le dossier `tools/` contient notamment :

- `sync_server.py` — serveur de synchronisation et de transfert de données chiffrées.
- `docker-compose.yml` — configuration des services complémentaires, dont LibreTranslate.

La traduction et la synchronisation peuvent être configurées depuis les paramètres de l'application. La synchronisation nécessite un serveur compatible et une phrase secrète commune aux appareils concernés.

## Confidentialité

StrasseBrowser privilégie le stockage local et propose un coffre chiffré pour protéger les données prises en charge par l'application. La synchronisation est conçue pour transmettre des données chiffrées au serveur, qui n'a pas besoin de connaître leur contenu en clair.

Les moteurs web et les systèmes d'exploitation conservent leurs propres mécanismes, limites et traitements. Certaines fonctions de confidentialité dépendent donc de la plateforme et ne peuvent pas neutraliser tous les traitements du système ou des sites visités.

Consultez les documents du dossier `docs/` pour les informations techniques et les choix de conception.

## Signaler un problème et contribuer

Les rapports de bugs, suggestions et propositions d'amélioration sont les bienvenus.

- [Ouvrir un rapport de bug](https://github.com/Pyramid888/StrasseBrowser/issues/new)
- [Consulter les problèmes existants](https://github.com/Pyramid888/StrasseBrowser/issues)
- [Parcourir le code source](https://github.com/Pyramid888/StrasseBrowser)

Pour faciliter le traitement d'un problème, indiquez la plateforme concernée, sa version, les étapes permettant de reproduire le problème et, si possible, les journaux utiles. Évitez de publier des informations personnelles, des jetons ou des clés privées.

## Dépendances et licences

StrasseBrowser s'appuie sur des projets tiers, notamment Flutter, GeckoView, WebKit, WebView2 et plusieurs bibliothèques Dart. Chaque dépendance reste soumise à sa propre licence.

Aucun fichier de licence général n'étant fourni à la racine de ce dépôt, ne présumez pas que le code du projet peut être réutilisé ou redistribué librement.