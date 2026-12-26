import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:drift/drift.dart' show InsertMode, Value;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../data/cipher.dart';
import '../data/database.dart';
import '../data/extra_repositories.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../data/strasse_vault.dart';
import '../data/strasse_vault_preferences.dart';
import '../engine/browser_engine_controller.dart';
import '../engine/engine_factory.dart';
import '../services/adblock.dart';
import '../services/downloads.dart';
import '../services/i18n.dart';
import '../services/page_tools.dart';
import '../services/profiles.dart';
import '../services/scripts.dart';
import '../services/tts.dart';

class _VaultServices {
  final AppDatabase db;
  final FieldCipher cipher;
  final PasswordRepository passwords;
  final AutofillRepository autofill;
  final BookmarkRepository bookmarks;
  final DownloadRepository downloadRepo;
  final DownloadsNotifier downloads;

  const _VaultServices({
    required this.db,
    required this.cipher,
    required this.passwords,
    required this.autofill,
    required this.bookmarks,
    required this.downloadRepo,
    required this.downloads,
  });
}

/// Services du navigateur standard. StrasseVault est ouvert séparément et possède
/// sa propre base, sa propre clé et ses propres dépôts de données sensibles.
class AppServices {
  final String profileId;
  final SharedPreferences rawPrefs;
  final SharedPreferences prefs;
  final AppDatabase db;
  final FieldCipher cipher;
  final BookmarkRepository bookmarks;
  final HistoryRepository history;
  final DownloadRepository downloadRepo;
  final StatsRepository stats;
  final CollectionRepository collections;
  final NoteRepository notes;
  final WebAppRepository webApps;
  final PermissionRepository permissions;
  final AdblockEngine adblock;
  final BrowserEngineController engine;
  final DownloadsNotifier downloads;
  final PageTools pageTools;
  final TtsService tts;
  final ProfileManager profiles;

  _VaultServices? _vault;
  int _vaultEpoch = 0;
  Future<void>? _vaultOpening;
  Future<void>? _vaultClosing;

  AppServices._({
    required this.profileId,
    required this.rawPrefs,
    required this.prefs,
    required this.db,
    required this.cipher,
    required this.bookmarks,
    required this.history,
    required this.downloadRepo,
    required this.stats,
    required this.collections,
    required this.notes,
    required this.webApps,
    required this.permissions,
    required this.adblock,
    required this.engine,
    required this.downloads,
    required this.pageTools,
    required this.tts,
    required this.profiles,
  });

  static AppServices? _instance;
  static Future<void>? _engineInitialization;
  static BrowserEngineController? _pendingEngine;
  static EngineConfig? _pendingEngineConfig;
  static StreamSubscription<EngineEvent>? _pendingEngineEvents;

  static AppServices get instance {
    final value = _instance;
    if (value == null) throw StateError('Les services StrasseBrowser ne sont pas initialisés.');
    return value;
  }

  static bool get ready => _instance != null;
  static Future<void> get engineReady => startEngine();

  bool get vaultUnlocked => _vault != null && StrasseVault.isUnlocked;

  PasswordRepository get passwords {
    final vault = _vault;
    if (vault == null || !StrasseVault.isUnlocked) {
      throw StateError('Déverrouillez StrasseVault pour accéder aux mots de passe.');
    }
    return vault.passwords;
  }

  AutofillRepository get autofill {
    final vault = _vault;
    if (vault == null || !StrasseVault.isUnlocked) {
      throw StateError('Déverrouillez StrasseVault pour accéder au remplissage sécurisé.');
    }
    return vault.autofill;
  }

  BookmarkRepository get secretBookmarks {
    final vault = _vault;
    if (vault == null || !StrasseVault.isUnlocked) {
      throw StateError('Déverrouillez StrasseVault pour accéder aux favoris secrets.');
    }
    return vault.bookmarks;
  }

  DownloadsNotifier get vaultDownloads {
    final vault = _vault;
    if (vault == null || !StrasseVault.isUnlocked) {
      throw StateError('Déverrouillez StrasseVault pour accéder aux téléchargements scellés.');
    }
    return vault.downloads;
  }

  String key(String k) => profileId == 'default' ? k : '${k}_$profileId';

  String? engineContainer(String? container) {
    if (profileId == 'default') return container;
    return container == null || container.isEmpty ? 'prof-$profileId' : 'prof-$profileId-$container';
  }

  static EngineConfig buildConfig(BrowserSettings s, AdblockEngine adblock) => EngineConfig(
        httpsOnly: s.httpsOnly,
        isolationMode: s.b('isolationMode', false),
        dohUri: dohById(s.doh).uri,
        resistFingerprinting: s.antiFingerprint,
        adblock: s.adblock,
        rules: s.adblock ? adblock.rules : const AdblockRules(),
        textScale: s.textScale,
        cookiePolicy: s.i('cookiePolicy', 0),
        remoteDebugging: s.b('remoteDebugging', false),
        fingerprintScript: s.antiFingerprint ? PyramidScripts.fingerprint : '',
        darkScript: PyramidScripts.dark(true),
        findScript: PyramidScripts.find,
        probeScript: PyramidScripts.probe,
      );

  static Future<AppServices> _build(
    String profile,
    BrowserEngineController engine,
    AdblockEngine adblock,
    SharedPreferences rawPrefs,
    SharedPreferences prefs,
    TtsService tts,
  ) async {
    final key = await KeyVault.readOrCreateBrowserMasterKey();
    try {
      final db = await AppDatabase.openStandard(key, profile: profile);
      final cipher = FieldCipher.create(key);
      final downloadRepo = DownloadRepository(db, cipher);
      final downloads = DownloadsNotifier(downloadRepo, 'standard-$profile');
      await downloads.load();
      return AppServices._(
        profileId: profile,
        rawPrefs: rawPrefs,
        prefs: prefs,
        db: db,
        cipher: cipher,
        bookmarks: BookmarkRepository(db, cipher),
        history: HistoryRepository(db, cipher),
        downloadRepo: downloadRepo,
        stats: StatsRepository(db),
        collections: CollectionRepository(db, cipher),
        notes: NoteRepository(db, cipher),
        webApps: WebAppRepository(db, cipher),
        permissions: PermissionRepository(db, cipher),
        adblock: adblock,
        engine: engine,
        downloads: downloads,
        pageTools: PageTools(engine, prefs, cipher),
        tts: tts,
        profiles: ProfileManager(prefs, cipher),
      );
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static Future<void> bootstrap({void Function(String)? status}) async {
    if (_instance != null) return;
    status?.call('Préparation du stockage local…');
    final rawPrefs = await SharedPreferences.getInstance();
    final deviceKey = await KeyVault.readOrCreateBrowserMasterKey();
    final preferenceCipher = FieldCipher.create(deviceKey);
    deviceKey.fillRange(0, deviceKey.length, 0);
    final prefs = await StrasseVaultPreferences.open(rawPrefs, preferenceCipher);
    final legacyKey = await KeyVault.readLegacyMasterKey();
    if (legacyKey != null) {
      final legacyCipher = FieldCipher.create(legacyKey);
      try {
        await StrasseVaultPreferences.migrateLegacyPreferences(
          rawPrefs,
          legacyCipher,
          prefs as StrasseVaultPreferences,
        );
      } finally {
        legacyCipher.dispose();
        legacyKey.fillRange(0, legacyKey.length, 0);
      }
    }
    final profile = ProfileManager(prefs, preferenceCipher).active;
    final settings = _readSettings(prefs, preferenceCipher, profile);
    await I18n.load(I18n.resolve(settings.str('uiLang', 'system'), _systemLang()));

    status?.call('Chargement des listes de blocage…');
    final adblock = AdblockEngine();
    await adblock.load();
    final engine = createEngine();
    final subscription = engine.events.listen((event) {
      if (event is EngineNotice) status?.call(event.message);
    });
    final tts = TtsService();
    final services = await _build(profile, engine, adblock, rawPrefs, prefs, tts);
    _instance = services;

    try {
      await services._migrateLegacyStandardData();
    } catch (_) {
      status?.call('Les anciennes données seront migrées à la prochaine ouverture de StrasseVault.');
    }

    status?.call('Interface prête · démarrage du moteur ${engine.name}.');
    _pendingEngine = engine;
    _pendingEngineConfig = buildConfig(settings, adblock);
    _pendingEngineEvents = subscription;
  }

  static BrowserSettings _readSettings(
    SharedPreferences prefs,
    FieldCipher cipher,
    String profile,
  ) {
    final key = profile == 'default' ? 'settings' : 'settings_$profile';
    final stored = prefs.getString(key);
    return BrowserSettings.decode(stored == null ? null : cipher.decrypt(stored));
  }

  Future<void> _migrateLegacyStandardData() async {
    final hasLegacyDatabase =
        await AppDatabase.hasLegacyDatabase(profile: profileId);
    final hasLegacyPreferences = rawPrefs.getKeys().any(
      (key) => key.startsWith(StrasseVaultPreferences.legacyPrefix),
    );
    final legacyKey = await KeyVault.readLegacyMasterKey();

    if (legacyKey == null) {
      if (hasLegacyDatabase || hasLegacyPreferences) {
        throw StateError(
          'Des données historiques existent, mais leur clé de migration est absente. Les fichiers d’origine sont conservés.',
        );
      }
      await _retireLegacyMasterKeyWhenSafe();
      return;
    }

    AppDatabase? legacyDb;
    final legacyCipher = FieldCipher.create(legacyKey);
    var migrationSucceeded = false;
    try {
      if (hasLegacyDatabase) {
        legacyDb = await AppDatabase.openLegacyWithKey(
          legacyKey,
          profile: profileId,
        );
        await _copyStandardRows(legacyDb, db, legacyCipher, cipher);
      }

      await StrasseVaultPreferences.migrateLegacyPreferences(
        rawPrefs,
        legacyCipher,
        prefs as StrasseVaultPreferences,
      );
      migrationSucceeded = true;
    } finally {
      legacyCipher.dispose();
      if (legacyDb != null) {
        await legacyDb.close();
        if (migrationSucceeded && await legacyDb.databaseFile.exists()) {
          await StrasseVault.sealFile(
            clearFile: legacyDb.databaseFile,
            sealedFile: legacyDb.sealedDatabaseFile,
            purpose: 'drift-database-$profileId',
            rootKeyOverride: legacyKey,
          );
        }
      }
      legacyKey.fillRange(0, legacyKey.length, 0);
    }

    if (migrationSucceeded && !hasLegacyDatabase) {
      await _retireLegacyMasterKeyWhenSafe();
    }
  }

  Future<void> unlockVault() {
    final closing = _vaultClosing;
    if (closing != null) {
      return closing.then((_) => unlockVault());
    }
    if (vaultUnlocked) return Future<void>.value();
    final opening = _vaultOpening;
    if (opening != null) return opening;
    if (!StrasseVault.isUnlocked) {
      return Future<void>.error(
        const StrasseVaultException('Déverrouillez StrasseVault avant d’ouvrir son espace de stockage.'),
      );
    }

    final generation = _vaultEpoch;
    late final Future<void> operation;
    operation = _openVault(generation).whenComplete(() {
      if (identical(_vaultOpening, operation)) _vaultOpening = null;
    });
    _vaultOpening = operation;
    return operation;
  }

  Future<void> _openVault(int generation) async {
    final rootKey = StrasseVault.requireMasterKey();
    AppDatabase? vaultDb;
    FieldCipher? vaultCipher;
    DownloadsNotifier? secureDownloads;
    var ready = false;
    try {
      vaultDb = await AppDatabase.openVault(rootKey, profile: profileId);
      vaultCipher = FieldCipher.create(rootKey);
      final vaultDownloadRepo = DownloadRepository(vaultDb, vaultCipher);
      secureDownloads = DownloadsNotifier(vaultDownloadRepo, profileId, secureVault: true);

      await _migrateLegacyVaultData(vaultDb, vaultCipher);
      await secureDownloads.load();

      if (_vaultEpoch != generation || !StrasseVault.isUnlocked) {
        throw const StrasseVaultException(
          'L’ouverture de StrasseVault a été annulée par un verrouillage.',
        );
      }

      _vault = _VaultServices(
        db: vaultDb,
        cipher: vaultCipher,
        passwords: PasswordRepository(vaultDb, vaultCipher),
        autofill: AutofillRepository(vaultDb, vaultCipher),
        bookmarks: BookmarkRepository(vaultDb, vaultCipher),
        downloadRepo: vaultDownloadRepo,
        downloads: secureDownloads,
      );
      ready = true;
    } finally {
      rootKey.fillRange(0, rootKey.length, 0);
      if (!ready) {
        if (secureDownloads != null) {
          try {
            await secureDownloads.lockAndSeal();
          } catch (_) {}
          secureDownloads.dispose();
        }
        if (vaultDb != null) {
          try {
            await vaultDb.closeAndSeal();
          } catch (_) {}
        }
        vaultCipher?.dispose();
      }
    }
  }

  Future<void> _migrateLegacyVaultData(AppDatabase target, FieldCipher to) async {
    final hasLegacy = await AppDatabase.hasLegacyDatabase(profile: profileId);
    if (!hasLegacy) {
      await _retireLegacyMasterKeyWhenSafe();
      return;
    }

    final legacyKey = await KeyVault.readLegacyMasterKey();
    if (legacyKey == null) {
      throw StateError(
        'Une ancienne base de données existe pour ce profil, mais sa clé historique est absente. Les données sont conservées et la migration reste en attente.',
      );
    }

    AppDatabase? legacyDb;
    final from = FieldCipher.create(legacyKey);
    var migrated = false;
    try {
      legacyDb = await AppDatabase.openLegacyWithKey(legacyKey, profile: profileId);
      await _copyStandardRows(legacyDb, db, from, cipher);
      await _copyVaultRows(legacyDb, target, from, to);
      await StrasseVaultPreferences.migrateLegacyPreferences(
        rawPrefs,
        from,
        prefs as StrasseVaultPreferences,
      );
      await _migrateLegacyDownloadFiles(legacyDb, from, legacyKey);
      migrated = true;
    } finally {
      from.dispose();
      if (legacyDb != null) {
        await legacyDb.close();
        if (migrated) {
          if (await legacyDb.databaseFile.exists()) await legacyDb.databaseFile.delete();
          if (await legacyDb.sealedDatabaseFile.exists()) await legacyDb.sealedDatabaseFile.delete();
        } else if (await legacyDb.databaseFile.exists()) {
          await StrasseVault.sealFile(
            clearFile: legacyDb.databaseFile,
            sealedFile: legacyDb.sealedDatabaseFile,
            purpose: 'drift-database-$profileId',
            rootKeyOverride: legacyKey,
          );
        }
      }
      legacyKey.fillRange(0, legacyKey.length, 0);
    }

    if (migrated) {
      await _retireLegacyMasterKeyWhenSafe();
    }
  }

  Future<void> _retireLegacyMasterKeyWhenSafe() async {
    // Removed profiles and interrupted SQLCipher conversions may leave
    // database backups behind. Corrupt legacy preferences also retain the key.
    if (await AppDatabase.hasAnyLegacyDatabase()) return;
    final hasLegacyPreferences = rawPrefs.getKeys().any(
      (key) => key.startsWith(StrasseVaultPreferences.legacyPrefix),
    );
    if (hasLegacyPreferences) return;
    await KeyVault.eraseLegacyMasterKey();
    await KeyVault.markDataSplitMigrationComplete();
  }

  Future<void> _migrateLegacyDownloadFiles(
    AppDatabase legacyDb,
    FieldCipher legacyCipher,
    Uint8List legacyKey,
  ) async {
    for (final row in await legacyDb.select(legacyDb.downloadRows).get()) {
      final savePath = File(legacyCipher.decrypt(row.savePath));
      final purpose = 'download-$profileId-${row.id}';
      final sealed = File('${savePath.path}.pvlt');
      if (!await savePath.exists() && await sealed.exists()) {
        await StrasseVault.restoreFile(
          sealedFile: sealed,
          clearFile: savePath,
          purpose: purpose,
          rootKeyOverride: legacyKey,
        );
      }
      if (await savePath.exists()) {
        await StrasseVault.sealFile(
          clearFile: savePath,
          sealedFile: sealed,
          purpose: purpose,
        );
      }

      final part = File('${savePath.path}.part');
      final partSealed = File('${part.path}.pvlt');
      if (!await part.exists() && await partSealed.exists()) {
        await StrasseVault.restoreFile(
          sealedFile: partSealed,
          clearFile: part,
          purpose: '$purpose-part',
          rootKeyOverride: legacyKey,
        );
      }
      if (await part.exists()) {
        await StrasseVault.sealFile(
          clearFile: part,
          sealedFile: partSealed,
          purpose: '$purpose-part',
        );
      }
    }
  }

  Future<void> _copyStandardRows(
    AppDatabase source,
    AppDatabase target,
    FieldCipher from,
    FieldCipher to,
  ) async {
    for (final row in await source.select(source.bookmarkRows).get()) {
      await target.into(target.bookmarkRows).insert(
        BookmarkRowsCompanion(
          id: Value(row.id),
          parentId: Value(row.parentId),
          isFolder: Value(row.isFolder),
          title: Value(to.encrypt(from.decrypt(row.title))),
          url: Value(to.encrypt(from.decrypt(row.url))),
          position: Value(row.position),
          createdAt: Value(row.createdAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.historyRows).get()) {
      await target.into(target.historyRows).insert(
        HistoryRowsCompanion(
          id: Value(row.id),
          url: Value(to.encrypt(from.decrypt(row.url))),
          title: Value(to.encrypt(from.decrypt(row.title))),
          visitedAt: Value(row.visitedAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.blockStatRows).get()) {
      await target.into(target.blockStatRows).insert(
        BlockStatRowsCompanion(day: Value(row.day), count: Value(row.count)),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.collectionRows).get()) {
      await target.into(target.collectionRows).insert(
        CollectionRowsCompanion(
          id: Value(row.id),
          name: Value(to.encrypt(from.decrypt(row.name))),
          color: Value(row.color),
          createdAt: Value(row.createdAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.collectionItemRows).get()) {
      await target.into(target.collectionItemRows).insert(
        CollectionItemRowsCompanion(
          id: Value(row.id),
          collectionId: Value(row.collectionId),
          kind: Value(row.kind),
          title: Value(to.encrypt(from.decrypt(row.title))),
          content: Value(to.encrypt(from.decrypt(row.content))),
          createdAt: Value(row.createdAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.noteRows).get()) {
      await target.into(target.noteRows).insert(
        NoteRowsCompanion(
          id: Value(row.id),
          title: Value(to.encrypt(from.decrypt(row.title))),
          body: Value(to.encrypt(from.decrypt(row.body))),
          updatedAt: Value(row.updatedAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.webAppRows).get()) {
      await target.into(target.webAppRows).insert(
        WebAppRowsCompanion(
          id: Value(row.id),
          name: Value(to.encrypt(from.decrypt(row.name))),
          url: Value(to.encrypt(from.decrypt(row.url))),
          createdAt: Value(row.createdAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.sitePermRows).get()) {
      await target.into(target.sitePermRows).insert(
        SitePermRowsCompanion(
          host: Value(to.encrypt(from.decrypt(row.host))),
          type: Value(to.encrypt(from.decrypt(row.type))),
          value: Value(to.encrypt(from.decrypt(row.value))),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
  }

  Future<void> _copyVaultRows(
    AppDatabase source,
    AppDatabase target,
    FieldCipher from,
    FieldCipher to,
  ) async {
    for (final row in await source.select(source.passwordRows).get()) {
      await target.into(target.passwordRows).insert(
        PasswordRowsCompanion(
          id: Value(row.id),
          site: Value(to.encrypt(from.decrypt(row.site))),
          username: Value(to.encrypt(from.decrypt(row.username))),
          password: Value(to.encrypt(from.decrypt(row.password))),
          updatedAt: Value(row.updatedAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.autofillRows).get()) {
      await target.into(target.autofillRows).insert(
        AutofillRowsCompanion(
          id: Value(row.id),
          kind: Value(row.kind),
          label: Value(to.encrypt(from.decrypt(row.label))),
          data: Value(to.encrypt(from.decrypt(row.data))),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    for (final row in await source.select(source.downloadRows).get()) {
      await target.into(target.downloadRows).insert(
        DownloadRowsCompanion(
          id: Value(row.id),
          url: Value(to.encrypt(from.decrypt(row.url))),
          fileName: Value(to.encrypt(from.decrypt(row.fileName))),
          savePath: Value(to.encrypt(from.decrypt(row.savePath))),
          totalBytes: Value(row.totalBytes),
          receivedBytes: Value(row.receivedBytes),
          status: Value(row.status),
          createdAt: Value(row.createdAt),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
  }

  Future<void> lockVault() {
    final existing = _vaultClosing;
    if (existing != null) return existing;

    late final Future<void> closing;
    closing = _performVaultLock().whenComplete(() {
      if (identical(_vaultClosing, closing)) _vaultClosing = null;
    });
    _vaultClosing = closing;
    return closing;
  }

  Future<void> _performVaultLock() async {
    _vaultEpoch++;
    StrasseVault.cancelPendingUnlock();
    await StrasseVault.waitForPendingOperations();
    final opening = _vaultOpening;
    if (opening != null) {
      // Keep the root key available until an in-flight open has either published
      // its services or disposed every partially initialized resource.
      try {
        await opening;
      } catch (_) {}
    }

    final vault = _vault;
    if (vault == null) {
      await StrasseVault.lock();
      return;
    }

    Object? failure;
    StackTrace? failureStack;
    try {
      await vault.downloads.lockAndSeal();
    } catch (error, stackTrace) {
      failure = error;
      failureStack = stackTrace;
    }

    try {
      await vault.db.closeAndSeal();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }

    try {
      vault.downloads.dispose();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }

    try {
      vault.cipher.dispose();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }

    _vault = null;
    try {
      await StrasseVault.lock();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }

    if (failure != null) {
      Error.throwWithStackTrace(failure, failureStack ?? StackTrace.current);
    }
  }

  static Future<void> startEngine() {
    final existing = _engineInitialization;
    if (existing != null) return existing;

    final engine = _pendingEngine;
    final config = _pendingEngineConfig;
    final events = _pendingEngineEvents;
    final services = _instance;
    if (engine == null || config == null || events == null || services == null) {
      return Future<void>.error(
        StateError('Le moteur du navigateur n’est pas prêt à être démarré.'),
      );
    }

    _pendingEngine = null;
    _pendingEngineConfig = null;
    _pendingEngineEvents = null;
    final initialization = _initializeEngine(engine, config, events, services);
    _engineInitialization = initialization;
    return initialization;
  }

  static Future<void> _initializeEngine(
    BrowserEngineController engine,
    EngineConfig config,
    StreamSubscription<EngineEvent> subscription,
    AppServices services,
  ) async {
    try {
      await engine.initialize(config);
      await _applyStoredPermissions(services);
    } finally {
      await subscription.cancel();
    }
  }

  static Future<AppServices> switchProfile(String profile) async {
    final old = instance;
    if (profile == old.profileId) return old;
    await old.lockVault();
    await old.downloads.lockAndSeal();

    AppServices? next;
    try {
      await ProfileManager(old.prefs, old.cipher).setActive(profile);
      next = await _build(profile, old.engine, old.adblock, old.rawPrefs, old.prefs, old.tts);
      final settings = _readSettings(next.prefs, next.cipher, profile);
      try {
        await next._migrateLegacyStandardData();
      } catch (_) {}
      await old.engine.applyConfig(buildConfig(settings, old.adblock));
      await _applyStoredPermissions(next);
      await old.db.closeAndSeal();
      old.downloads.dispose();
      old.cipher.dispose();
      _instance = next;
    } catch (_) {
      if (next != null) {
        try {
          await next.downloads.lockAndSeal();
          await next.db.closeAndSeal();
          next.downloads.dispose();
          next.cipher.dispose();
        } catch (_) {}
      }
      await ProfileManager(old.prefs, old.cipher).setActive(old.profileId);
      await old.downloads.load();
      _instance = old;
      rethrow;
    }

    final active = instance;
    final activeSettings = _readSettings(active.prefs, active.cipher, active.profileId);
    await I18n.load(I18n.resolve(activeSettings.str('uiLang', 'system'), _systemLang()));
    return active;
  }

  static Future<void> shutdown() async {
    final services = _instance;
    if (services == null) return;

    final initialization = _engineInitialization;
    if (initialization != null) {
      try {
        await initialization;
      } catch (_) {}
    }

    final pendingEvents = _pendingEngineEvents;
    _pendingEngineEvents = null;
    if (pendingEvents != null) await pendingEvents.cancel();

    await services.lockVault();
    await services.downloads.lockAndSeal();
    await services.engine.dispose();
    await services.db.closeAndSeal();
    services.downloads.dispose();
    services.cipher.dispose();
    if (services.prefs is StrasseVaultPreferences) {
      (services.prefs as StrasseVaultPreferences).dispose();
    }
    _instance = null;
    _pendingEngine = null;
    _pendingEngineConfig = null;
    _engineInitialization = null;
  }

  static Future<void> _applyStoredPermissions(AppServices services) async {
    for (final permission in await services.permissions.all()) {
      await services.engine.setSitePermission(permission.host, permission.type, permission.value);
    }
  }
}

String _systemLang() => PlatformDispatcher.instance.locale.languageCode;
