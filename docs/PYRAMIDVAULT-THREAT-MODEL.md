# PyramidVault — modèle de menace et limites

## Objectif

PyramidVault ajoute un chiffrement au repos propre à PyramidBrowser. Il est destiné à protéger les données lorsque l'application est fermée ou verrouillée, quand un profil ou un fichier est copié hors du répertoire privé, et contre une lecture opportuniste du stockage par un autre utilisateur du même appareil.

Il ne constitue pas un nouveau sandbox du système d'exploitation et ne peut pas rendre un processus compromis incapable de lire les données qu'il utilise. Aucun logiciel côté client ne peut honnêtement garantir une inviolabilité absolue.

## Clés et chiffrement

- La phrase secrète de l'utilisateur n'est pas persistée par l'application.
- Une clé de données aléatoire de 256 bits est enveloppée par une clé dérivée avec Argon2id : 64 MiB de mémoire, 3 passes, parallélisme 1 et sortie de 256 bits.
- La clé enveloppée est protégée par AES-256-GCM et des paramètres associés au format PyramidVault.
- Les fichiers scellés utilisent AES-256-GCM par blocs de 1 MiB, avec nonce aléatoire, compteur authentifié et marqueur de fin authentifié. Un bloc manquant, réordonné ou modifié fait échouer la restauration.
- Les préférences applicatives passent par PyramidVaultPreferences, qui chiffre aussi bien les noms de clés que leurs valeurs.
- Les données SQLite sont chiffrées par SQLCipher pendant leur utilisation ; l'ouverture échoue si PRAGMA cipher_version indique que le moteur SQLCipher n'est pas chargé. La base est également scellée par PyramidVault à l'arrêt.
- Les clés de chiffrement, jetons de renouvellement Google Windows et phrases de synchronisation enveloppées sont conservés dans le stockage natif sécurisé lorsque disponible.

L'utilisateur doit choisir une phrase secrète longue et unique. Une phrase faible reste vulnérable aux essais hors ligne. La perte de la phrase secrète signifie la perte des données si aucune copie de sauvegarde déchiffrable n'existe. Il n'y a pas de mécanisme de récupération caché.

## Données couvertes dans cette version

| Surface | Protection appliquée | Limite importante |
|---|---|---|
| Favoris, historique, mots de passe, notes, collections, autorisations, statistiques, métadonnées des téléchargements | SQLCipher + chiffrement des champs et scellement du fichier | La base est déchiffrée par SQLCipher dans la mémoire du processus pendant l'utilisation |
| Préférences et session | Clés et valeurs applicatives chiffrées par PyramidVaultPreferences | Les préférences internes de plugins tiers ne passent pas nécessairement par cet adaptateur |
| Fichiers téléchargés et fichiers partiels gérés par l'application | Répertoire privé Application Support ; scellement au verrouillage ; migration des anciens chemins publics | Les fichiers sont temporairement présents en clair pendant le téléchargement et l'utilisation |
| Profil Windows WebView2 | Répertoire utilisateur distinct, accès exclusif et archive chiffrée à l'arrêt | WebView2 doit utiliser un répertoire en clair pendant que le moteur fonctionne ; un arrêt brutal peut le laisser en clair jusqu'au prochain démarrage |
| Cookies et stockage des sites sur Android/iOS | Sessions Gecko privées et magasins WKWebView non persistants | Les connexions aux sites ne sont pas conservées après verrouillage/redémarrage |
| Scripts et règles d'extensions WebKit iOS | Fichiers de l'extension scellés à l'arrêt | Les scripts doivent être déchiffrés en mémoire pendant l'utilisation |
| Jeton OAuth Windows et secret de synchronisation | Enveloppe PyramidVault à l'intérieur du stockage sécurisé du système | Les jetons gérés directement par le SDK Google mobile restent sous la protection Keychain/Android de Google et du système |
| Permissions natives de sites | Conservées en mémoire côté moteur, préférences applicatives chiffrées en base | Les autorisations système de caméra, micro et localisation restent gérées par Android/iOS |

Android utilise le sandbox de l'application et le chiffrement de stockage du système ; allowBackup=false désactive les sauvegardes Android automatiques de l'application. Sur iOS, les fichiers de l'espace Application Support reçoivent la protection de fichiers Complete en plus du chiffrement applicatif. Windows dépend aussi des ACL et du chiffrement du volume, en complément de SQLCipher et des fichiers scellés.

## Attaques envisagées et mesures

| Scénario | Défense | Risque résiduel |
|---|---|---|
| Vol de l'appareil éteint | Phrase secrète + Argon2id + AES-GCM ; chiffrement du système | Une phrase faible reste attaquable hors ligne |
| Copie de la base ou des fichiers scellés | SQLCipher et AES-GCM avec vérification d'intégrité | Une copie des données ne protège pas contre un appareil déjà déverrouillé |
| Modification, troncature ou réordonnancement de blocs | Authentification GCM de chaque bloc et séquence | Une corruption provoque une erreur et peut rendre le fichier inutilisable |
| Page Web malveillante / exécution de script dans une page | Isolation et sandbox des moteurs, restrictions de permissions, stockage Web mobile non persistant, absence de débogage distant par défaut | Une faille d'exécution ou de sandbox dans le moteur reste possible |
| Compromission du processus de rendu | Séparation native fournie par GeckoView, WKWebView et WebView2 ; données applicatives chiffrées au repos | Une faille de sandbox escape ou d'IPC peut encore atteindre le processus hôte ; le chiffrement au repos ne protège pas les données déjà déchiffrées en mémoire |
| Extension malveillante | Contrôle d'installation et stockage privé ; fichiers iOS scellés | Une extension active peut lire les pages et permissions qui lui sont accordées ; l'état interne du profil Gecko Android reste géré par Gecko et le sandbox Android |
| Accès d'un autre utilisateur standard | Répertoires privés de l'application, ACL et protections de fichiers du système | Un administrateur, un noyau compromis ou un logiciel exécuté avec le même compte peut dépasser ces protections |
| Coupure de courant ou crash pendant la restauration/scellement | Fichiers de travail temporaires supprimés/nettoyés au prochain passage ; remplacement des fichiers scellés avec sauvegarde temporaire chiffrée ; validation d'intégrité | La suppression logique ne garantit pas l'effacement physique des blocs SSD, snapshots ou sauvegardes |
| Exfiltration par rapports de plantage | Pas de service d'analyse applicative intégré ; réglages Gecko de télémétrie facultative désactivés ; WebView2 configuré pour ne pas transmettre les dumps de plantage à Microsoft | Les paramètres internes d'un moteur et les diagnostics système obligatoires restent sous le contrôle du fournisseur et de l'OS |

## Télémétrie, crashs et fournisseurs

### Mozilla / GeckoView

PyramidBrowser désactive les préférences Gecko de télémétrie et d'envoi facultatif des données de santé, ainsi que l'expérience/études facultatives. La notification de demande de récupération de crash est désactivée. Cela ne permet pas de promettre qu'aucune donnée technique n'est jamais traitée par Gecko ou par Android ; aucun mécanisme d'application ne peut neutraliser toutes les communications internes d'une bibliothèque native.

### Microsoft / WebView2

IsCustomCrashReportingEnabled=true est utilisé car la référence API WebView2 précise que cette valeur empêche Windows d'envoyer les données de crash WebView2 à l'endpoint Microsoft. Les pages Microsoft de haut niveau ont présenté des indications contradictoires sur ce booléen ; la référence de propriété API et l'interface Win32 donnent explicitement cette sémantique.

Les vérifications de réputation SmartScreen de WebView2 sont désactivées avec reputationCheckingRequired=false afin de bloquer ces requêtes facultatives pouvant transmettre une URL ou des informations de fichier à Microsoft. Ce choix réduit la protection contre l'hameçonnage et les téléchargements dangereux ; l'application l'explique sur l'écran de déverrouillage Windows. Certaines données de diagnostic WebView2 nécessaires restent néanmoins gérées par Windows et ne peuvent pas être désactivées via l'API du contrôle.

Microsoft indique également que certaines données WebView2 nécessaires à la fiabilité/performance restent gérées par Windows et ne sont pas contrôlables via les API de l'application. PyramidBrowser ne tente pas de contourner les contrôles de diagnostic de Windows.

### Apple / WKWebView

L'application ne branche pas MetricKit pour collecter et envoyer des diagnostics. Les paramètres de diagnostics système d'iOS restent ceux choisis par l'utilisateur dans iOS ; l'application ne les modifie pas et ne tente pas de les contourner. Les données de site de WKWebView sont éphémères.

## Ce que PyramidVault ne peut pas garantir

1. **Confidentialité absolue pendant l'utilisation :** le navigateur doit fournir le texte, les cookies, les mots de passe saisis et les réponses HTTP au moteur et au processus applicatif. Une compromission de ce processus, un debugger autorisé, un administrateur ou le noyau peut les observer.
2. **Protection contre toute sandbox escape :** PyramidVault n'est pas un correctif de noyau ni un nouveau sandbox. Il ne rend pas les vulnérabilités Gecko/WebKit/WebView2 impossibles.
3. **Zéro mémoire résiduelle :** Dart, Swift, Kotlin, les runtimes natifs, le garbage collector, les dumps locaux et le système peuvent conserver des copies en mémoire. Le code écrase les principaux buffers de clés explicites, sans garantie d'effacement de toutes les copies.
4. **Effacement physique :** supprimer un fichier ou le remplacer ne garantit pas l'effacement des blocs sur SSD, snapshots, journaux ou sauvegardes.
5. **Aucune communication fournisseur :** les requêtes facultatives de réputation SmartScreen sont désactivées ; Windows et les moteurs natifs contrôlent encore certaines communications de diagnostic nécessaires.
6. **Protection de tout profil natif :** les répertoires internes Gecko Android ne sont pas encore enveloppés intégralement par le format de fichiers PyramidVault ; ils restent dans le sandbox de l'application et protégés par le chiffrement Android du stockage. Les données de site sont en mode privé.

## Vérifications avant publication

- Tester la création, le déverrouillage, une phrase erronée, le changement de phrase secrète et une restauration après crash.
- Vérifier que les fichiers scellés ne contiennent pas le texte en clair et que toute altération échoue sans fournir de contenu partiel.
- Inspecter les bases avec un SQLite standard : aucune table ne doit être lisible sans SQLCipher.
- Tester l'arrêt forcé pendant un téléchargement, un changement de profil, un scellement et un redémarrage.
- Vérifier les communications réseau avec capture de trafic sur chaque système ; ne pas inférer l'absence de trafic d'une simple liste de domaines bloqués.
- Tester les permissions, le mode privé et les extensions après verrouillage, déverrouillage et redémarrage.
- Effectuer une revue indépendante du code natif et des frontières IPC avant de qualifier une version de production.

Le droit européen de la protection des données impose notamment la minimisation, une base juridique pour les traitements et des mesures de sécurité adaptées ; il n'impose pas de manière générale à un navigateur tiers d'envoyer des rapports d'analyse ou de plantage à Mozilla, Microsoft ou Apple. Les diagnostics nécessaires au fonctionnement du système ou d'un runtime restent toutefois soumis aux règles et contrôles du fournisseur du système.

Ce document décrit les mesures du code et les limites identifiées, pas une certification de sécurité ni un audit d'intrusion indépendant.
