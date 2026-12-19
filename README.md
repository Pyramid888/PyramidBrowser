# PyramidBrowser

Navigateur axé sur la vie privée : **Android** (GeckoView), **iOS** (WKWebView), **Windows** (Microsoft Edge WebView2).
Interface mobile inspirée de Samsung Internet, interface bureau inspirée de Firefox (thème violet). Nom, logo et code originaux.
Interface en **français, anglais, espagnol, allemand, italien, portugais** (+ traduction automatique des pages).

## Compiler avec Codemagic (APK / IPA / EXE)
1. Poussez ce dossier tel quel sur GitHub.
2. Codemagic → *Add application* → dépôt → **Flutter App** → *Use codemagic.yaml*.
3. Lancez le workflow : `android-apk`, `ios-ipa-unsigned` (sideloading), `ios-ipa-appstore` (signé, TestFlight), `windows-exe`.
Chaque workflow lance `flutter create .` (non destructif), `flutter pub get`, puis `dart run build_runner build` (code Drift).

## GitHub Actions (APK / IPA / installateur Windows)
The `Build PyramidBrowser` workflow runs automatically on pushes to `main` and can also be started manually from the Actions tab. It publishes Android APKs, an unsigned iOS IPA, a Windows x64 setup installer (`.exe`) and a portable Windows ZIP.

The Android job patches cached Flutter plugin Gradle files to compile against SDK 36. It signs release APKs with one cached keystore so the fingerprint shown in the Actions summary is exactly the fingerprint used by those APKs.\n\nAfter an Android run, download the artifact `PyramidBrowser-Google-OAuth-SHA1` or copy the SHA-1 shown in the run summary. Create the Android OAuth client in Google Cloud with package name `com.pyramid.browser` and that exact release signing SHA-1. The workflow keeps one signing keystore and uses it for both the fingerprint report and the release APKs. If you later switch to a Play App Signing or your own release keystore, register that certificate's SHA-1 as well.

The Android application ID and iOS bundle identifier are both `com.pyramid.browser`. The iOS artifact is unsigned and needs Apple signing assets before installation or App Store distribution. The Windows artifact `PyramidBrowser-Windows-Installer` is a per-user Inno Setup installer that includes the full Flutter runtime and creates Start Menu shortcuts; the portable ZIP is retained as a fallback.

## Compiler en local
```bash
flutter create --org com.pyramid --project-name pyramid_browser --platforms=android,ios,windows .
python -m pip install Pillow
python scripts/generate_platform_icons.py
flutter pub get
python scripts/patch_android_plugin_compile_sdk.py
dart run build_runner build
flutter run
```
Si `flutter create` génère des `*.gradle.kts` côté Android, supprimez-les (le projet utilise les `build.gradle` Groovy). L'identifiant Android/iOS est `com.pyramid.browser`.

## Fonctions
| Domaine | Fonctions | Android | iOS | Windows |
|---|---|---|---|---|
| Navigation | Omnibox + suggestions (historique, favoris, moteur), 6 moteurs de recherche | ✔ | ✔ | ✔ |
| Onglets | ouvrir/fermer/réorganiser (glisser), épingler, couper le son, rouvrir un onglet fermé, restauration de session | ✔ | ✔ | ✔ |
| | groupes colorés nommés et repliables | ✔ | ✔ | ✔ |
| | onglets verticaux | — | — | ✔ |
| | écran partagé (deux pages côte à côte) | ✔ | ✔ | ✘ (non exposé par le shell bureau actuel) |
| | onglets en veille (libère la RAM, minuterie réglable) | ✔ | ✔ | ✔ |
| | conteneurs multi-comptes par onglet, profils locaux séparés | ✔ | ✔ (conteneurs : iOS 17+) | ✔ |
| Interface | barre d'adresse + barre d'outils en bas, menu en grille, barre d'outils et menus **personnalisables** (mobile et PC) | ✔ | ✔ | ✔ (PC) |
| | thèmes de couleur, AMOLED, raccourcis clavier éditables, panneau latéral (favoris, historique, notes, collections) | thèmes | thèmes | ✔ |
| | zoom, recherche dans la page (compteur), export PDF, impression | ✔ | ✔ | ✔ |
| | applications web installables (mode application + raccourci) | ✔ | liste interne | ✔ (raccourci `.lnk`) |
| Lecture | mode Lecteur (Mozilla Readability, police/taille/largeur/fond), lecture à voix haute, masquage manuel d'éléments (mémorisé par site) | ✔ | ✔ | ✔ |
| | mode sombre forcé intelligent, assistant vidéo (gestes luminosité/volume/avance/vitesse) | ✔ | ✔ | sombre ✔ / gestes tactiles |
| | Picture-in-Picture | fenêtre flottante | ✔ | à valider sur WebView2 |
| | traduction de page (serveur LibreTranslate auto-hébergé, détection de langue, proposition automatique) | ✔ | ✔ | ✔ |
| | recherche visuelle (texte sélectionné, images → TinEye/Yandex/Bing/Lens) | ✔ | ✔ | ✔ |
| | collections locales (liens, extraits, images) | ✔ | ✔ | ✔ |
| Données | favoris (dossiers, import/export HTML), historique groupé par date, téléchargements (pause/reprise/vitesse/ETA) | ✔ | ✔ | ✔ |
| | mots de passe + adresses + cartes chiffrés (SQLCipher / AES-GCM), remplissage et enregistrement assistés | ✔ | ✔ | ✔ |
| | synchronisation chiffrée de bout en bout (favoris, mots de passe, notes, onglets) + Drop (liens, notes, fichiers) | ✔ | ✔ | ✔ |
| Vie privée | bloqueur EasyList/EasyPrivacy, anti-fingerprinting, HTTPS-only, DoH, Broyeur, mode Secret biométrique | DoH ✔ | DoH ✘ | ✔ |
| | autorisations par site (caméra, micro, position, notifications, pop-ups), politique de cookies | ✔ | caméra/micro | ✔ |
| Technique | extensions : `.xpi` Gecko (Android), scripts `.js`/règles `.json`/`.zip` (iOS) | ✔ | partiel | ✘ (XPI non pris en charge) |
| | DevTools : WebView2/Chromium sous Windows (si activés), débogage distant Android, Web Inspector iOS + console intégrée (eruda) | ✔ | ✔ | ✔ |

## Services auto-hébergés (`tools/`)
- `sync_server.py` : serveur de synchronisation / Drop (aucune dépendance). Le serveur ne voit que des blobs chiffrés.
- `docker-compose.yml` : LibreTranslate (traduction locale) + serveur de synchronisation.
Dans l'application : Paramètres → *Traduction* (URL du serveur) et *Synchronisation chiffrée* (URL, phrase secrète identique sur tous les appareils).

## Architecture
```
lib/core        constantes, thèmes, utilitaires
lib/data        Drift + SQLCipher, dépôts (favoris, historique, mots de passe, collections, notes, permissions…)
lib/engine      BrowserEngineController ; mobile_native_engine (GeckoView Android / WKWebView iOS) ; windows/webview2_windows_engine (WebView2)
lib/services    adblock, téléchargements, PageTools (reader, traduction, picker, vidéo…), sync, tts, i18n, profils
lib/state       Riverpod : réglages, onglets/groupes/veille/split, services par profil
lib/ui          shared (actions, panneaux, bandeaux), mobile, desktop
android/…/kotlin   PyramidEngine.kt (GeckoView, extensions, prompts, permissions, PiP, notifications, pont JS)
android/…/assets   extension « Pyramid Shield » (EasyList + pont d'évaluation JS)
packages/pyramid_webkit   plugin Swift (WKWebView, règles de blocage, scripts, PDF, permissions)
assets/js, assets/vendor  scripts embarqués ; Readability (Apache-2.0) et eruda (MIT)
assets/i18n     traductions (en, es, de, it, pt) ; le français est la langue source
```

## Limites connues
- **Ce projet n'a jamais été compilé ni exécuté** (aucun SDK Flutter/Android/Xcode/Visual Studio dans l'environnement de génération).
  Seule la syntaxe Dart, Kotlin et Swift a été vérifiée par un analyseur. Prévoyez des erreurs de compilation et d'API
  (GeckoView 149, win32, Swift) à corriger au fil des builds Codemagic.
- **Windows** : WebView2 est intégré dans la fenêtre Flutter et utilise un profil PyramidBrowser isolé. Les profils persistants sont chiffrés à la fermeture normale ; XPI Gecko non pris en charge. La télémétrie obligatoire du runtime Windows/WebView2 ne peut pas être totalement désactivée. Voir `docs/WEBVIEW2-PRIVACY.md`.
- **iOS** : pas de DoH (profil système requis), compteur de traqueurs estimé, extensions limitées aux scripts et règles ; navigateur par défaut = entitlement Apple.
- **Android** : le zoom par onglet utilise le facteur de police global de GeckoView ; la console eruda ne voit pas la console de la page (monde isolé des extensions).
- **Traduction** : nécessite votre propre serveur LibreTranslate (aucun service tiers n'est imposé).
- Les chaînes dynamiques (avec valeurs insérées) et les info-bulles restent en français ; ~300 libellés statiques sont traduits.
