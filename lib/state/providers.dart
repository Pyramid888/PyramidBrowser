import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/extra_repositories.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../engine/browser_engine_controller.dart';
import '../services/downloads.dart';
import '../services/page_tools.dart';
import '../services/profiles.dart';
import '../services/sync.dart';
import '../services/translator.dart';
import '../services/tts.dart';
import 'services.dart';

final servicesProvider = Provider<AppServices>((ref) => AppServices.instance);
final engineProvider = Provider<BrowserEngineController>((ref) => ref.watch(servicesProvider).engine);
final bookmarkRepoProvider = Provider<BookmarkRepository>((ref) => ref.watch(servicesProvider).bookmarks);
final historyRepoProvider = Provider<HistoryRepository>((ref) => ref.watch(servicesProvider).history);
final statsRepoProvider = Provider<StatsRepository>((ref) => ref.watch(servicesProvider).stats);
final passwordRepoProvider = Provider<PasswordRepository>((ref) => ref.watch(servicesProvider).passwords);
final autofillRepoProvider = Provider<AutofillRepository>((ref) => ref.watch(servicesProvider).autofill);
final collectionRepoProvider = Provider<CollectionRepository>((ref) => ref.watch(servicesProvider).collections);
final noteRepoProvider = Provider<NoteRepository>((ref) => ref.watch(servicesProvider).notes);
final webAppRepoProvider = Provider<WebAppRepository>((ref) => ref.watch(servicesProvider).webApps);
final permRepoProvider = Provider<PermissionRepository>((ref) => ref.watch(servicesProvider).permissions);
final pageToolsProvider = Provider<PageTools>((ref) => ref.watch(servicesProvider).pageTools);
final ttsProvider = Provider<TtsService>((ref) => ref.watch(servicesProvider).tts);
final profileManagerProvider = Provider<ProfileManager>((ref) => ref.watch(servicesProvider).profiles);

class SettingsNotifier extends StateNotifier<BrowserSettings> {
  final AppServices s;
  final Ref ref;
  SettingsNotifier(this.s, this.ref) : super(_decodeSettings(s));

  EngineConfig _engineConfig() {
    final config = AppServices.buildConfig(state, s.adblock);
    return config.copyWith(isolationMode: config.isolationMode || ref.read(browserProvider).secretView);
  }

  static BrowserSettings _decodeSettings(AppServices services) {
    final stored = services.prefs.getString(services.key('settings'));
    return BrowserSettings.decode(stored == null ? null : services.cipher.decrypt(stored));
  }

  void update(BrowserSettings Function(BrowserSettings) f) {
    state = f(state);
    s.prefs.setString(s.key('settings'), s.cipher.encrypt(state.encode()));
    unawaited(s.engine.applyConfig(_engineConfig()));
  }

  /// Raccourci pour les réglages extensibles (clé/valeur).
  void put(String k, dynamic v) => update((x) => x.with_(k, v));

  Future<void> refreshEngine() => s.engine.applyConfig(_engineConfig());
}

final settingsProvider = StateNotifierProvider<SettingsNotifier, BrowserSettings>((ref) => SettingsNotifier(ref.watch(servicesProvider), ref));

final downloadsProvider = StateNotifierProvider<DownloadsNotifier, List<DownloadItem>>((ref) => ref.watch(servicesProvider).downloads);

final translatorProvider = Provider<Translator>((ref) {
  final s = ref.watch(settingsProvider);
  return Translator(s.str('translateServer', ''), s.str('translateKey', ''));
});

final toastProvider = StateProvider<String?>((ref) => null);
final secretUnlockedProvider = StateProvider<bool>((ref) => false);
final vaultBookmarksProvider = FutureProvider.autoDispose.family<List<BookmarkItem>, int?>((ref, parent) {
  if (!ref.watch(secretUnlockedProvider)) return const <BookmarkItem>[];
  return ref.read(servicesProvider).secretBookmarks.children(parent);
});

final vaultDownloadsProvider = StateNotifierProvider<DownloadsNotifier, List<DownloadItem>>((ref) {
  ref.watch(secretUnlockedProvider);
  return ref.read(servicesProvider).vaultDownloads;
});

final contextMenuProvider = StateProvider<ContextMenuRequested?>((ref) => null);
final fullscreenProvider = StateProvider<bool>((ref) => false);

class PageBanner {
  final String kind; // translate | autofill
  final String tabId;
  final String data;
  const PageBanner(this.kind, this.tabId, [this.data = '']);
}

final bannerProvider = StateProvider<PageBanner?>((ref) => null);
final translateProgressProvider = StateProvider<double?>((ref) => null);

class FindState {
  final bool open;
  final String text;
  final int current;
  final int total;
  const FindState({this.open = false, this.text = '', this.current = 0, this.total = 0});
  FindState copyWith({bool? open, String? text, int? current, int? total}) =>
      FindState(open: open ?? this.open, text: text ?? this.text, current: current ?? this.current, total: total ?? this.total);
}

final findProvider = StateProvider<FindState>((ref) => const FindState());

final bookmarksProvider = FutureProvider.autoDispose.family<List<BookmarkItem>, int?>((ref, parent) {
  return ref.watch(bookmarkRepoProvider).children(parent);
});

final allBookmarksProvider = FutureProvider.autoDispose<List<BookmarkItem>>((ref) => ref.watch(bookmarkRepoProvider).all());

final isBookmarkedProvider = FutureProvider.autoDispose.family<bool, String>((ref, url) async {
  if (url.isEmpty) return false;
  return (await ref.watch(bookmarkRepoProvider).findByUrl(url)) != null;
});

final historyGroupedProvider = FutureProvider.autoDispose.family<Map<String, List<HistoryItem>>, String>((ref, q) {
  return ref.watch(historyRepoProvider).grouped(q);
});

final statsProvider = FutureProvider.autoDispose<BlockStats>((ref) => ref.watch(statsRepoProvider).load());
final extensionsProvider = FutureProvider.autoDispose<List<ExtensionInfo>>((ref) => ref.watch(engineProvider).extensions.list());

final passwordsProvider = FutureProvider.autoDispose<List<PasswordItem>>((ref) => ref.watch(passwordRepoProvider).all());
final autofillProvider = FutureProvider.autoDispose<List<AutofillItem>>((ref) => ref.watch(autofillRepoProvider).all());
final collectionsProvider = FutureProvider.autoDispose<List<CollectionInfo>>((ref) => ref.watch(collectionRepoProvider).collections());
final collectionItemsProvider =
    FutureProvider.autoDispose.family<List<CollectionItem>, int>((ref, id) => ref.watch(collectionRepoProvider).items(id));
final notesProvider = FutureProvider.autoDispose<List<NoteItem>>((ref) => ref.watch(noteRepoProvider).all());
final webAppsProvider = FutureProvider.autoDispose<List<WebAppItem>>((ref) => ref.watch(webAppRepoProvider).all());
final permissionsProvider = FutureProvider.autoDispose<List<SitePermission>>((ref) => ref.watch(permRepoProvider).all());

/// Éléments reçus via Drop (non enregistrés ailleurs).
final dropInboxProvider = StateProvider<List<DropItem>>((ref) => const []);
/// Onglets des autres appareils (via la synchronisation).
final remoteTabsProvider = StateProvider<List<Map<String, String>>>((ref) => const []);
