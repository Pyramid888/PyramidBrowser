import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:crypto/crypto.dart';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/strasse_vault.dart';
import '../../data/cipher.dart';
import '../../data/models.dart';
import '../../services/scripts.dart';
import '../browser_engine_controller.dart';
import 'webview2_profile_vault.dart';
import '../network_guard.dart';

class WebView2WindowsEngine implements BrowserEngineController {
  final StreamController<EngineEvent> _events = StreamController<EngineEvent>.broadcast();
  final Map<String, _WebView2Tab> _tabs = {};
  final Map<String, WebViewEnvironment> _containerEnvironments = {};
  final Map<String, WebView2ProfileVault> _containerVaults = {};
  final Map<String, String> _permissions = {};
  late final _WindowsExtensionApi _extensions = _WindowsExtensionApi(
    () => _environment,
    () => _tabs.values.any((tab) => tab.secret),
  );

  EngineConfig? _config;
  WebViewEnvironment? _environment;
  WebView2ProfileVault? _profileVault;
  Directory? _privateRoot;
  String? _runtimeVersion;
  String? _blockedNoticeHost;
  String? _activeTabId;
  bool _initialized = false;
  bool _disposed = false;

  static const Set<String> _privacyBlockedHosts = {
    'vortex.data.microsoft.com',
    'data.microsoft.com',
    'events.data.microsoft.com',
    'browser.pipe.aria.microsoft.com',
    'ads.microsoft.com',
    'ads.msn.com',
    'bat.bing.com',
    'clarity.ms',
    'settings-win.data.microsoft.com',
    'watson.telemetry.microsoft.com',
    'browser.events.data.microsoft.com',
    'self.events.data.microsoft.com',
    'telemetry.microsoft.com',
    'telemetry.urs.microsoft.com',
    'oca.telemetry.microsoft.com',
    'sqm.telemetry.microsoft.com',
    'choice.microsoft.com',
    'doubleclick.net',
    'googlesyndication.com',
    'googleadservices.com',
    'google-analytics.com',
    'googletagmanager.com',
    'connect.facebook.net',
    'facebook.net',
    'adnxs.com',
    'taboola.com',
    'outbrain.com',
    'scorecardresearch.com',
    'quantserve.com',
    'criteo.com',
    'adform.net',
  };

  @override
  String get name => 'WebView2';

  @override
  Stream<EngineEvent> get events => _events.stream;

  @override
  ExtensionApi get extensions => _extensions;

  String get runtimeVersion => _runtimeVersion ?? '';

  Iterable<WebViewEnvironment> get _allEnvironments sync* {
    if (_environment != null) yield _environment!;
    yield* _containerEnvironments.values;
    for (final tab in _tabs.values) {
      if (tab.privateEnvironment != null) yield tab.privateEnvironment!;
    }
  }

  @override
  Future<void> initialize(EngineConfig config) async {
    if (_initialized) {
      await applyConfig(config);
      return;
    }
    if (_disposed) throw StateError('Le moteur WebView2 a déjà été arrêté.');

    _config = config;
    final version = await WebViewEnvironment.getAvailableVersion();
    if (version == null) {
      throw StateError(
        'Le runtime Microsoft Edge WebView2 est absent. Installez le runtime Evergreen WebView2 puis relancez StrasseBrowser.',
      );
    }
    _runtimeVersion = version;

    final support = await getApplicationSupportDirectory();
    final profileKey = await KeyVault.readOrCreateBrowserMasterKey();
    _profileVault = WebView2ProfileVault(
      profileDirectory: Directory(p.join(support.path, 'webview2-profile')),
      vaultFile: File(p.join(support.path, 'webview2-profile.pvlt')),
      masterKey: profileKey,
    );
    try {
      await _profileVault!.restore();
    } on FormatException {
      final legacyArchive = File('${_profileVault!.vaultFile.path}.legacy-vault');
      if (await _profileVault!.vaultFile.exists() && !await legacyArchive.exists()) {
        await _profileVault!.vaultFile.rename(legacyArchive.path);
      }
      await _profileVault!.profileDirectory.create(recursive: true);
      _events.add(const EngineNotice(
        'Un ancien profil chiffré avec StrasseVault a été conservé pour migration ; un profil standard séparé a été créé.',
      ));
    }

    _privateRoot = Directory(p.join(support.path, 'webview2-private'));
    if (await _privateRoot!.exists()) await _privateRoot!.delete(recursive: true);
    await _privateRoot!.create(recursive: true);

    _environment = await _createEnvironment(
      _profileVault!.profileDirectory.path,
      isolationMode: config.isolationMode,
    );
    // The static manager-channel API is not implemented by the Windows
    // platform implementation. WebView2 uses its native default user agent
    // unless a mobile user agent is explicitly applied in setDesktopMode().
    _initialized = true;
    _events.add(EngineNotice('WebView2 $version prêt · profil StrasseBrowser isolé.'));
  }

  Future<WebViewEnvironment> _createEnvironment(
    String userDataFolder, {
    bool extensionsEnabled = true,
    bool isolationMode = false,
  }) async {
    await Directory(userDataFolder).create(recursive: true);
    return WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(
        userDataFolder: userDataFolder,
        allowSingleSignOnUsingOSPrimaryAccount: false,
        exclusiveUserDataFolderAccess: true,
        isCustomCrashReportingEnabled: true,
        enableTrackingPrevention: true,
        areBrowserExtensionsEnabled: extensionsEnabled,
        additionalBrowserArguments: [
          '--disable-sync',
          '--no-first-run',
          if (isolationMode) '--js-flags=--jitless',
          if (isolationMode) '--disable-webgl',
          if (isolationMode) '--disable-remote-fonts',
          if (isolationMode) '--force-webrtc-ip-handling-policy=disable_non_proxied_udp',
        ].join(' '),
      ),
    );
  }

  Future<WebViewEnvironment> _environmentFor(String? containerId) async {
    if (containerId == null || containerId.isEmpty) return _environment!;

    final existing = _containerEnvironments[containerId];
    if (existing != null) return existing;

    final support = await getApplicationSupportDirectory();
    final directoryName = sha256.convert(utf8.encode(containerId)).toString().substring(0, 24);
    final root = Directory(p.join(support.path, 'webview2-containers'));
    final profileDirectory = Directory(p.join(root.path, directoryName));
    final containerKey = await KeyVault.readOrCreateBrowserMasterKey();
    final vault = WebView2ProfileVault(
      profileDirectory: profileDirectory,
      vaultFile: File(p.join(root.path, '$directoryName.pvlt')),
      masterKey: containerKey,
    );
    try {
      await vault.restore();
    } on FormatException {
      final legacyArchive = File('${vault.vaultFile.path}.legacy-vault');
      if (await vault.vaultFile.exists() && !await legacyArchive.exists()) {
        await vault.vaultFile.rename(legacyArchive.path);
      }
      await profileDirectory.create(recursive: true);
    }

    final environment = await _createEnvironment(profileDirectory.path, isolationMode: _config?.isolationMode ?? false);
    _containerVaults[containerId] = vault;
    _containerEnvironments[containerId] = environment;
    return environment;
  }

  @override
  Future<void> applyConfig(EngineConfig config) async {
    _config = config;
    for (final tab in _tabs.values) {
      final controller = tab.controller;
      if (controller != null) await _applyPageScripts(tab, controller);
    }
  }

  @override
  Future<void> createTab(String id, {String? url, bool secret = false, bool desktopMode = false, String? containerId}) async {
    _ensureInitialized();
    if (_tabs.containsKey(id)) {
      if (url != null && url.isNotEmpty) await loadUrl(id, url);
      return;
    }

    WebViewEnvironment? privateEnvironment;
    Directory? privateDirectory;
    if (secret) {
      privateDirectory = Directory(p.join(_privateRoot!.path, 'tab-$id'));
      await privateDirectory.create(recursive: true);
      privateEnvironment = await _createEnvironment(
        privateDirectory.path,
        extensionsEnabled: false,
        isolationMode: true,
      );
    }
    final tabEnvironment = privateEnvironment ?? await _environmentFor(containerId);
    _tabs[id] = _WebView2Tab(
      id: id,
      secret: secret,
      desktopMode: desktopMode,
      url: url ?? '',
      containerId: containerId,
      environment: tabEnvironment,
      privateEnvironment: privateEnvironment,
      privateDirectory: privateDirectory,
    );
  }

  @override
  Future<void> closeTab(String id) async {
    final tab = _tabs.remove(id);
    if (tab == null) return;
    try {
      await InAppWebViewController.disposeKeepAlive(tab.keepAlive);
    } catch (_) {
      // Un onglet peut être fermé avant la création de sa vue native.
    }
    tab.controller = null;
    if (tab.privateEnvironment != null) await tab.privateEnvironment!.dispose();
    if (tab.privateDirectory != null && await tab.privateDirectory!.exists()) {
      await tab.privateDirectory!.delete(recursive: true);
    }
    if (_activeTabId == id) _activeTabId = null;
  }

  @override
  Future<void> selectTab(String id) async {
    _ensureInitialized();
    if (!_tabs.containsKey(id)) await createTab(id);
    _activeTabId = id;
  }

  String _normalizedUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    if (_config?.httpsOnly == true && uri.scheme == 'http' && uri.host.isNotEmpty) {
      return uri.replace(scheme: 'https').toString();
    }
    return url;
  }

  @override
  Future<void> loadUrl(String id, String url) async {
    final tab = _tabs[id];
    if (tab == null) return;
    final normalized = _normalizedUrl(url);
    tab.url = normalized;
    tab.title = '';
    final controller = tab.controller;
    if (controller != null) {
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(normalized)));
    }
    _events.add(TabChanged(id, {
      'url': normalized,
      'title': '',
      'isLoading': true,
      'progress': 0.05,
      'canGoBack': false,
      'canGoForward': false,
      'isSecure': Uri.tryParse(normalized)?.scheme == 'https',
    }));
  }

  @override
  Future<void> goBack(String id) async {
    final c = _tabs[id]?.controller;
    if (c != null && await c.canGoBack()) await c.goBack();
  }

  @override
  Future<void> goForward(String id) async {
    final c = _tabs[id]?.controller;
    if (c != null && await c.canGoForward()) await c.goForward();
  }

  @override
  Future<void> reload(String id) async {
    final controller = _tabs[id]?.controller;
    if (controller != null) await controller.reload();
  }

  @override
  Future<void> stop(String id) async {
    final controller = _tabs[id]?.controller;
    if (controller != null) await controller.stopLoading();
  }

  @override
  Future<void> setZoom(String id, double zoom) async {
    final tab = _tabs[id];
    final c = tab?.controller;
    if (tab == null || c == null) return;
    final bounded = zoom.clamp(0.5, 3.0).toDouble();
    if (bounded == tab.zoom) return;
    await c.zoomBy(zoomFactor: bounded / tab.zoom, animated: false);
    tab.zoom = bounded;
  }

  @override
  Future<void> setDesktopMode(String id, bool enabled) async {
    final tab = _tabs[id];
    final c = tab?.controller;
    if (tab == null || c == null || tab.desktopMode == enabled) return;
    tab.desktopMode = enabled;
    const mobileAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:120.0) Gecko/20100101 Firefox/120.0 Mobile';
    await c.setSettings(settings: InAppWebViewSettings(userAgent: enabled ? null : mobileAgent));
    final url = await c.getUrl();
    if (url != null) await c.loadUrl(urlRequest: URLRequest(url: url));
  }

  @override
  Future<void> setDarkMode(String id, bool enabled) async {
    await _tabs[id]?.controller?.evaluateJavascript(source: PyramidScripts.dark(enabled));
  }

  @override
  Future<FindResult> find(String id, String text, {bool forward = true}) async {
    final c = _tabs[id]?.controller;
    if (c == null || text.isEmpty) return const FindResult(0, 0);
    await c.findAllAsync(find: text);
    await c.findNext(forward: forward);
    return const FindResult(0, 0);
  }

  @override
  Future<void> clearFind(String id) async {
    final controller = _tabs[id]?.controller;
    if (controller != null) await controller.clearMatches();
  }

  @override
  Future<Uint8List?> captureThumbnail(String id) async {
    try {
      return await _tabs[id]?.controller?.takeScreenshot();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearAllData() async {
    for (final tab in _tabs.values) {
      final c = tab.controller;
      if (c == null) continue;
      try {
        await c.clearCache();
        await c.clearHistory();
        await c.clearSslPreferences();
        await c.evaluateJavascript(source: '''
          try { localStorage.clear(); } catch (_) {}
          try { sessionStorage.clear(); } catch (_) {}
          try { caches.keys().then(keys => Promise.all(keys.map(key => caches.delete(key)))); } catch (_) {}
          try { indexedDB.databases().then(dbs => dbs.forEach(db => db.name && indexedDB.deleteDatabase(db.name))); } catch (_) {}
        ''');
      } catch (_) {}
    }
    try {
      for (final environment in _allEnvironments) {
        await CookieManager.instance(webViewEnvironment: environment).deleteAllCookies();
      }
      await InAppWebViewController.clearAllCache(includeDiskFiles: true);
    } catch (_) {}
  }

  @override
  Future<void> clearSecretData() async {
    final ids = _tabs.values.where((tab) => tab.secret).map((tab) => tab.id).toList();
    for (final id in ids) {
      await closeTab(id);
    }
    if (_privateRoot != null && await _privateRoot!.exists()) {
      await _privateRoot!.delete(recursive: true);
      await _privateRoot!.create(recursive: true);
    }
  }

  @override
  Future<String?> evaluate(String tabId, String js) async {
    final c = _tabs[tabId]?.controller;
    if (c == null) return null;
    try {
      final result = await c.evaluateJavascript(source: js);
      if (result == null) return null;
      return result is String ? result : jsonEncode(result);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> exportPdf(String tabId) async {
    try {
      return await _tabs[tabId]?.controller?.createPdf();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> openDevTools(String tabId) async {
    final c = _tabs[tabId]?.controller;
    if (c == null) return;
    if (_config?.remoteDebugging != true) {
      _events.add(EngineNotice('Les outils développeur sont désactivés dans cette configuration.'));
      return;
    }
    await c.openDevTools();
  }

  @override
  Future<void> setSitePermission(String host, String type, String value) async {
    _permissions['${host.toLowerCase()}|${type.toLowerCase()}'] = value.toLowerCase();
  }

  @override
  Future<void> enterPip(String tabId) async {
    final controller = _tabs[tabId]?.controller;
    if (controller == null) return;
    try {
      await controller.evaluateJavascript(source: '''
        (async () => {
          const videos = Array.from(document.querySelectorAll('video'));
          const video = videos.find((item) => !item.paused && item.readyState >= 2) || videos[0];
          if (!video || !document.pictureInPictureEnabled || !video.requestPictureInPicture) {
            return false;
          }
          await video.requestPictureInPicture();
          return true;
        })()
      ''');
    } catch (_) {
      _events.add(const EngineNotice('Le mode Picture-in-Picture n’est pas disponible pour cette page.'));
    }
  }

  @override
  Future<bool> pinShortcut(String title, String url) async => false;

  @override
  Widget buildView(String tabId) {
    _ensureInitialized();
    final tab = _tabs.putIfAbsent(
      tabId,
      () => _WebView2Tab(id: tabId, secret: false, desktopMode: true, url: '', environment: _environment!),
    );
    return _WebView2TabView(key: ValueKey<String>('webview2-$tabId'), engine: this, tab: tab);
  }

  @override
  Future<void> setViewVisible(bool visible) async {}

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    for (final id in _tabs.keys.toList()) {
      await closeTab(id);
    }
    await _environment?.dispose();
    _environment = null;
    for (final environment in _containerEnvironments.values) {
      await environment.dispose();
    }
    _containerEnvironments.clear();
    if (_profileVault != null) {
      await _profileVault!.seal();
      _profileVault!.dispose();
    }
    for (final vault in _containerVaults.values) {
      await vault.seal();
      vault.dispose();
    }
    _containerVaults.clear();
    if (_privateRoot != null && await _privateRoot!.exists()) {
      await _privateRoot!.delete(recursive: true);
    }
    await _events.close();
    _initialized = false;
    _disposed = true;
  }

  Future<void> _onWebViewCreated(_WebView2Tab tab, InAppWebViewController controller) async {
    tab.controller = controller;
    await _applyPageScripts(tab, controller);
    await _refreshTab(tab);
  }

  static const String _isolationScriptGroupName = 'strasse-browser-isolation';

  List<UserScript> _initialUserScripts(_WebView2Tab tab) {
    if (_config?.isolationMode != true && !tab.secret) return const <UserScript>[];
    return <UserScript>[
      UserScript(
        groupName: _isolationScriptGroupName,
        source: _isolationPageScript,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
        allowedOriginRules: const {'*'},
      ),
    ];
  }

  Future<void> _applyPageScripts(_WebView2Tab tab, InAppWebViewController c) async {
    final config = _config;
    if (config == null) return;
    try {
      await c.removeUserScriptsByGroupName(groupName: _isolationScriptGroupName);
      final isolated = config.isolationMode || tab.secret;
      if (isolated) {
        await c.addUserScript(
          userScript: UserScript(
            groupName: _isolationScriptGroupName,
            source: _isolationPageScript,
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            forMainFrameOnly: false,
            allowedOriginRules: const {'*'},
          ),
        );
        await c.evaluateJavascript(source: _isolationPageScript);
      }
      if (config.fingerprintScript.isNotEmpty) await c.evaluateJavascript(source: config.fingerprintScript);
      if (config.textScale != 1.0) {
        final scale = config.textScale.clamp(0.7, 1.8);
        await c.evaluateJavascript(source: '''
          document.documentElement.style.setProperty('font-size', '${(scale * 100).round()}%', 'important');
        ''');
      }
    } catch (_) {}
  }

  static const String _isolationPageScript = r'''
    (() => {
      if (window.__strasseIsolationApplied) return;
      Object.defineProperty(window, '__strasseIsolationApplied', { value: true });
      const block = () => { throw new DOMException('Blocked by StrasseBrowser isolation mode', 'NotAllowedError'); };
      try {
        const original = HTMLCanvasElement.prototype.getContext;
        HTMLCanvasElement.prototype.getContext = function(type, ...args) {
          const value = String(type || '').toLowerCase();
          if (value === 'webgl' || value === 'webgl2' || value === 'experimental-webgl') return null;
          return original.call(this, type, ...args);
        };
      } catch (_) {}
      try {
        if (window.RTCPeerConnection) {
          Object.defineProperty(window, 'RTCPeerConnection', { configurable: false, value: undefined });
        }
        if (window.webkitRTCPeerConnection) {
          Object.defineProperty(window, 'webkitRTCPeerConnection', { configurable: false, value: undefined });
        }
      } catch (_) {}
      try {
        if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia) {
          navigator.mediaDevices.getUserMedia = block;
          navigator.mediaDevices.getDisplayMedia = block;
        }
      } catch (_) {}
      try {
        for (const name of ['Accelerometer','Gyroscope','Magnetometer','AbsoluteOrientationSensor','RelativeOrientationSensor','AmbientLightSensor']) {
          if (name in window) Object.defineProperty(window, name, { configurable: false, value: undefined });
        }
      } catch (_) {}
    })();
  ''';

  Future<void> _refreshTab(_WebView2Tab tab) async {
    final c = tab.controller;
    if (c == null) return;
    try {
      final url = await c.getUrl();
      final title = await c.getTitle();
      tab.url = url?.toString() ?? tab.url;
      tab.title = title ?? tab.title;
      _events.add(TabChanged(tab.id, {
        'url': tab.url,
        'title': tab.title,
        'isLoading': false,
        'progress': 1.0,
        'canGoBack': await c.canGoBack(),
        'canGoForward': await c.canGoForward(),
        'isSecure': Uri.tryParse(tab.url)?.scheme == 'https',
      }));
    } catch (_) {}
  }

  void _onLoadStart(_WebView2Tab tab, WebUri? url) {
    if (url != null) tab.url = url.toString();
    _events.add(TabChanged(tab.id, {
      'url': tab.url,
      'title': tab.title,
      'isLoading': true,
      'progress': 0.05,
      'isSecure': Uri.tryParse(tab.url)?.scheme == 'https',
    }));
  }

  Future<void> _onLoadStop(_WebView2Tab tab, WebUri? url) async {
    if (url != null) tab.url = url.toString();
    final c = tab.controller;
    if (c != null) {
      await _applyPageScripts(tab, c);
      await _refreshTab(tab);
    }
  }

  void _onProgress(_WebView2Tab tab, int progress) {
    _events.add(TabChanged(tab.id, {
      'url': tab.url,
      'title': tab.title,
      'isLoading': progress < 100,
      'progress': progress / 100,
      'isSecure': Uri.tryParse(tab.url)?.scheme == 'https',
    }));
  }

  Future<void> _onTitleChanged(_WebView2Tab tab, String? title) async {
    if (title != null) tab.title = title;
    _events.add(TabChanged(tab.id, {'title': tab.title}));
  }

  WebResourceResponse? _intercept(_WebView2Tab tab, WebResourceRequest request) {
    final uri = Uri.tryParse(request.url.toString());
    if (uri == null || uri.host.isEmpty) return null;
    final host = uri.host.toLowerCase();
    final isLocalDestination = isPrivateNetworkHost(host);
    final extension = p.extension(uri.path).toLowerCase();
    final isIsolationFont = (_config?.isolationMode == true || tab.secret) &&
        const {'.woff', '.woff2', '.ttf', '.otf', '.eot'}.contains(extension);
    final isPrivacyHost = _privacyBlockedHosts.any((domain) => host == domain || host.endsWith('.$domain'));
    final rules = _config?.adblock == true ? _config?.rules : null;
    final isRuleHost = rules?.domains.any((domain) => host == domain || host.endsWith('.$domain')) ?? false;
    final fullUrl = uri.toString().toLowerCase();
    final isRulePattern = rules?.patterns.any((pattern) => fullUrl.contains(pattern.toLowerCase())) ?? false;
    if (!isLocalDestination && !isIsolationFont && !isPrivacyHost && !isRuleHost && !isRulePattern) return null;
    if (_blockedNoticeHost != host) {
      _blockedNoticeHost = host;
      _events.add(TrackersBlocked(tabId: tab.id, originHost: host, count: 1));
    }
    return WebResourceResponse(
      contentType: 'text/plain',
      contentEncoding: 'utf-8',
      data: Uint8List(0),
      headers: const {'content-type': 'text/plain', 'cache-control': 'no-store'},
      statusCode: 403,
      reasonPhrase: 'Blocked',
    );
  }

  bool _isNavigationBlocked(WebUri? url) {
    if (url == null) return true;
    final uri = Uri.tryParse(url.toString());
    if (uri == null) return true;

    final scheme = uri.scheme.toLowerCase();
    final isWebPage = scheme == 'http' || scheme == 'https';
    final isBlob = scheme == 'blob';
    final isBlankPage = scheme == 'about' && uri.toString().toLowerCase() == 'about:blank';

    // Block file/content/JavaScript and browser-internal schemes even when the
    // parsed URL has no host. Only normal web origins and inert internal pages
    // are eligible for top-level navigation.
    if (!isWebPage && !isBlob && !isBlankPage) return true;
    if (isWebPage && uri.host.isEmpty) return true;
    if (!isWebPage) return false;

    final host = uri.host.toLowerCase();
    return isPrivateNetworkHost(host) || _privacyBlockedHosts.any((domain) => host == domain || host.endsWith('.$domain'));
  }

  Future<PermissionResponse> _permissionResponse(_WebView2Tab tab, PermissionRequest request) async {
    if (tab.secret || _config?.isolationMode == true) {
      return PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      );
    }
    final host = Uri.tryParse(request.origin.toString())?.host.toLowerCase() ?? '';
    final resources = request.resources;
    final canGrant = resources.isNotEmpty && resources.every((resource) {
      final r = resource.toString().toLowerCase();
      final type = r.contains('camera')
          ? 'camera'
          : r.contains('microphone')
              ? 'microphone'
              : r.contains('geolocation')
                  ? 'geolocation'
                  : r;
      return _permissions['$host|$type'] == 'allow';
    });
    return PermissionResponse(
      resources: resources,
      action: canGrant ? PermissionResponseAction.GRANT : PermissionResponseAction.DENY,
    );
  }

  void _ensureInitialized() {
    if (!_initialized || _disposed || _environment == null) {
      throw StateError('Le moteur WebView2 n’est pas initialisé.');
    }
  }
}

class _WebView2Tab {
  final String id;
  final bool secret;
  final InAppWebViewKeepAlive keepAlive = InAppWebViewKeepAlive();
  final WebViewEnvironment environment;
  final WebViewEnvironment? privateEnvironment;
  final Directory? privateDirectory;
  final String? containerId;
  bool desktopMode;
  String url;
  String title = '';
  double zoom = 1.0;
  InAppWebViewController? controller;

  _WebView2Tab({
    required this.id,
    required this.secret,
    required this.desktopMode,
    required this.url,
    this.containerId,
    required this.environment,
    this.privateEnvironment,
    this.privateDirectory,
  });
}

class _WebView2TabView extends StatelessWidget {
  final WebView2WindowsEngine engine;
  final _WebView2Tab tab;

  const _WebView2TabView({super.key, required this.engine, required this.tab});

  @override
  Widget build(BuildContext context) {
    return InAppWebView(
      key: ValueKey<String>('webview2-native-${tab.id}'),
      webViewEnvironment: tab.environment,
      keepAlive: tab.keepAlive,
      initialUrlRequest: tab.url.isEmpty ? null : URLRequest(url: WebUri(tab.url)),
      initialUserScripts: UnmodifiableListView<UserScript>(engine._initialUserScripts(tab)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        isInspectable: false,
        reputationCheckingRequired: false,
        useShouldInterceptRequest: true,
        useShouldOverrideUrlLoading: true,
        supportMultipleWindows: false,
        javaScriptCanOpenWindowsAutomatically: false,
        mediaPlaybackRequiresUserGesture: false,
        allowFileAccess: false,
        allowContentAccess: false,
        allowFileAccessFromFileURLs: false,
        allowUniversalAccessFromFileURLs: false,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
        cacheEnabled: true,
        supportZoom: true,
        useOnDownloadStart: true,
      ),
      onWebViewCreated: (controller) => unawaited(engine._onWebViewCreated(tab, controller)),
      onLoadStart: (controller, url) => engine._onLoadStart(tab, url),
      onLoadStop: (controller, url) => unawaited(engine._onLoadStop(tab, url)),
      onProgressChanged: (controller, progress) => engine._onProgress(tab, progress),
      onTitleChanged: (controller, title) => unawaited(engine._onTitleChanged(tab, title)),
      onFindResultReceived: (controller, activeMatchOrdinal, numberOfMatches, isDoneCounting) {
        engine._events.add(FindChanged(tab.id, activeMatchOrdinal + 1, numberOfMatches));
      },
      onUpdateVisitedHistory: (controller, url, isReload) {
        if (url != null) {
          tab.url = url.toString();
          unawaited(engine._refreshTab(tab));
        }
      },
      onPermissionRequest: (controller, request) => engine._permissionResponse(tab, request),
      shouldInterceptRequest: (controller, request) async => engine._intercept(tab, request),
      shouldOverrideUrlLoading: (controller, action) async {
        final requestedUrl = action.request.url;
        if (engine._isNavigationBlocked(requestedUrl)) {
          engine._events.add(TrackersBlocked(
            tabId: tab.id,
            originHost: Uri.tryParse(requestedUrl?.toString() ?? '')?.host,
            count: 1,
          ));
          return NavigationActionPolicy.CANCEL;
        }

        final requestedUri = Uri.tryParse(requestedUrl?.toString() ?? '');
        if (requestedUri != null &&
            requestedUri.scheme.toLowerCase() == 'http' &&
            engine._config?.httpsOnly == true) {
          final upgraded = requestedUri.replace(scheme: 'https');
          await controller.loadUrl(
            urlRequest: URLRequest(url: WebUri(upgraded.toString())),
          );
          return NavigationActionPolicy.CANCEL;
        }
        return NavigationActionPolicy.ALLOW;
      },
      onEnterFullscreen: (controller) => engine._events.add(FullscreenChanged(tab.id, true)),
      onExitFullscreen: (controller) => engine._events.add(FullscreenChanged(tab.id, false)),
      onDownloadStartRequest: (controller, request) {
        engine._events.add(DownloadRequested(
          tabId: tab.id,
          url: request.url.toString(),
          fileName: request.suggestedFilename,
          mimeType: request.mimeType,
          contentLength: request.contentLength ?? -1,
        ));
      },
    );
  }
}

class _WindowsExtensionApi implements ExtensionApi {
  final WebViewEnvironment? Function() _environment;
  final bool Function() _hasSecretTabs;
  static const String _channelPrefix = 'com.pichillilorenzo/flutter_webview_environment_';

  _WindowsExtensionApi(this._environment, this._hasSecretTabs);

  @override
  bool get supportsXpi => false;

  @override
  List<String> get importExtensions => const ['zip'];

  MethodChannel _channel() {
    final environment = _environment();
    if (environment == null) {
      throw StateError('Le profil WebView2 standard n’est pas prêt.');
    }
    return MethodChannel('$_channelPrefix' + environment.id);
  }

  Future<dynamic> _invoke(String action, [Map<String, dynamic> arguments = const {}]) {
    if (action != 'list' && _hasSecretTabs()) {
      throw StateError('La gestion des extensions est désactivée tant que StrasseVault est ouvert.');
    }
    return _channel().invokeMethod<dynamic>(
      'strasseExtensions',
      <String, dynamic>{'action': action, ...arguments},
    );
  }

  Future<Directory> _extensionRoot() async {
    final support = await getApplicationSupportDirectory();
    final root = Directory(p.join(support.path, 'strasse-browser-extensions'));
    await root.create(recursive: true);
    return root;
  }

  Future<File> _registryFile() async {
    final root = await _extensionRoot();
    return File(p.join(root.path, 'installed-extensions.json'));
  }

  Future<Map<String, dynamic>> _readRegistry() async {
    final file = await _registryFile();
    if (!await file.exists()) return <String, dynamic>{};
    try {
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _writeRegistry(Map<String, dynamic> registry) async {
    final file = await _registryFile();
    final temporary = File(file.path + '.tmp');
    if (await temporary.exists()) await temporary.delete();
    await temporary.writeAsString(jsonEncode(registry), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  @override
  Future<List<ExtensionInfo>> list() async {
    final raw = await _invoke('list') as List<dynamic>? ?? const [];
    final registry = await _readRegistry();
    return raw.map((value) {
      final item = Map<String, dynamic>.from(value as Map);
      final id = item['id'] as String;
      final metadata = registry[id] is Map
          ? Map<String, dynamic>.from(registry[id] as Map)
          : <String, dynamic>{};
      return ExtensionInfo(
        id: id,
        name: metadata['name'] as String? ?? item['name'] as String? ?? 'Extension WebView2',
        version: metadata['version'] as String? ?? 'Manifest V3',
        description: metadata['description'] as String? ?? 'Extension Chromium installée dans le profil standard WebView2.',
        enabled: item['enabled'] as bool? ?? false,
        kind: ExtensionKind.webExtension,
        hasPopup: false,
        removable: true,
      );
    }).toList(growable: false);
  }

  @override
  Future<void> installFromUrl(String url) async {
    throw UnsupportedError('Sur Windows, importez un dossier ou une archive ZIP contenant une extension Chromium Manifest V3. Les fichiers .crx et les archives XPI ne sont pas acceptés.');
  }

  @override
  Future<void> installFromFile(String path) async {
    final package = await WebView2ExtensionPackage.extract(path);
    final id = await _invoke('add', {'path': package.directory.path}) as String;
    final registry = await _readRegistry();
    final previous = registry[id] is Map
        ? Map<String, dynamic>.from(registry[id] as Map)
        : <String, dynamic>{};
    final root = await _extensionRoot();
    final relative = p.relative(package.directory.path, from: root.path);
    if (!p.isWithin(root.path, package.directory.path)) {
      throw StateError('Le dossier de l’extension est en dehors du répertoire StrasseBrowser.');
    }
    registry[id] = <String, String>{
      'name': package.manifest.name,
      'version': package.manifest.version,
      'description': package.manifest.description,
      'directory': relative,
    };
    await _writeRegistry(registry);

    final previousDirectory = previous['directory'];
    if (previousDirectory is String && previousDirectory != relative) {
      final oldPath = p.normalize(p.join(root.path, previousDirectory));
      if (p.isWithin(root.path, oldPath)) {
        final oldDirectory = Directory(oldPath);
        if (await oldDirectory.exists()) await oldDirectory.delete(recursive: true);
      }
    }
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    await _invoke('setEnabled', {'id': id, 'enabled': enabled});
  }

  @override
  Future<void> uninstall(String id) async {
    await _invoke('remove', {'id': id});
    final registry = await _readRegistry();
    final metadata = registry.remove(id);
    await _writeRegistry(registry);
    if (metadata is Map && metadata['directory'] is String) {
      final root = await _extensionRoot();
      final directory = p.normalize(p.join(root.path, metadata['directory'] as String));
      if (p.isWithin(root.path, directory)) {
        final entityType = await FileSystemEntity.type(directory, followLinks: false);
        if (entityType == FileSystemEntityType.directory) {
          await Directory(directory).delete(recursive: true);
        }
      }
    }
  }

  @override
  Future<PopupHandle?> openPopup(String id) async => null;
}

class WebView2ExtensionManifest {
  final String name;
  final String version;
  final String description;
  final List<String> permissions;
  final List<String> hostPermissions;

  const WebView2ExtensionManifest({
    required this.name,
    required this.version,
    required this.description,
    required this.permissions,
    required this.hostPermissions,
  });
}

class WebView2ExtensionPackage {
  final Directory directory;
  final WebView2ExtensionManifest manifest;

  const WebView2ExtensionPackage({
    required this.directory,
    required this.manifest,
  });

  static Future<WebView2ExtensionManifest> inspect(String sourcePath) async {
    final directoryType = await FileSystemEntity.type(sourcePath, followLinks: false);
    if (directoryType == FileSystemEntityType.directory) {
      final manifestFile = File(p.join(sourcePath, 'manifest.json'));
      if (!await manifestFile.exists()) {
        throw const FormatException('Le dossier choisi ne contient pas manifest.json à sa racine.');
      }
      return _parseManifest(utf8.decode(await manifestFile.readAsBytes()));
    }
    final archive = await _readArchive(sourcePath);
    return _manifest(archive).manifest;
  }

  static Future<WebView2ExtensionPackage> extract(String sourcePath) async {
    final sourceType = await FileSystemEntity.type(sourcePath, followLinks: false);
    if (sourceType == FileSystemEntityType.directory) {
      return _copyDirectory(sourcePath);
    }
    return _extractArchive(sourcePath);
  }

  static Future<WebView2ExtensionPackage> _extractArchive(String archivePath) async {
    final file = File(archivePath);
    if (!await file.exists()) throw const FileSystemException('Archive d’extension introuvable.');
    final archiveBytes = await file.readAsBytes();
    if (archiveBytes.isEmpty || archiveBytes.length > 50 * 1024 * 1024) {
      throw const FormatException('L’archive d’extension dépasse la taille autorisée.');
    }
    final archive = ZipDecoder().decodeBytes(archiveBytes, verify: true);
    final inspected = _manifest(archive);
    final entries = archive.files;
    if (entries.length > 2500) {
      throw const FormatException('L’archive contient trop de fichiers.');
    }
    var expandedSize = 0;
    for (final entry in entries) {
      if (entry.size < 0 || entry.size > 32 * 1024 * 1024) {
        throw const FormatException('Un fichier de l’extension dépasse la taille autorisée.');
      }
      expandedSize += entry.size;
      if (expandedSize > 120 * 1024 * 1024) {
        throw const FormatException('La taille décompressée de l’extension est trop importante.');
      }
    }

    final root = await _extensionRoot();
    final digest = sha256.convert(archiveBytes).toString().substring(0, 24);
    final destination = Directory(p.join(root.path, digest));
    if (await destination.exists()) {
      if (await File(p.join(destination.path, 'manifest.json')).exists()) {
        return WebView2ExtensionPackage(directory: destination, manifest: inspected.manifest);
      }
      await destination.delete(recursive: true);
    }

    final staging = Directory(p.join(root.path, '.$digest-' + DateTime.now().microsecondsSinceEpoch.toString() + '.tmp'));
    await staging.create(recursive: true);
    try {
      for (final entry in entries) {
        if (!entry.isFile || entry.isSymbolicLink) continue;
        final normalized = _safeArchivePath(entry.name);
        if (!normalized.startsWith(inspected.prefix)) continue;
        final relative = normalized.substring(inspected.prefix.length);
        if (relative.isEmpty) continue;
        final outputPath = p.normalize(p.join(staging.path, relative));
        if (!p.isWithin(staging.path, outputPath)) {
          throw const FormatException('Un chemin de fichier sort du dossier de l’extension.');
        }
        final output = File(outputPath);
        await output.parent.create(recursive: true);
        await output.writeAsBytes(entry.content, flush: true);
      }
      if (!await File(p.join(staging.path, 'manifest.json')).exists()) {
        throw const FormatException('Le fichier manifest.json est absent à la racine de l’extension.');
      }
      await staging.rename(destination.path);
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
    return WebView2ExtensionPackage(directory: destination, manifest: inspected.manifest);
  }

  static Future<WebView2ExtensionPackage> _copyDirectory(String sourcePath) async {
    final source = Directory(sourcePath).absolute;
    final manifestFile = File(p.join(source.path, 'manifest.json'));
    if (!await manifestFile.exists()) {
      throw const FormatException('Le dossier choisi ne contient pas manifest.json à sa racine.');
    }
    final manifest = _parseManifest(utf8.decode(await manifestFile.readAsBytes()));
    final files = <({File source, String relative, int size})>[];
    var totalSize = 0;

    await for (final entity in source.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final fileType = await FileSystemEntity.type(entity.path, followLinks: false);
      if (fileType != FileSystemEntityType.file) continue;
      final relativePath = p.relative(entity.path, from: source.path).split(p.separator).join('/');
      final relative = _safeArchivePath(relativePath);
      final size = await entity.length();
      if (size > 32 * 1024 * 1024) {
        throw const FormatException('Un fichier de l’extension dépasse 32 Mo.');
      }
      totalSize += size;
      if (files.length >= 2500 || totalSize > 120 * 1024 * 1024) {
        throw const FormatException('Le dossier de l’extension dépasse les limites autorisées.');
      }
      files.add((source: entity, relative: relative, size: size));
    }

    if (!files.any((entry) => entry.relative == 'manifest.json')) {
      throw const FormatException('Le manifeste de l’extension n’a pas pu être lu.');
    }

    final root = await _extensionRoot();
    final digestInput = BytesBuilder(copy: false);
    final sortedFiles = files.toList()..sort((a, b) => a.relative.compareTo(b.relative));
    for (final entry in sortedFiles) {
      digestInput.add(utf8.encode(entry.relative));
      digestInput.addByte(0);
      digestInput.add(await entry.source.readAsBytes());
    }
    final digest = sha256.convert(digestInput.takeBytes()).toString().substring(0, 24);
    final destination = Directory(p.join(root.path, digest));
    if (await destination.exists()) {
      if (await File(p.join(destination.path, 'manifest.json')).exists()) {
        return WebView2ExtensionPackage(directory: destination, manifest: manifest);
      }
      await destination.delete(recursive: true);
    }

    final staging = Directory(p.join(root.path, '.$digest-' + DateTime.now().microsecondsSinceEpoch.toString() + '.tmp'));
    await staging.create(recursive: true);
    try {
      for (final entry in files) {
        final outputPath = p.normalize(p.join(staging.path, entry.relative));
        if (!p.isWithin(staging.path, outputPath)) {
          throw const FormatException('Un chemin de fichier sort du dossier de l’extension.');
        }
        final output = File(outputPath);
        await output.parent.create(recursive: true);
        await entry.source.copy(output.path);
      }
      await staging.rename(destination.path);
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
    return WebView2ExtensionPackage(directory: destination, manifest: manifest);
  }

  static Future<Directory> _extensionRoot() async {
    final support = await getApplicationSupportDirectory();
    final root = Directory(p.join(support.path, 'strasse-browser-extensions'));
    await root.create(recursive: true);
    return root;
  }

  static Future<Archive> _readArchive(String path) async {
    final file = File(path);
    if (!await file.exists()) throw const FileSystemException('Archive d’extension introuvable.');
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > 50 * 1024 * 1024) {
      throw const FormatException('L’archive d’extension dépasse la taille autorisée.');
    }
    return ZipDecoder().decodeBytes(bytes, verify: true);
  }

  static ({WebView2ExtensionManifest manifest, String prefix}) _manifest(Archive archive) {
    final manifests = archive.files.where((entry) {
      if (!entry.isFile || entry.isSymbolicLink) return false;
      final path = _safeArchivePath(entry.name);
      return path.split('/').last == 'manifest.json';
    }).toList();
    if (manifests.length != 1) {
      throw const FormatException('L’archive doit contenir exactement un fichier manifest.json.');
    }
    final path = _safeArchivePath(manifests.single.name);
    final slash = path.lastIndexOf('/');
    final prefix = slash < 0 ? '' : path.substring(0, slash + 1);
    final manifest = _parseManifest(utf8.decode(manifests.single.content));
    return (manifest: manifest, prefix: prefix);
  }

  static WebView2ExtensionManifest _parseManifest(String source) {
    final dynamic decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> || decoded['manifest_version'] != 3) {
      throw const FormatException('Seules les extensions Chromium Manifest V3 sont prises en charge sur Windows.');
    }
    final rawPermissions = decoded['permissions'] as List? ?? const [];
    final rawHostPermissions = decoded['host_permissions'] as List? ?? const [];
    final permissions = rawPermissions.whereType<String>().toSet().toList()..sort();
    final hosts = rawHostPermissions.whereType<String>().toSet().toList()..sort();
    final name = (decoded['name'] as String? ?? '').trim();
    final version = (decoded['version'] as String? ?? '').trim();
    if (name.isEmpty || version.isEmpty) {
      throw const FormatException('Le nom ou la version manque dans le manifeste de l’extension.');
    }
    return WebView2ExtensionManifest(
      name: name,
      version: version,
      description: (decoded['description'] as String? ?? '').trim(),
      permissions: permissions,
      hostPermissions: hosts,
    );
  }

  static String _safeArchivePath(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    if (normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized) ||
        normalized.split('/').contains('..')) {
      throw const FormatException('L’archive contient un chemin interdit.');
    }
    return normalized.split('/').where((part) => part.isNotEmpty && part != '.').join('/');
  }
}
