# Windows WebView2, confidentialité et stockage

## Architecture des moteurs

BrowserEngineController
- Android → MobileNativeEngine → GeckoView natif
- iOS → MobileNativeEngine → WKWebView natif
- Windows → WebView2WindowsEngine → Microsoft Edge WebView2 Runtime

lib/engine/browser_engine_controller.dart reste le contrat unique utilisé par les vues et la gestion des onglets. engine_factory.dart choisit l'implémentation au démarrage. Les widgets Flutter des onglets, menus et panneaux partagés ne dépendent donc pas du moteur Windows.

WebView2 conserve une instance native par onglet avec InAppWebViewKeepAlive, afin qu'un changement d'onglet ou de panneau Flutter ne recrée pas la page. Les identifiants de conteneur utilisent des dossiers de données distincts ; les onglets secrets ont un environnement éphémère séparé. Les extensions XPI Gecko ne sont pas prises en charge sur Windows avec ce moteur.

## Configuration de confidentialité WebView2

L'environnement Windows utilise un userDataFolder placé dans le dossier privé de données de PyramidBrowser, jamais dans le profil Edge de l'utilisateur. exclusiveUserDataFolderAccess évite qu'un autre processus WebView2 partage cet environnement. Le SSO Microsoft via le compte Windows est désactivé.

Paramètres appliqués par WebView2WindowsEngine :

- reputationCheckingRequired: false désactive le contrôle SmartScreen pour les WebView2 de cet environnement. Cela réduit une protection contre les sites d'hameçonnage et les téléchargements malveillants.
- isCustomCrashReportingEnabled: true empêche l'envoi des données d'incident au point de terminaison Microsoft. La documentation Microsoft décrit explicitement ce comportement.
- enableTrackingPrevention: true active la prévention du suivi intégrée à WebView2.
- Les extensions du navigateur sont désactivées.
- Les arguments de démarrage réduisent les services de fond, la synchronisation, les mises à jour de composants, le rapport de crash Chromium et SmartScreen :
  --disable-background-networking --disable-features=msSmartScreenProtection,msSmartScreenProtectionForTrustedDownloads --disable-crash-reporter --disable-component-update --disable-sync --disable-domain-reliability --disable-breakpad --disable-default-apps --no-first-run

Ces arguments sont des interrupteurs du processus Chromium, pas une garantie contractuelle de suppression de toutes les connexions du runtime.

### Limite importante : zéro trafic Microsoft absolu

WebView2 est un composant Windows/Edge. Microsoft indique qu'il collecte des données de diagnostic facultatives et obligatoires ; les données obligatoires nécessaires à la sécurité, aux performances et à la fiabilité continuent même lorsque le réglage de diagnostic Windows est désactivé. L'application peut désactiver SmartScreen et empêcher l'envoi des dumps de crash par les API ci-dessus, mais elle ne peut pas garantir qu'aucune donnée ne sera jamais envoyée à Microsoft par le runtime ou Windows.

Pour réduire les diagnostics facultatifs au niveau de Windows, l'utilisateur peut consulter Paramètres → Confidentialité et sécurité → Diagnostics et commentaires. Les données de diagnostic obligatoires du système ne sont pas désactivables par ce réglage.

Le runtime WebView2 reste requis. Il est intégré à Windows 11 dans la plupart des installations ; sur Windows 10, il peut devoir être installé séparément. Si aucun runtime compatible n'est trouvé, PyramidBrowser affiche une erreur claire au lieu de lancer Firefox ou Marionette.

## Filtrage réseau

Avant de rendre une ressource, shouldInterceptRequest vérifie :
- les domaines de télémétrie WebView/Microsoft explicitement listés dans WebView2WindowsEngine ;
- les domaines et motifs fournis par les listes anti-publicité/anti-traqueurs chargées par PyramidBrowser.

Les navigations de premier niveau vers les domaines bloqués sont également annulées. Les requêtes bloquées renvoient une réponse locale 403 vide et émettent un événement TrackersBlocked.

Ce filtrage concerne les requêtes observées par l'événement réseau WebView2. Il ne constitue pas un pare-feu système et ne garantit pas de filtrer tout trafic du runtime, de Windows, les protocoles hors WebResourceRequested ou les connexions directes déclenchées par d'autres processus.

## Chiffrement local

- La clé maître aléatoire de 256 bits est conservée dans flutter_secure_storage (Keychain sur iOS, stockage sécurisé Android, mécanisme sécurisé Windows).
- Les champs sensibles des repositories sont chiffrés en AES-256-GCM : favoris, historique, mots de passe, données de remplissage automatique, collections, notes, téléchargements, applications web, permissions et réglages.
- La session des onglets dans SharedPreferences est chiffrée en AES-256-GCM. Les valeurs existantes non préfixées restent lisibles pour préserver la migration.
- La base Drift mobile utilise SQLCipher en plus du chiffrement de champs.
- Sous Windows, la base SQLite utilise le chiffrement AES-GCM champ par champ ; le fichier SQLite lui-même n'est pas un conteneur SQLCipher.
- Le profil WebView2 Windows, qui contient notamment cookies, identifiants de session, Local Storage et IndexedDB, est compressé puis chiffré en AES-256-GCM lors de la fermeture normale. Les caches, dossiers de crash, fichiers temporaires et fichiers de verrouillage sont exclus. Au prochain lancement, un dossier laissé en clair après un arrêt brutal est repris et chiffré avant restauration.
- Le mode secret crée un dossier WebView2 temporaire par onglet et le supprime à la fermeture de l'onglet.

### Limites du chiffrement du moteur

WebView2 doit accéder à son dossier de profil en clair pendant que le navigateur tourne ; le chiffrement du profil est donc appliqué au repos lors de la fermeture normale, pas à chaque écriture du runtime. Après un arrêt brutal ou une coupure de courant, le dossier peut rester en clair jusqu'au lancement suivant. Les cookies internes de GeckoView et WKWebView restent gérés par les API natives et le bac à sable de chaque système : PyramidBrowser ne les ré-encode pas individuellement en AES sans remplacer ces stockages natifs. Le chiffrement des fichiers de l'appareil dépend également de la protection du système et du verrouillage de l'appareil.

Les fichiers téléchargés sont écrits à l'emplacement choisi par l'utilisateur et ne sont pas chiffrés automatiquement par le navigateur.

## Vérifications avant publication

1. Vérifier la présence d'un runtime WebView2 pris en charge sur Windows.
2. Tester la création, le changement, la fermeture et la restauration de plusieurs onglets et de deux conteneurs distincts.
3. Vérifier qu'un onglet secret ne partage pas les cookies du profil normal et que son dossier est supprimé à sa fermeture.
4. Capturer les requêtes WebResourceRequested pendant le chargement de pages de test afin de confirmer les blocages.
5. Fermer normalement l'application et vérifier que webview2-profile est supprimé et que le fichier .pvlt chiffré existe.
6. Rouvrir l'application et vérifier la restauration des cookies et sessions.
7. Compiler et tester l'APK Android, l'IPA iOS et l'installateur Windows. L'IPA GitHub Actions est non signé ; une signature est nécessaire pour une installation iOS classique.
