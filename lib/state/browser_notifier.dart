import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../core/constants.dart';
import '../core/utils.dart';
import '../data/models.dart';
import '../engine/browser_engine_controller.dart';
import '../engine/network_guard.dart';
import '../services/i18n.dart';
import 'providers.dart';
import 'services.dart';

const Object _k = Object();

class BrowserState {
  final List<TabState> tabs;
  final String? activeId;
  final bool secretView;
  final List<TabGroup> groups;
  final List<ClosedTab> closed;
  const BrowserState({this.tabs = const [], this.activeId, this.secretView = false, this.groups = const [], this.closed = const []});

  TabState? get active {
    for (final t in tabs) {
      if (t.id == activeId) return t;
    }
    return null;
  }

  TabState? tabById(String? id) {
    if (id == null) return null;
    for (final t in tabs) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Onglet affiché à côté de l'onglet actif en écran partagé.
  TabState? get splitPartner {
    final a = active;
    return a == null ? null : tabById(a.splitWith);
  }

  TabGroup? groupOf(TabState t) {
    for (final g in groups) {
      if (g.id == t.groupId) return g;
    }
    return null;
  }

  List<TabState> get visibleTabs => tabs.where((t) => t.isSecret == secretView).toList();
  int get standardCount => tabs.where((t) => !t.isSecret).length;
  int get secretCount => tabs.where((t) => t.isSecret).length;

  BrowserState copyWith({List<TabState>? tabs, Object? activeId = _k, bool? secretView, List<TabGroup>? groups, List<ClosedTab>? closed}) =>
      BrowserState(
        tabs: tabs ?? this.tabs,
        activeId: identical(activeId, _k) ? this.activeId : activeId as String?,
        secretView: secretView ?? this.secretView,
        groups: groups ?? this.groups,
        closed: closed ?? this.closed,
      );
}

class BrowserNotifier extends StateNotifier<BrowserState> {
  final Ref ref;
  StreamSubscription<EngineEvent>? _sub;
  Timer? _sleepTimer;
  Timer? _mediaTimer;
  Timer? _saveTimer;
  final Map<String, String> _doneFor = {};
  static const _uuid = Uuid();

  BrowserNotifier(this.ref) : super(const BrowserState());

  BrowserEngineController get _engine => ref.read(engineProvider);

  Future<void> _refreshEngineSecurityMode() async {
    final services = ref.read(servicesProvider);
    final settings = ref.read(settingsProvider);
    final base = AppServices.buildConfig(settings, services.adblock);
    await _engine.applyConfig(
      base.copyWith(isolationMode: base.isolationMode || state.secretView),
    );
  }


  Future<void> start({String? launchUrl}) async {
    await AppServices.engineReady;
    await _sub?.cancel();
    _sleepTimer?.cancel();
    _mediaTimer?.cancel();
    _sub = _engine.events.listen(_onEvent);
    _sleepTimer = Timer.periodic(const Duration(minutes: 1), (_) => _autoSleep());
    _mediaTimer = Timer.periodic(const Duration(seconds: 4), (_) => _pollMedia());
    var restored = false;
    if (ref.read(settingsProvider).b('restoreSession', true)) restored = await _restoreSession();
    if (!restored) await openTab();
    if (launchUrl != null) await openTab(url: launchUrl);
    await _refreshEngineSecurityMode();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sleepTimer?.cancel();
    _mediaTimer?.cancel();
    _saveTimer?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------------ session
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _saveSession);
  }

  Future<void> prepareForVaultLock() async {
    await flushSession();
    _sleepTimer?.cancel();
    _mediaTimer?.cancel();
    _saveTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
  }

  Future<void> flushSession() async {
    _saveTimer?.cancel();
    await _saveSession();
  }

  Future<void> _saveSession() async {
    final s = ref.read(servicesProvider);
    final tabs = state.tabs.where((t) => !t.isSecret && !t.appMode).toList();
    final data = {
      'active': tabs.indexWhere((t) => t.id == state.activeId),
      'groups': [for (final g in state.groups) {'id': g.id, 'name': g.name, 'color': g.color, 'collapsed': g.collapsed}],
      'tabs': [
        for (final t in tabs)
          {'url': t.showHome ? '' : t.url, 'title': t.title, 'pinned': t.pinned, 'group': t.groupId, 'container': t.containerId}
      ],
    };
    await s.prefs.setString(s.key('session'), s.cipher.encrypt(jsonEncode(data)));
  }

  Future<bool> _restoreSession() async {
    final s = ref.read(servicesProvider);
    try {
      final raw = s.prefs.getString(s.key('session'));
      if (raw == null) return false;
      final d = jsonDecode(s.cipher.decrypt(raw)) as Map<String, dynamic>;
      final list = (d['tabs'] as List).cast<Map<String, dynamic>>();
      if (list.isEmpty) return false;
      final groups = [
        for (final g in (d['groups'] as List? ?? const []).cast<Map<String, dynamic>>())
          TabGroup(id: g['id'] as String, name: g['name'] as String, color: (g['color'] as num).toInt(), collapsed: g['collapsed'] as bool? ?? false)
      ];
      final tabs = <TabState>[
        for (final m in list)
          TabState(
            id: _uuid.v4(),
            url: m['url'] as String? ?? '',
            title: m['title'] as String? ?? '',
            showHome: (m['url'] as String? ?? '').isEmpty,
            sleeping: (m['url'] as String? ?? '').isNotEmpty,
            pinned: m['pinned'] as bool? ?? false,
            groupId: m['group'] as String?,
            containerId: m['container'] as String?,
          )
      ];
      state = state.copyWith(tabs: tabs, groups: groups);
      final idx = ((d['active'] as num?)?.toInt() ?? 0).clamp(0, tabs.length - 1);
      // les onglets vides doivent exister côté moteur
      for (final t in tabs.where((t) => t.showHome)) {
        await _engine.createTab(t.id, containerId: s.engineContainer(t.containerId));
      }
      await selectTab(tabs[idx].id);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _patchTab(String id, TabState Function(TabState) f) {
    state = state.copyWith(tabs: [for (final t in state.tabs) t.id == id ? f(t) : t]);
  }

  TabState? _tab(String id) => state.tabById(id);

  List<TabState> _normalize(List<TabState> tabs) {
    final pinned = tabs.where((t) => t.pinned).toList();
    return [...pinned, ...tabs.where((t) => !t.pinned)];
  }

  // ------------------------------------------------------------------ onglets
  Future<bool> _isAllowedTopLevelUrl(String url) async {
    final destination = Uri.tryParse(url);
    if (destination == null ||
        !const {'http', 'https', 'pyramid-http'}.contains(destination.scheme.toLowerCase()) ||
        destination.host.isEmpty) {
      return true;
    }

    final host = destination.host;
    if (isPrivateNetworkHost(host) || !await hasNoKnownPrivateDnsAnswers(host)) {
      ref.read(toastProvider.notifier).state =
          'Destination réseau privée ou locale bloquée.';
      return false;
    }
    return true;
  }

  Future<String> openTab({
    String? url,
    bool secret = false,
    bool select = true,
    String? containerId,
    bool appMode = false,
    String? groupId,
  }) async {
    if (url != null && url.isNotEmpty && url != kHomeUrl) {
      if (!await _isAllowedTopLevelUrl(url)) return '';
    }
    final isUrl = url != null && url.isNotEmpty && url != kHomeUrl;
    if (secret && !ref.read(servicesProvider).vaultUnlocked) {
      throw StateError('StrasseVault doit être déverrouillé avant l’ouverture d’un onglet privé.');
    }
    final id = _uuid.v4();
    final settings = ref.read(settingsProvider);
    final tab = TabState(
      id: id,
      url: isUrl ? url : '',
      isSecret: secret,
      showHome: !isUrl,
      desktopMode: settings.desktopModeDefault,
      isLoading: isUrl,
      containerId: containerId,
      appMode: appMode,
      groupId: groupId,
    );
    state = state.copyWith(tabs: [...state.tabs, tab]);
    await _engine.createTab(id,
        url: isUrl ? url : null,
        secret: secret,
        desktopMode: tab.desktopMode,
        containerId: ref.read(servicesProvider).engineContainer(containerId));
    if (select) await selectTab(id);
    _scheduleSave();
    return id;
  }

  Future<void> _wake(TabState t) async {
    if (!t.sleeping) return;
    _patchTab(t.id, (x) => x.copyWith(sleeping: false, isLoading: true, progress: 0.05));
    await _engine.createTab(t.id,
        url: t.url, secret: t.isSecret, desktopMode: t.desktopMode, containerId: ref.read(servicesProvider).engineContainer(t.containerId));
  }

  Future<void> selectTab(String id) async {
    final prev = state.active;
    final t = _tab(id);
    if (t == null) return;
    if (prev != null && prev.id != id && !prev.showHome && !prev.sleeping) {
      unawaited(captureThumbnail(prev.id));
    }
    await _wake(t);
    state = state.copyWith(activeId: id, secretView: t.isSecret);
    _patchTab(id, (x) => x.copyWith(lastActive: DateTime.now()));
    await _engine.selectTab(id);
    await _refreshEngineSecurityMode();
    if (t.zoom != 1.0) unawaited(_engine.setZoom(id, t.zoom));
    final partner = _tab(t.splitWith ?? '');
    if (partner != null) await _wake(partner);
    ref.read(findProvider.notifier).state = const FindState();
    ref.read(bannerProvider.notifier).state = null;
    _scheduleSave();
  }

  Future<void> sleepTab(String id) async {
    final t = _tab(id);
    if (t == null || t.sleeping || t.showHome || id == state.activeId || t.splitWith == state.activeId) return;
    final thumb = await _engine.captureThumbnail(id);
    _patchTab(id, (x) => x.copyWith(sleeping: true, isLoading: false, audible: false, thumbnail: thumb ?? x.thumbnail));
    await _engine.closeTab(id);
  }

  void _autoSleep() {
    final minutes = ref.read(settingsProvider).i('sleepMinutes', 20);
    if (minutes <= 0) return;
    final limit = DateTime.now().subtract(Duration(minutes: minutes));
    for (final t in state.tabs.toList()) {
      if (!t.sleeping && !t.showHome && !t.audible && !t.isLoading && t.id != state.activeId && t.lastActive.isBefore(limit)) {
        unawaited(sleepTab(t.id));
      }
    }
  }

  Future<void> _pollMedia() async {
    final tools = ref.read(pageToolsProvider);
    for (final t in state.tabs.toList()) {
      final candidate = t.id == state.activeId || t.audible;
      if (!candidate || t.showHome || t.sleeping || t.isLoading || !t.url.startsWith('http')) continue;
      final playing = await tools.isPlaying(t.id);
      final audible = playing && !t.muted;
      if (_tab(t.id) != null && _tab(t.id)!.audible != audible) _patchTab(t.id, (x) => x.copyWith(audible: audible));
    }
  }

  Future<void> closeTab(String id) async {
    final t = _tab(id);
    if (t == null) return;
    final idx = state.tabs.indexWhere((x) => x.id == id);
    var remaining = state.tabs.where((x) => x.id != id).toList();
    remaining = [for (final x in remaining) x.splitWith == id ? x.copyWith(splitWith: null) : x];
    final groups = state.groups.where((g) => remaining.any((x) => x.groupId == g.id)).toList();
    var closed = state.closed;
    if (!t.isSecret && !t.showHome && t.url.startsWith('http')) {
      closed = [ClosedTab(t.url, t.title, false, t.containerId), ...closed].take(25).toList();
    }
    state = state.copyWith(tabs: remaining, groups: groups, closed: closed);
    _doneFor.remove(id);
    if (!t.sleeping) await _engine.closeTab(id);
    if (t.isSecret && !remaining.any((x) => x.isSecret)) {
      await _engine.clearSecretData();
      state = state.copyWith(secretView: false);
      await ref.read(servicesProvider).lockVault();
      ref.read(secretUnlockedProvider.notifier).state = false;
      ref.invalidate(passwordsProvider);
      ref.invalidate(autofillProvider);
      ref.invalidate(vaultBookmarksProvider);
      ref.invalidate(vaultDownloadsProvider);
    }
    if (state.activeId == id) {
      final sameMode = remaining.where((x) => x.isSecret == state.secretView).toList();
      if (sameMode.isEmpty) {
        final std = remaining.where((x) => !x.isSecret).toList();
        if (std.isEmpty) {
          state = state.copyWith(secretView: false);
          await openTab();
        } else {
          await selectTab(std.last.id);
        }
      } else {
        await selectTab(sameMode[(idx - 1).clamp(0, sameMode.length - 1)].id);
      }
    }
    _scheduleSave();
  }

  Future<void> reopenClosedTab() async {
    if (state.closed.isEmpty) return;
    final c = state.closed.first;
    state = state.copyWith(closed: state.closed.skip(1).toList());
    await openTab(url: c.url, containerId: c.containerId);
  }

  Future<void> closeAll({required bool secret}) async {
    for (final t in state.tabs.where((x) => x.isSecret == secret).toList()) {
      await closeTab(t.id);
    }
  }

  Future<void> closeOthers(String keepId) async {
    for (final t in state.tabs.where((x) => x.id != keepId && !x.pinned && x.isSecret == _tab(keepId)?.isSecret).toList()) {
      await closeTab(t.id);
    }
  }

  Future<void> duplicateTab(String id) async {
    final t = _tab(id);
    if (t == null) return;
    await openTab(url: t.showHome ? null : t.url, secret: t.isSecret, containerId: t.containerId, groupId: t.groupId);
  }

  Future<void> lockSecretTabs() async {
    final secretIds = state.tabs.where((tab) => tab.isSecret).map((tab) => tab.id).toList();
    Object? failure;
    StackTrace? failureStack;

    for (final id in secretIds) {
      final current = _tab(id);
      if (current == null) continue;
      state = state.copyWith(
        tabs: state.tabs.where((tab) => tab.id != id).toList(),
        groups: state.groups.where((group) => state.tabs.any((tab) => tab.id != id && tab.groupId == group.id)).toList(),
        secretView: false,
      );
      if (!current.sleeping) {
        try {
          await _engine.closeTab(id);
        } catch (error, stackTrace) {
          failure ??= error;
          failureStack ??= stackTrace;
        }
      }
    }

    if (secretIds.isNotEmpty) {
      try {
        await _engine.clearSecretData();
      } catch (error, stackTrace) {
        failure ??= error;
        failureStack ??= stackTrace;
      }

      final standardTabs = state.tabs.where((tab) => !tab.isSecret).toList();
      state = state.copyWith(secretView: false);
      try {
        if (standardTabs.isEmpty) {
          await openTab();
        } else if (state.active == null || state.active!.isSecret) {
          await selectTab(standardTabs.last.id);
        } else {
          _scheduleSave();
        }
      } catch (error, stackTrace) {
        failure ??= error;
        failureStack ??= stackTrace;
      }
    }

    ref.read(secretUnlockedProvider.notifier).state = false;
    try {
      await ref.read(servicesProvider).lockVault();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }

    try {
      await _refreshEngineSecurityMode();
    } catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }

    if (failure != null) {
      Error.throwWithStackTrace(failure, failureStack ?? StackTrace.current);
    }
  }

  Future<void> setSecretView(bool secret) async {
    if (secret && !ref.read(servicesProvider).vaultUnlocked) {
      throw StateError('Déverrouillez StrasseVault avant d’ouvrir son espace privé.');
    }
    final list = state.tabs.where((t) => t.isSecret == secret).toList();
    if (list.isEmpty) {
      state = state.copyWith(secretView: secret);
      await openTab(secret: secret);
    } else {
      await selectTab(list.last.id);
    }
  }

  Future<void> captureThumbnail(String id) async {
    final bytes = await _engine.captureThumbnail(id);
    if (bytes != null && _tab(id) != null) _patchTab(id, (t) => t.copyWith(thumbnail: bytes));
  }

  // ------------------------------------------------------------------ épingles, son, ordre
  void togglePin(String id) {
    state = state.copyWith(tabs: _normalize([for (final t in state.tabs) t.id == id ? t.copyWith(pinned: !t.pinned) : t]));
    _scheduleSave();
  }

  Future<void> toggleMute(String id) async {
    final t = _tab(id);
    if (t == null) return;
    final v = !t.muted;
    _patchTab(id, (x) => x.copyWith(muted: v, audible: v ? false : x.audible));
    if (!t.sleeping) await ref.read(pageToolsProvider).setMuted(id, v);
  }

  void moveTab(String id, int toIndex) {
    final list = [...state.tabs];
    final from = list.indexWhere((t) => t.id == id);
    if (from < 0) return;
    final t = list.removeAt(from);
    list.insert(toIndex.clamp(0, list.length), t);
    state = state.copyWith(tabs: _normalize(list));
    _scheduleSave();
  }

  /// Déplace [id] juste avant [beforeId] (glisser-déposer).
  void moveTabBefore(String id, String beforeId) {
    if (id == beforeId) return;
    final list = [...state.tabs];
    final t = list.firstWhere((x) => x.id == id);
    list.removeWhere((x) => x.id == id);
    final to = list.indexWhere((x) => x.id == beforeId);
    list.insert(to < 0 ? list.length : to, t.copyWith(groupId: _tab(beforeId)?.groupId));
    state = state.copyWith(tabs: _normalize(list));
    _scheduleSave();
  }

  // ------------------------------------------------------------------ groupes d'onglets
  String createGroup(String name, int color, List<String> tabIds) {
    final g = TabGroup(id: _uuid.v4(), name: name, color: color);
    state = state.copyWith(
      groups: [...state.groups, g],
      tabs: [for (final t in state.tabs) tabIds.contains(t.id) ? t.copyWith(groupId: g.id) : t],
    );
    _scheduleSave();
    return g.id;
  }

  void addToGroup(String tabId, String groupId) {
    final list = [...state.tabs];
    final t = list.firstWhere((x) => x.id == tabId);
    list.removeWhere((x) => x.id == tabId);
    final lastInGroup = list.lastIndexWhere((x) => x.groupId == groupId);
    list.insert(lastInGroup < 0 ? list.length : lastInGroup + 1, t.copyWith(groupId: groupId, pinned: false));
    state = state.copyWith(tabs: _normalize(list));
    _scheduleSave();
  }

  void removeFromGroup(String tabId) {
    state = state.copyWith(
      tabs: [for (final t in state.tabs) t.id == tabId ? t.copyWith(groupId: null) : t],
      groups: state.groups.where((g) => state.tabs.any((t) => t.id != tabId && t.groupId == g.id)).toList(),
    );
    _scheduleSave();
  }

  void updateGroup(String id, {String? name, int? color, bool? collapsed}) {
    state = state.copyWith(groups: [for (final g in state.groups) g.id == id ? g.copyWith(name: name, color: color, collapsed: collapsed) : g]);
    _scheduleSave();
  }

  void ungroup(String groupId) {
    state = state.copyWith(
      groups: state.groups.where((g) => g.id != groupId).toList(),
      tabs: [for (final t in state.tabs) t.groupId == groupId ? t.copyWith(groupId: null) : t],
    );
    _scheduleSave();
  }

  Future<void> closeGroup(String groupId) async {
    for (final t in state.tabs.where((x) => x.groupId == groupId).toList()) {
      await closeTab(t.id);
    }
  }

  // ------------------------------------------------------------------ écran partagé
  Future<void> toggleSplit({String? url}) async {
    final a = state.active;
    if (a == null) return;
    if (a.splitWith != null) {
      final other = a.splitWith;
      state = state.copyWith(tabs: [for (final t in state.tabs) (t.id == a.id || t.id == other) ? t.copyWith(splitWith: null) : t]);
      return;
    }
    final id = await openTab(url: url, secret: a.isSecret, select: false, containerId: a.containerId, groupId: a.groupId);
    if (id.isEmpty) return;
    state = state.copyWith(tabs: [for (final t in state.tabs) t.id == a.id ? t.copyWith(splitWith: id) : (t.id == id ? t.copyWith(splitWith: a.id) : t)]);
  }

  // ------------------------------------------------------------------ navigation
  Future<void> navigate(String input, {String? tabId}) async {
    final id = tabId ?? state.activeId;
    if (id == null) return;
    final url = resolveInput(input, ref.read(settingsProvider).engine);
    if (url.isEmpty) return;
    await loadUrl(url, tabId: id);
  }

  Future<void> loadUrl(String url, {String? tabId}) async {
    final id = tabId ?? state.activeId;
    if (id == null) return;

    if (!await _isAllowedTopLevelUrl(url)) return;

    final t = _tab(id);
    if (t != null && t.sleeping) await _wake(t);
    _patchTab(id, (t) => t.copyWith(url: url, showHome: false, isLoading: true, progress: 0.05, translated: false));
    await _engine.loadUrl(id, url);
  }

  Future<void> goBack() async {
    final t = state.active;
    if (t == null || t.showHome) return;
    if (t.canGoBack) {
      await _engine.goBack(t.id);
    } else {
      _patchTab(t.id, (x) => x.copyWith(showHome: true));
    }
  }

  Future<void> goForward() async {
    final t = state.active;
    if (t == null) return;
    if (t.showHome && t.url.isNotEmpty) {
      _patchTab(t.id, (x) => x.copyWith(showHome: false));
    } else if (t.canGoForward) {
      await _engine.goForward(t.id);
    }
  }

  bool get canGoBack {
    final t = state.active;
    return t != null && !t.showHome;
  }

  bool get canGoForward {
    final t = state.active;
    return t != null && ((t.showHome && t.url.isNotEmpty) || t.canGoForward);
  }

  Future<void> reloadOrStop() async {
    final t = state.active;
    if (t == null || t.showHome) return;
    if (t.isLoading) {
      await _engine.stop(t.id);
      _patchTab(t.id, (x) => x.copyWith(isLoading: false, progress: 1));
    } else {
      await _engine.reload(t.id);
    }
  }

  void goHome() {
    final t = state.active;
    if (t != null) _patchTab(t.id, (x) => x.copyWith(showHome: true));
    ref.read(findProvider.notifier).state = const FindState();
  }

  Future<void> toggleDesktopMode() async {
    final t = state.active;
    if (t == null) return;
    final v = !t.desktopMode;
    _patchTab(t.id, (x) => x.copyWith(desktopMode: v));
    await _engine.setDesktopMode(t.id, v);
  }

  Future<void> toggleDarkMode() async {
    final t = state.active;
    if (t == null) return;
    final v = !t.darkMode;
    _patchTab(t.id, (x) => x.copyWith(darkMode: v));
    await _engine.setDarkMode(t.id, v);
  }

  Future<void> changeZoom(double delta) async {
    final t = state.active;
    if (t == null) return;
    final z = (t.zoom + delta).clamp(0.5, 3.0);
    _patchTab(t.id, (x) => x.copyWith(zoom: z));
    await _engine.setZoom(t.id, z);
  }

  Future<void> resetZoom() async {
    final t = state.active;
    if (t == null) return;
    _patchTab(t.id, (x) => x.copyWith(zoom: 1.0));
    await _engine.setZoom(t.id, 1.0);
  }

  // ------------------------------------------------------------------ recherche dans la page
  Future<void> findInPage(String text, {bool forward = true}) async {
    final t = state.active;
    if (t == null) return;
    final fs = ref.read(findProvider);
    ref.read(findProvider.notifier).state = fs.copyWith(open: true, text: text);
    if (text.isEmpty) {
      await _engine.clearFind(t.id);
      ref.read(findProvider.notifier).state = fs.copyWith(open: true, text: '', current: 0, total: 0);
      return;
    }
    final r = await _engine.find(t.id, text, forward: forward);
    ref.read(findProvider.notifier).state = ref.read(findProvider).copyWith(current: r.current, total: r.total);
  }

  Future<void> closeFind() async {
    final t = state.active;
    if (t != null) await _engine.clearFind(t.id);
    ref.read(findProvider.notifier).state = const FindState();
  }

  // ------------------------------------------------------------------ traduction
  Future<void> translateActive({String? target}) async {
    final t = state.active;
    if (t == null || t.showHome) return;
    final tr = ref.read(translatorProvider);
    if (!tr.configured) {
      ref.read(toastProvider.notifier).state = 'Configurez un serveur de traduction dans Paramètres > Traduction';
      return;
    }
    final tgt = target ?? ref.read(settingsProvider).str('translateTarget', I18n.code);
    ref.read(bannerProvider.notifier).state = null;
    ref.read(translateProgressProvider.notifier).state = 0.01;
    try {
      await ref.read(pageToolsProvider).translatePage(t.id, tr, tgt, onProgress: (p) => ref.read(translateProgressProvider.notifier).state = p);
      _patchTab(t.id, (x) => x.copyWith(translated: true));
    } catch (e) {
      ref.read(toastProvider.notifier).state = 'Traduction impossible : $e';
    } finally {
      ref.read(translateProgressProvider.notifier).state = null;
    }
  }

  Future<void> restoreTranslation() async {
    final t = state.active;
    if (t == null) return;
    await ref.read(pageToolsProvider).restoreTranslation(t.id);
    _patchTab(t.id, (x) => x.copyWith(translated: false));
  }

  // ------------------------------------------------------------------ événements moteur
  void _onEvent(EngineEvent e) {
    switch (e) {
      case TabChanged():
        _onTabChanged(e);
      case NewTabRequested():
        final from = _tab(e.fromTabId);
        unawaited(openTab(url: e.url, secret: from?.isSecret ?? state.secretView, containerId: from?.containerId, groupId: from?.groupId));
      case TabAdopted():
        if (_tab(e.tabId) == null) {
          state = state.copyWith(tabs: [...state.tabs, TabState(id: e.tabId, url: e.url, showHome: false)], activeId: e.tabId, secretView: false);
        }
      case DownloadRequested():
        final sourceTab = e.tabId == null ? state.active : _tab(e.tabId!);
        if (sourceTab?.isSecret == true) {
          if (ref.read(servicesProvider).vaultUnlocked) {
            unawaited(ref.read(vaultDownloadsProvider.notifier).enqueue(e.url, fileName: e.fileName));
            ref.read(toastProvider.notifier).state = 'Téléchargement scellé démarré';
          } else {
            ref.read(toastProvider.notifier).state = 'Déverrouillez StrasseVault pour télécharger dans cet espace.';
          }
        } else {
          unawaited(ref.read(downloadsProvider.notifier).enqueue(e.url, fileName: e.fileName));
          ref.read(toastProvider.notifier).state = 'Téléchargement démarré';
        }
      case TrackersBlocked():
        _onBlocked(e);
      case FindChanged():
        final fs = ref.read(findProvider);
        if (fs.open) ref.read(findProvider.notifier).state = fs.copyWith(current: e.current, total: e.total);
      case ContextMenuRequested():
        ref.read(contextMenuProvider.notifier).state = e;
      case FullscreenChanged():
        ref.read(fullscreenProvider.notifier).state = e.fullscreen;
      case ExtensionsChanged():
        ref.invalidate(extensionsProvider);
      case EngineNotice():
        ref.read(toastProvider.notifier).state = e.message;
    }
  }

  void _onBlocked(TrackersBlocked e) {
    String? id = e.tabId;
    if (id == null && e.originHost != null) {
      for (final t in state.tabs) {
        if (hostOf(t.url) == e.originHost) id = t.id;
      }
    }
    id ??= state.activeId;
    if (id != null && _tab(id) != null) _patchTab(id, (t) => t.copyWith(blockedCount: t.blockedCount + e.count));
    final t = id == null ? null : _tab(id);
    if (t == null || !t.isSecret) unawaited(ref.read(statsRepoProvider).add(e.count));
  }

  void _onTabChanged(TabChanged e) {
    final t = _tab(e.tabId);
    if (t == null) return;
    final p = e.patch;
    var next = t;
    final newUrl = p['url'] as String?;
    if (newUrl != null && newUrl.isNotEmpty && newUrl != 'about:blank' && newUrl != t.url) {
      next = next.copyWith(url: newUrl, showHome: false, blockedCount: 0, title: '', translated: false);
    }
    final loading = p['isLoading'] as bool?;
    if (loading == true) _doneFor.remove(t.id);
    next = next.copyWith(
      title: p['title'] as String?,
      progress: (p['progress'] as num?)?.toDouble(),
      isLoading: loading,
      canGoBack: p['canGoBack'] as bool?,
      canGoForward: p['canGoForward'] as bool?,
      isSecure: p['isSecure'] as bool?,
    );
    state = state.copyWith(tabs: [for (final x in state.tabs) x.id == t.id ? next : x]);

    final title = p['title'] as String?;
    if (!t.isSecret && title != null && title.isNotEmpty && next.url.startsWith('http')) {
      unawaited(ref.read(historyRepoProvider).updateTitle(next.url, title));
    }
    final finished = loading == false || (p['progress'] as num?) == 1.0;
    if (finished && !next.showHome && next.url.startsWith('http') && _doneFor[t.id] != next.url) {
      _doneFor[t.id] = next.url;
      if (!t.isSecret) unawaited(ref.read(historyRepoProvider).add(next.url, next.title));
      unawaited(_afterLoad(next));
      _scheduleSave();
    }
  }

  Future<void> _afterLoad(TabState t) async {
    final s = ref.read(settingsProvider);
    final tools = ref.read(pageToolsProvider);
    final host = hostOf(t.url);
    try {
      if (tools.hiddenFor(host).isNotEmpty) await tools.applyHidden(t.id, host);
      if (s.b('videoGestures', true) && isMobilePlatform) await tools.enableVideoGestures(t.id);
      if (t.muted) await tools.setMuted(t.id, true);
      if (t.darkMode || s.forceDark) await _engine.setDarkMode(t.id, true);
      if (t.id != state.activeId) return;
      if (!t.isSecret && ref.read(servicesProvider).vaultUnlocked && s.b('autofillOffer', true) && await tools.hasLogin(t.id)) {
        final saved = await ref.read(passwordRepoProvider).forSite(Uri.parse(t.url).origin);
        if (saved.isNotEmpty) ref.read(bannerProvider.notifier).state = PageBanner('autofill', t.id, '${saved.length}');
      }
      final tr = ref.read(translatorProvider);
      if (s.b('autoTranslate', true) && tr.configured) {
        final lang = await tools.pageLanguage(t.id, tr);
        final target = s.str('translateTarget', I18n.code);
        if (lang.isNotEmpty && lang != target && ref.read(bannerProvider) == null) {
          ref.read(bannerProvider.notifier).state = PageBanner('translate', t.id, lang);
        }
      }
    } catch (_) {
      // les outils de page sont facultatifs
    }
  }

  String sessionDump() => jsonEncode([for (final t in state.tabs.where((x) => !x.isSecret && !x.showHome)) {'url': t.url, 'title': t.title}]);
  bool get isDesktop => Platform.isWindows;
}

final browserProvider = StateNotifierProvider<BrowserNotifier, BrowserState>((ref) => BrowserNotifier(ref));
