import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants.dart';
import '../data/cipher.dart';
import '../data/strasse_vault.dart';
import '../data/strasse_vault_preferences.dart';
import '../data/database.dart';
import '../data/extra_repositories.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../engine/browser_engine_controller.dart';
import '../engine/engine_factory.dart';
import '../services/adblock.dart';
import '../services/downloads.dart';
import '../services/i18n.dart';
import '../services/page_tools.dart';
import '../services/profiles.dart';
import '../services/scripts.dart';
import '../services/tts.dart';

/// Conteneur de services d'un profil. Le moteur, les listes de blocage et la synthèse vocale survivent aux changements de profil.
class AppServices {
  final String profileId;
  final SharedPreferences prefs;
  final AppDatabase db;
  final FieldCipher cipher;
  final BookmarkRepository bookmarks;
  final HistoryRepository history;
  final DownloadRepository downloadRepo;
  final StatsRepository stats;
  final PasswordRepository passwords;
  final AutofillRepository autofill;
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

  AppServices._(this.profileId, this.prefs, this.db, this.cipher, this.bookmarks, this.history, this.downloadRepo, this.stats,
      this.passwords, this.autofill, this.collections, this.notes, this.webApps, this.permissions, this.adblock, this.engine,
      this.downloads, this.pageTools, this.tts, this.profiles);

  static AppServices? _instance;
  static Future<void>? _engineInitialization;
  static BrowserEngineController? _pendingEngine;
  static EngineConfig? _pendingEngineConfig;
  static StreamSubscription<EngineEvent>? _pendingEngineEvents;
  static AppServices get instance => _instance!;
  static bool get ready => _instance != null;
  static Future<void> get engineReady => startEngine();

  String key(String k) => profileId == 'default' ? k : '${k}_$profileId';

  /// Identifiant de conteneur transmis au moteur : isole aussi les cookies entre profils.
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

  static Future<AppServices> _build(String profile, BrowserEngineController engine, AdblockEngine adblock, SharedPreferences prefs,
      TtsService tts) async {
    final key = StrasseVault.requireMasterKey();
    final db = await AppDatabase.open(key, profile: profile);
    final cipher = FieldCipher.create(key);
    key.fillRange(0, key.length, 0);
    final downloadRepo = DownloadRepository(db, cipher);
    final downloads = DownloadsNotifier(downloadRepo, profile);
    await downloads.load();
    return AppServices._(
      profile, prefs, db, cipher, BookmarkRepository(db, cipher), HistoryRepository(db, cipher), downloadRepo, StatsRepository(db),
      PasswordRepository(db, cipher), AutofillRepository(db, cipher), CollectionRepository(db, cipher), NoteRepository(db, cipher),
      WebAppRepository(db, cipher), PermissionRepository(db, cipher), adblock, engine, downloads, PageTools(engine, prefs, cipher), tts, ProfileManager(prefs, cipher),
    );
  }

  static Future<void> bootstrap({void Function(String)? status}) async {
    status?.call('Chargement des préférences…');
    final rawPrefs = await SharedPreferences.getInstance();
    final preferenceKey = StrasseVault.requireMasterKey();
    final preferenceCipher = FieldCipher.create(preferenceKey);
    preferenceKey.fillRange(0, preferenceKey.length, 0);
    final prefs = await StrasseVaultPreferences.open(rawPrefs, preferenceCipher);
    final bootstrapCipher = preferenceCipher;
    final profile = ProfileManager(prefs, bootstrapCipher).active;
    final skey = profile == 'default' ? 'settings' : 'settings_$profile';
    final storedSettings = prefs.getString(skey);
    final settings = BrowserSettings.decode(storedSettings == null ? null : bootstrapCipher.decrypt(storedSettings));
    await I18n.load(I18n.resolve(settings.str('uiLang', 'system'), _systemLang()));
    status?.call('Ouverture de la base chiffrée…');
    status?.call('Chargement des listes de blocage…');
    final adblock = AdblockEngine();
    await adblock.load();
    final engine = createEngine();
    final sub = engine.events.listen((e) {
      if (e is EngineNotice) status?.call(e.message);
    });
    final tts = TtsService();
    _instance = await _build(profile, engine, adblock, prefs, tts);
    status?.call('Interface prête · le moteur ${engine.name} démarrera après le premier affichage.');
    _pendingEngine = engine;
    _pendingEngineConfig = buildConfig(settings, adblock);
    _pendingEngineEvents = sub;
  }

  static Future<void> startEngine() {
    final existing = _engineInitialization;
    if (existing != null) return existing;

    final engine = _pendingEngine;
    final config = _pendingEngineConfig;
    final events = _pendingEngineEvents;
    final services = _instance;
    if (engine == null || config == null || events == null || services == null) {
      return Future<void>.error(StateError('Le moteur du navigateur n’est pas prêt à être démarré.'));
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

  /// Bascule vers un autre profil (autre base, autres réglages, autres cookies) sans redémarrer le moteur.
  static Future<void> switchProfile(String profile) async {
    final old = _instance!;
    if (profile == old.profileId) return;
    await engineReady;
    await old.downloads.lockAndSeal();

    AppServices? next;
    try {
      await ProfileManager(old.prefs, old.cipher).setActive(profile);
      next = await _build(profile, old.engine, old.adblock, old.prefs, old.tts);
      final storedSettings = next.prefs.getString(next.key('settings'));
      final nextSettings = BrowserSettings.decode(
        storedSettings == null ? null : next.cipher.decrypt(storedSettings),
      );
      await old.engine.applyConfig(buildConfig(nextSettings, old.adblock));
      await _applyStoredPermissions(next);
      await old.db.closeAndSeal();
      old.cipher.dispose();
      _instance = next;
    } catch (_) {
      if (next != null) {
        try {
          await next.downloads.lockAndSeal();
          await next.db.closeAndSeal();
          next.cipher.dispose();
        } catch (_) {}
      }

      await ProfileManager(old.prefs, old.cipher).setActive(old.profileId);
      try {
        await old.downloads.load();
        _instance = old;
        final storedSettings = old.prefs.getString(old.key('settings'));
        final oldSettings = BrowserSettings.decode(
          storedSettings == null ? null : old.cipher.decrypt(storedSettings),
        );
        await old.engine.applyConfig(buildConfig(oldSettings, old.adblock));
        await _applyStoredPermissions(old);
      } catch (_) {
        final restored = await _build(old.profileId, old.engine, old.adblock, old.prefs, old.tts);
        _instance = restored;
        final storedSettings = restored.prefs.getString(restored.key('settings'));
        final restoredSettings = BrowserSettings.decode(
          storedSettings == null ? null : restored.cipher.decrypt(storedSettings),
        );
        await I18n.load(I18n.resolve(restoredSettings.str('uiLang', 'system'), _systemLang()));
        await old.engine.applyConfig(buildConfig(restoredSettings, restored.adblock));
        await _applyStoredPermissions(restored);
        old.cipher.dispose();
      }
      rethrow;
    }

    final active = _instance!;
    final storedSettings = active.prefs.getString(active.key('settings'));
    final activeSettings = BrowserSettings.decode(
      storedSettings == null ? null : active.cipher.decrypt(storedSettings),
    );
    await I18n.load(I18n.resolve(activeSettings.str('uiLang', 'system'), _systemLang()));
  }

  static Future<void> shutdown() async {
    final services = _instance;
    if (services == null) return;

    final initialization = _engineInitialization;
    if (initialization != null) {
      try {
        await initialization;
      } catch (_) {
        // Le moteur peut ne pas avoir terminé son initialisation.
      }
    }

    final pendingEvents = _pendingEngineEvents;
    _pendingEngineEvents = null;
    if (pendingEvents != null) {
      await pendingEvents.cancel();
    }

    await services.downloads.lockAndSeal();
    await services.engine.dispose();
    await services.db.closeAndSeal();

    services.cipher.dispose();
    if (services.prefs is StrasseVaultPreferences) {
      (services.prefs as StrasseVaultPreferences).dispose();
    }
    _instance = null;
    _pendingEngine = null;
    _pendingEngineConfig = null;
    _engineInitialization = null;
  }

  static Future<void> _applyStoredPermissions(AppServices s) async {
    for (final p in await s.permissions.all()) {
      await s.engine.setSitePermission(p.host, p.type, p.value);
    }
  }
}

String _systemLang() => PlatformDispatcher.instance.locale.languageCode;
