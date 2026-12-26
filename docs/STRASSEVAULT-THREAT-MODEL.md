# StrasseVault — modèle de menace et défense en profondeur

**État du document :** conception défensive et limites connues du code. Ce document n'est ni une certification ni un audit d'intrusion indépendant.

## 1. Objectif et périmètre

StrasseVault protège les données locales de StrasseBrowser au repos, après verrouillage et pendant les transitions entre profils. Il ajoute une enveloppe cryptographique autour des clés, une base SQLCipher, le chiffrement des préférences et le scellement de certains fichiers.

Il ne peut pas rendre un processus compromis incapable de lire les données qu'il utilise. Pendant une session, le moteur doit recevoir les URL, le contenu des pages et les cookies en clair. Le système d'exploitation doit donc rester la frontière de sécurité contre une compromission du renderer.

## 2. Modèle de clés actuel

Le format v2 utilise :
- une clé de données de 256 bits, aléatoire ;
- une clé dérivée de la phrase secrète avec Argon2id (64 Mio, 3 passes, parallélisme 1) ;
- un secret aléatoire indépendant stocké dans le stockage natif sécurisé ;
- une combinaison HMAC-SHA-256 séparée par domaine, puis AES-256-GCM avec données associées versionnées pour envelopper la clé de données.

La base est protégée par SQLCipher pendant son utilisation et son fichier est scellé par StrasseVault lors du verrouillage propre. Les préférences applicatives passent par StrasseVaultPreferences, qui chiffre les clés logiques et les valeurs. Les fichiers téléchargés contrôlés par l'application sont déplacés dans un répertoire privé et scellés au verrouillage.

### Protection des secrets par plateforme

| Plateforme | Stockage du secret local | Authentification supplémentaire | Limites |
|---|---|---|---|
| Android | flutter_secure_storage 10, Android Keystore et chiffrement authentifié. Quand l'option biométrique est activée, le secret passe par AndroidOptions.biometric(enforceBiometrics: true). | La lecture du secret est protégée par l'authentification de l'appareil configurée par Android. | Keystore peut être matériellement adossé à TEE/StrongBox, mais cela dépend du modèle et du système. La documentation du plugin indique une contrainte stricte à partir d'Android 9. |
| iOS | Keychain ; quand l'option biométrique est activée, IOSOptions useSecureEnclave + userPresence est demandé. Le script de build configure les entitlements Keychain Sharing pour Debug, Profile et Release ainsi que NSFaceIDUsageDescription. | Face ID, Touch ID ou code de l'appareil selon la politique Keychain. | Secure Enclave est utilisé lorsqu'il est disponible ; le plugin peut retomber sur Keychain avec les mêmes contrôles d'accès si ce matériel n'est pas disponible. |
| Windows | flutter_secure_storage Windows : valeur AES-GCM conservée dans un fichier applicatif, avec clé de chiffrement protégée par Windows Credential Manager. | Windows Hello est demandé par local_auth avant le déverrouillage lorsque l'option est activée. | Le contrôle Windows Hello est un contrôle d'interface/application ; le backend Windows ne lie pas cryptographiquement le fichier de clé à la biométrie comme le fait Keychain/Secure Enclave sur iOS ou l'option biométrique Android. Ce n'est pas une enclave TPM garantie. |

La phrase secrète reste nécessaire en plus de l'authentification locale. La biométrie n'est pas utilisée comme matériau de dérivation Argon2id et ne remplace pas le secret de l'utilisateur.

**Migration :** le coffre v1 est lu avec son ancien format puis ré-enveloppé en v2 au premier déverrouillage réussi. La migration du stockage Android v9 vers flutter_secure_storage 10 doit être vérifiée sur un appareil possédant déjà une installation réelle avant publication. Sur iOS, Keychain Sharing et un profil de signature autorisant les entitlements sont nécessaires pour utiliser Secure Enclave ; l'IPA de CI est non signé et doit être signé avec un profil compatible pour activer cette capacité sur appareil.

## 3. Données couvertes et état des caches

| Surface | Protection actuelle | Limite restante |
|---|---|---|
| Historique, favoris, mots de passe, notes, collections, permissions et statistiques | Tables SQLCipher et chiffrement de champs | Les pages et données consultées sont présentes en mémoire pendant l'utilisation. |
| Paramètres et état de session/onglets | StrasseVaultPreferences : noms de clés et valeurs chiffrés | Les préférences propres à certains plugins tiers, au runtime natif ou au système ne sont pas toutes sous cet adaptateur. |
| Téléchargements et fichiers partiels | Répertoire privé, chiffrement au verrouillage, récupération des fichiers temporaires | Le fichier téléchargé est nécessairement en clair pendant sa création et son ouverture. |
| Cache et données de sites Android | GeckoView utilise des sessions privées ; le stockage de sites n'est pas conservé comme un profil de navigation persistant | Le moteur traite les réponses réseau en mémoire ; cela ne signifie pas que chaque buffer interne du processus est effacé physiquement. |
| Cache et données de sites iOS | WKWebsiteDataStore non persistant pour les vues de navigation | Données éphémères pendant la session ; les diagnostics et caches du système restent sous iOS. |
| Profil Windows WebView2 | Profil séparé, dossier utilisateur exclusif, extensions du runtime désactivées, archive chiffrée à l'arrêt propre | WebView2 exige un dossier en clair pendant son fonctionnement. Un arrêt brutal peut laisser ce profil en clair jusqu'au prochain démarrage et à sa récupération. |
| Fichiers d'extensions WebKit iOS | Scellement StrasseVault des scripts/règles enregistrés par le plugin local | Les scripts actifs sont chargés en mémoire. Les extensions Gecko Android restent dans le sandbox de l'application et le chiffrement du stockage Android, pas dans le format de fichiers StrasseVault. |
| Clés OAuth et secrets de synchronisation gérés par l'application | Stockage sécurisé natif ; certains secrets enveloppés une seconde fois | Les SDK d'identité peuvent avoir leurs propres caches et journaux natifs. |

Le terme « toutes les données » ne peut donc pas être garanti pour chaque octet temporaire créé par Flutter, les moteurs, les pilotes, le système, le fichier d'échange, les dumps, les snapshots, les sauvegardes ou les plugins tiers. Le code chiffre les surfaces applicatives contrôlées et documente les surfaces qui restent gérées par l'OS ou le moteur.

## 4. Défense en profondeur par moteur

### Android — GeckoView

Mesures dans le code :
- sessions usePrivateMode(true) et Content Blocking Strict ;
- accès de fichiers locaux refusé dans le délégué de navigation (file:, content: et schémas actifs refusés) ;
- HTTPS-only respecté par les réglages Gecko ;
- about:config et le débogage distant désactivés dans les builds de production ;
- télémétrie facultative, Health Report, études et demandes Crash Pull désactivés ;
- permissions d'extensions tierces refusées par défaut jusqu'à ce qu'une interface de consentement granulaire soit disponible.

Limite : les processus de rendu, le sandbox Gecko et l'isolation Fission sont gérés par GeckoView et Android. Dart ne peut ni remplacer le sandbox Android ni corriger une faille noyau/renderer.

### iOS — WKWebView

Mesures dans le code :
- WKWebsiteDataStore.nonPersistent() ;
- inspection distante désactivée ;
- pont de messages pyramid placé dans un WKContentWorld séparé du monde JavaScript de la page ;
- contrôles de l'origine et du cadre principal sur les messages ;
- navigation locale file:/content: et schémas JavaScript refusés ;
- fichiers applicatifs protégés avec FileProtectionType.complete.

Limite : le processus de contenu, l'IPC WebKit, les politiques ATS et le sandbox sont des fonctions d'iOS. StrasseBrowser ne peut pas désactiver les diagnostics système ni garantir que le système n'enregistre aucun événement.

### Windows — WebView2

Mesures dans le code :
- dossier de profil séparé avec accès exclusif ;
- allowSingleSignOnUsingOSPrimaryAccount=false ;
- extensions du runtime désactivées ;
- accès file:, content: et schémas internes refusés par les réglages et le contrôle de navigation ;
- inspection distante désactivée ;
- tracking prevention activée ;
- SmartScreen de réputation désactivé (reputationCheckingRequired=false) pour éviter les requêtes facultatives de réputation vers Microsoft ;
- isCustomCrashReportingEnabled=true pour empêcher WebView2 de téléverser les données de crash à Microsoft.

Limites : WebView2 collecte des diagnostics requis pour performance et fiabilité même quand les paramètres de diagnostic facultatifs de Windows sont désactivés. Le code Flutter n'a pas de contrôle sur tous les processus, services et composants Windows. La désactivation de SmartScreen réduit la protection contre l'hameçonnage et les téléchargements dangereux ; l'application l'indique à l'utilisateur. Il n'existe pas d'argument Chromium documenté qui garantisse l'arrêt de tous les diagnostics internes du runtime.

## 5. Les cinq surfaces d'attaque prioritaires

### 1. Pont JavaScript natif trop permissif
Un pont accessible depuis le monde de la page peut être invoqué par un script injecté ou une faille XSS. Le pont WKWebKit a été déplacé dans un monde de contenu séparé et ses messages sont filtrés. Les ponts natifs Android doivent rester limités à des fonctions non privilégiées et valider chaque origine et argument.

### 2. Navigation file://, content:// et schémas actifs
Une page locale avec JavaScript peut exposer des fichiers privés si les réglages de WebView donnent accès au système de fichiers. Les navigateurs doivent bloquer ces schémas dans la navigation distante et ne pas activer les accès universels aux fichiers. StrasseBrowser les refuse désormais dans les navigateurs natifs.

### 3. Permissions d'extensions automatiques
Une extension peut demander un accès à tous les sites, aux onglets, aux données privées ou à des données techniques. L'ancienne configuration Gecko acceptait automatiquement ces permissions ; les demandes d'extensions sont maintenant refusées par défaut. Cela restreint temporairement l'installation d'extensions tierces jusqu'à l'ajout d'un écran de consentement détaillé.

### 4. Données au repos non chiffrées ou temporaires
Une base SQLite standard, un fichier de téléchargement, un profil WebView2, un fichier temporaire, un cache disque ou un export peut révéler l'historique et les sessions. SQLCipher, le scellement AES-GCM, les répertoires privés, la récupération après crash et le nettoyage des fichiers orphelins réduisent ce risque. WebView2 doit toutefois conserver son profil actif en clair.

### 5. Compromission du renderer et fuite mémoire
Une vulnérabilité du moteur peut permettre d'exécuter du code dans le processus de rendu ou, plus gravement, d'atteindre le processus navigateur. Une fois StrasseVault déverrouillé, la clé et les données lues sont accessibles au processus autorisé. Dart ne peut pas empêcher un processus compromis, un administrateur ou le noyau de lire sa mémoire. Les buffers contrôlés sont effacés au mieux, mais le garbage collector, les copies natives, les pages mémoire et les dumps empêchent une garantie d'effacement total.

## 6. Télémétrie et rapports

| Fournisseur | Mesures applicatives | Ce qui reste hors du contrôle de StrasseBrowser |
|---|---|---|
| Mozilla | Préférences Gecko de collecte facultative et demandes Crash Pull désactivées ; aucun appel applicatif au service Socorro | Les comportements internes du runtime et ceux d'Android ne peuvent pas être neutralisés par un filtre Dart. |
| Microsoft | SmartScreen facultatif désactivé ; rapports de crash WebView2 désactivés via son API dédiée | WebView2 annonce collecter des diagnostics requis de performance/fiabilité, indépendamment du réglage Windows de diagnostic facultatif. |
| Apple | Aucun collecteur MetricKit ajouté ; WebKit éphémère ; pas d'envoi applicatif vers un service de diagnostics Apple | iOS contrôle ses diagnostics système et les données système. L'application ne les contourne pas. |

Le filtre de requêtes WebView2 agit sur les ressources Web interceptées par le contrôle. Il ne voit pas nécessairement les communications du runtime, de Windows, de GeckoView, de WebKit ou des services système. Un pare-feu complet au niveau de l'appareil nécessiterait des mécanismes OS spécifiques : Android VPNService, iOS Network Extension avec entitlements et Windows Filtering Platform. Un filtre Dart n'est pas un pare-feu système multiplateforme.

Le droit européen n'impose pas de manière générale à un navigateur tiers d'envoyer ses propres rapports d'analyse à Mozilla, Microsoft ou Apple. Les diagnostics et traitements du système sont distincts et restent gouvernés par l'OS, les contrats de plateforme et les réglages de l'utilisateur. Cette section n'est pas un avis juridique.

## 7. Limites explicites

1. **Pas d'inviolabilité absolue :** une faille de sandbox escape, de noyau ou du processus hôte reste possible.
2. **Pas de chiffrement de la RAM :** le rendu exige des données déchiffrées pendant l'utilisation.
3. **Pas de garantie hardware universelle :** Android Keystore peut utiliser TEE/StrongBox selon le matériel ; iOS Secure Enclave est demandé mais peut être indisponible ; Windows Credential Manager n'est pas un TPM garanti.
4. **Pas d'effacement physique garanti :** delete, écrasement logique, SSD, snapshots et sauvegardes ont des propriétés différentes.
5. **Pas de zéro-traffic OS garanti :** les diagnostics requis WebView2, les services système et les runtimes natifs restent hors du filtre réseau Dart.

## 8. Vérifications avant publication

- Compiler Android, iOS et Windows après chaque modification des options de stockage natif.
- Tester la migration v1 vers v2 sur une installation qui possède déjà une base SQLCipher, des préférences et un profil WebView2.
- Tester l'activation/désactivation biométrique et la perte d'accès au Keystore/Keychain.
- Vérifier qu'un mot de passe faux, un tag AES-GCM modifié, un fichier tronqué ou une clé système absente ne renvoie jamais de données en clair.
- Inspecter les bases avec SQLite standard et vérifier que PRAGMA cipher_version répond.
- Tester arrêt normal, fermeture forcée, coupure pendant restauration et changement de profil.
- Capturer le trafic de chaque appareil ; ne pas déduire zéro télémétrie d'une liste de domaines bloqués.
- Faire une revue indépendante des ponts natifs, des délégates d'extensions, des permissions, des frontières IPC et des processus de rendu.

## 9. Verrouillage concurrent des ressources

Le déverrouillage biométrique vérifie maintenant que son opération n'a pas été invalidée par un verrouillage arrivé pendant l'authentification ou la lecture du coffre système. De même, l'ouverture asynchrone des services Vault est suivie par une génération d'opération : un verrouillage invalide l'ouverture, attend sa fermeture/nettoyage avant de supprimer la clé racine, puis laisse la base SQLCipher protégée si la fermeture ou le scellement échoue. Ces contrôles évitent qu'une ouverture démarrée en arrière-plan ne republie tardivement des services après une demande de verrouillage.

Cette coordination ne constitue pas un effacement mémoire garanti : les copies détenues par les runtimes natifs, SQLCipher, Flutter ou le moteur restent soumises aux limites exposées plus haut.
