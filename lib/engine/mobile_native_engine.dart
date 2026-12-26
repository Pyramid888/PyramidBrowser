import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../data/strasse_vault.dart';
import '../data/cipher.dart';
import 'network_guard.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../data/models.dart';
import 'ios_content_script_package.dart';
import 'browser_engine_controller.dart';

const _channel = MethodChannel('strasse/engine');
const _events = EventChannel('strasse/engine/events');

Map<String, dynamic> _configToMap(EngineConfig c) => {
      'httpsOnly': c.httpsOnly,
      'isolationMode': c.isolationMode,
      'dohUri': c.dohUri,
      'resistFingerprinting': c.resistFingerprinting,
      'adblock': c.adblock,
      'textScale': c.textScale,
      'cookiePolicy': c.cookiePolicy,
      'remoteDebugging': c.remoteDebugging,
      'fingerprintScript': c.fingerprintScript,
      'darkScript': c.darkScript,
      'findScript': c.findScript,
      'probeScript': c.probeScript,
      // Android : règles consommées par l'extension Pyramid Shield (GeckoView)
      'shieldRules': Platform.isAndroid ? c.rules.toShieldJson() : '',
      // iOS : règles WKContentRuleList + domaines pour le compteur de traqueurs
      'webkitRules': Platform.isIOS ? c.rules.toWebKitJson() : '',
      'blockHosts': Platform.isIOS ? c.rules.domains : const <String>[],
    };

/// Implémentation commune Android (GeckoView, Kotlin) et iOS (WKWebView, Swift) :
/// les deux plateformes exposent le même protocole MethodChannel / EventChannel / PlatformView.
class MobileNativeEngine implements BrowserEngineController {
  final StreamController<EngineEvent> _ctrl = StreamController<EngineEvent>.broadcast();
  StreamSubscription<dynamic>? _sub;
  late final _MobileExtensions _ext = _MobileExtensions(this);
  final Set<String> _legacyIosExtensionPaths = <String>{};

  @override
  String get name => Platform.isAndroid ? 'GeckoView' : 'WebKit';

  @override
  Stream<EngineEvent> get events => _ctrl.stream;

  @override
  ExtensionApi get extensions => _ext;

  @override
  Future<void> initialize(EngineConfig config) async {
    _sub = _events.receiveBroadcastStream().listen(_onEvent, onError: (_) {});
    if (Platform.isIOS) await _restoreIosExtensionFiles();
    await _channel.invokeMethod('init', _configToMap(config));
  }

  Future<List<String>> _iosExtensionStoragePaths() async {
    if (!Platform.isIOS) return const [];
    final raw = await _channel.invokeMethod<List<dynamic>>('extensionStoragePaths') ?? const [];
    return raw.whereType<String>().toSet().toList();
  }

  Future<void> _restoreIosExtensionFiles() async {
    final browserKey = await KeyVault.readOrCreateBrowserMasterKey();
    try {
      for (final path in await _iosExtensionStoragePaths()) {
        try {
          await StrasseVault.restoreFile(
            sealedFile: File('$path.pvlt'),
            clearFile: File(path),
            purpose: 'ios-extension-file-$path',
            rootKeyOverride: browserKey,
          );
        } catch (_) {
          _legacyIosExtensionPaths.add(path);
        }
      }
    } finally {
      browserKey.fillRange(0, browserKey.length, 0);
    }
  }

  Future<void> _migrateLegacyIosExtensionFiles() async {
    if (!Platform.isIOS || !StrasseVault.isUnlocked || _legacyIosExtensionPaths.isEmpty) return;
    final vaultKey = StrasseVault.requireMasterKey();
    final browserKey = await KeyVault.readOrCreateBrowserMasterKey();
    try {
      for (final path in _legacyIosExtensionPaths.toList()) {
        final sealedFile = File('$path.pvlt');
        final clearFile = File(path);
        try {
          await StrasseVault.restoreFile(
            sealedFile: sealedFile,
            clearFile: clearFile,
            purpose: 'ios-extension-file-$path',
            rootKeyOverride: vaultKey,
          );
          await StrasseVault.sealFile(
            clearFile: clearFile,
            sealedFile: sealedFile,
            purpose: 'ios-extension-file-$path',
            rootKeyOverride: browserKey,
          );
          _legacyIosExtensionPaths.remove(path);
        } catch (_) {
          if (await clearFile.exists()) {
            try {
              await StrasseVault.sealFile(
                clearFile: clearFile,
                sealedFile: sealedFile,
                purpose: 'ios-extension-file-$path',
                rootKeyOverride: vaultKey,
              );
            } catch (_) {}
          }
        }
      }
    } finally {
      vaultKey.fillRange(0, vaultKey.length, 0);
      browserKey.fillRange(0, browserKey.length, 0);
    }
  }

  Future<void> _sealIosExtensionFiles() async {
    final browserKey = await KeyVault.readOrCreateBrowserMasterKey();
    try {
      for (final path in await _iosExtensionStoragePaths()) {
        await StrasseVault.sealFile(
          clearFile: File(path),
          sealedFile: File('$path.pvlt'),
          purpose: 'ios-extension-file-$path',
          rootKeyOverride: browserKey,
        );
      }
    } finally {
      browserKey.fillRange(0, browserKey.length, 0);
    }
  }

  void _onEvent(dynamic raw) {
    if (raw is! Map) return;
    final m = Map<String, dynamic>.from(raw);
    final id = m['tabId'] as String?;
    switch (m['type']) {
      case 'tab':
        if (id != null) _ctrl.add(TabChanged(id, Map<String, dynamic>.from(m['patch'] as Map)));
        break;
      case 'newTab':
        _ctrl.add(NewTabRequested(id ?? '', m['url'] as String? ?? ''));
        break;
      case 'download':
        _ctrl.add(DownloadRequested(
          tabId: id,
          url: m['url'] as String,
          fileName: m['fileName'] as String?,
          mimeType: m['mime'] as String?,
          contentLength: (m['length'] as num?)?.toInt() ?? -1,
        ));
        break;
      case 'blocked':
        _ctrl.add(TrackersBlocked(tabId: id, originHost: m['origin'] as String?, count: (m['count'] as num?)?.toInt() ?? 1));
        break;
      case 'find':
        if (id != null) _ctrl.add(FindChanged(id, (m['current'] as num).toInt(), (m['total'] as num).toInt()));
        break;
      case 'contextMenu':
        if (id != null) _ctrl.add(ContextMenuRequested(id, m['link'] as String?, m['image'] as String?));
        break;
      case 'extensions':
        _ctrl.add(const ExtensionsChanged());
        break;
      case 'fullscreen':
        if (id != null) _ctrl.add(FullscreenChanged(id, m['value'] as bool? ?? false));
        break;
      case 'notice':
        _ctrl.add(EngineNotice(m['message'] as String? ?? ''));
        break;
    }
  }

  @override
  Future<void> applyConfig(EngineConfig config) async {
    await _migrateLegacyIosExtensionFiles();
    await _channel.invokeMethod('applyConfig', _configToMap(config));
  }

  @override
  Future<void> createTab(String id, {String? url, bool secret = false, bool desktopMode = false, String? containerId}) =>
      _channel.invokeMethod('createTab', {'id': id, 'url': url ?? '', 'secret': secret, 'desktop': desktopMode, 'container': containerId ?? ''});

  @override
  Future<void> closeTab(String id) => _channel.invokeMethod('closeTab', {'id': id});

  @override
  Future<void> selectTab(String id) => _channel.invokeMethod('selectTab', {'id': id});

  @override
  Future<void> loadUrl(String id, String url) => _channel.invokeMethod('load', {'id': id, 'url': url});

  @override
  Future<void> goBack(String id) => _channel.invokeMethod('back', {'id': id});

  @override
  Future<void> goForward(String id) => _channel.invokeMethod('forward', {'id': id});

  @override
  Future<void> reload(String id) => _channel.invokeMethod('reload', {'id': id});

  @override
  Future<void> stop(String id) => _channel.invokeMethod('stop', {'id': id});

  @override
  Future<void> setZoom(String id, double zoom) => _channel.invokeMethod('setZoom', {'id': id, 'zoom': zoom});

  @override
  Future<void> setDesktopMode(String id, bool enabled) => _channel.invokeMethod('setDesktop', {'id': id, 'enabled': enabled});

  @override
  Future<void> setDarkMode(String id, bool enabled) => _channel.invokeMethod('setDark', {'id': id, 'enabled': enabled});

  @override
  Future<FindResult> find(String id, String text, {bool forward = true}) async {
    final r = await _channel.invokeMethod<List<dynamic>>('find', {'id': id, 'text': text, 'forward': forward});
    if (r == null || r.length < 2) return const FindResult(0, 0);
    return FindResult((r[0] as num).toInt(), (r[1] as num).toInt());
  }

  @override
  Future<void> clearFind(String id) => _channel.invokeMethod('clearFind', {'id': id});

  @override
  Future<Uint8List?> captureThumbnail(String id) async {
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail', {'id': id});
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearAllData() => _channel.invokeMethod('clearData', {'secretOnly': false});

  @override
  Future<void> clearSecretData() => _channel.invokeMethod('clearData', {'secretOnly': true});

  @override
  Future<String?> evaluate(String tabId, String js) async {
    try {
      return await _channel.invokeMethod<String>('evaluate', {'id': tabId, 'js': js});
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> exportPdf(String tabId) async {
    try {
      return await _channel.invokeMethod<Uint8List>('pdf', {'id': tabId});
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> openDevTools(String tabId) => _channel.invokeMethod('devtools', {'id': tabId});

  @override
  Future<void> setSitePermission(String host, String type, String value) =>
      _channel.invokeMethod('perm.set', {'host': host, 'type': type, 'value': value});

  @override
  Future<void> enterPip(String tabId) => _channel.invokeMethod('pip', {'id': tabId});

  @override
  Future<bool> pinShortcut(String title, String url) async =>
      (await _channel.invokeMethod<bool>('pinShortcut', {'title': title, 'url': url})) ?? false;

  @override
  Widget buildView(String tabId) => NativeTabView(viewType: 'strasse/engine_view', params: {'tabId': tabId}, keyId: tabId);

  @override
  Future<void> setViewVisible(bool visible) async {}

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    try {
      await _channel.invokeMethod('shutdown');
      if (Platform.isIOS) await _sealIosExtensionFiles();
    } finally {
      await _ctrl.close();
    }
  }
}

class NativeTabView extends StatelessWidget {
  final String viewType;
  final Map<String, dynamic> params;
  final String keyId;
  const NativeTabView({super.key, required this.viewType, required this.params, required this.keyId});

  @override
  Widget build(BuildContext context) {
    if (Platform.isIOS) {
      return UiKitView(
        key: ValueKey('$viewType-$keyId'),
        viewType: viewType,
        creationParams: params,
        creationParamsCodec: const StandardMessageCodec(),
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
      );
    }
    return PlatformViewLink(
      key: ValueKey('$viewType-$keyId'),
      viewType: viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
      onCreatePlatformView: (p) {
        return PlatformViewsService.initExpensiveAndroidView(
          id: p.id,
          viewType: viewType,
          layoutDirection: TextDirection.ltr,
          creationParams: params,
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => p.onFocusChanged(true),
        )
          ..addOnPlatformViewCreatedListener(p.onPlatformViewCreated)
          ..create();
      },
    );
  }
}

class _MobileExtensions implements ExtensionApi {
  final MobileNativeEngine engine;
  _MobileExtensions(this.engine);

  @override
  bool get supportsXpi => Platform.isAndroid;

  @override
  List<String> get importExtensions => Platform.isAndroid ? ['xpi'] : ['json', 'js', 'zip'];

  @override
  Future<List<ExtensionInfo>> list() async {
    final r = await _channel.invokeMethod<List<dynamic>>('ext.list') ?? [];
    return r.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      final kindName = m['kind'] as String? ?? 'xpi';
      return ExtensionInfo(
        id: m['id'] as String,
        name: m['name'] as String? ?? m['id'] as String,
        version: m['version'] as String? ?? '',
        description: m['description'] as String? ?? '',
        enabled: m['enabled'] as bool? ?? true,
        icon: m['icon'] as Uint8List?,
        badgeText: m['badge'] as String? ?? '',
        hasPopup: m['hasPopup'] as bool? ?? false,
        removable: m['removable'] as bool? ?? true,
        kind: ExtensionKind.values.firstWhere((k) => k.name == kindName, orElse: () => ExtensionKind.xpi),
      );
    }).toList();
  }

  @override
  Future<void> installFromUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        isPrivateNetworkHost(uri.host)) {
      throw const FormatException('Les extensions doivent être téléchargées depuis une adresse HTTPS publique.');
    }

    if (Platform.isAndroid) {
      if (!uri.path.toLowerCase().endsWith('.xpi')) {
        throw const FormatException('GeckoView attend un paquet XPI signé.');
      }
      await _channel.invokeMethod('ext.installUrl', {'url': uri.toString()});
      return;
    }

    final extension = p.extension(uri.path).toLowerCase();
    if (!const {'.js', '.json', '.zip'}.contains(extension)) {
      throw const FormatException('Sur iOS, importez un script .js, des règles .json ou une archive ZIP compatible.');
    }

    final response = await Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        followRedirects: false,
        validateStatus: (status) => status == 200,
      ),
    ).get<List<int>>(
      uri.toString(),
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty || bytes.length > 50 * 1024 * 1024) {
      throw const FormatException('Le fichier d’extension téléchargé est vide ou dépasse 50 Mo.');
    }

    final name = uri.pathSegments.isEmpty ? 'extension$extension' : uri.pathSegments.last;
    final tmp = File(p.join(
      Directory.systemTemp.path,
      'strasse-extension-${DateTime.now().microsecondsSinceEpoch}-$name',
    ));
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      await installFromFile(tmp.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  @override
  Future<void> installFromFile(String path) async {
    final targetFile = File(path);
    final extension = p.extension(path).toLowerCase();
    if (Platform.isAndroid && extension != '.xpi') {
      throw const FormatException('GeckoView attend un paquet XPI.');
    }
    if (Platform.isIOS && !const {'.js', '.json', '.zip'}.contains(extension)) {
      throw const FormatException('Formats iOS pris en charge : JS, JSON et ZIP.');
    }
    if (await targetFile.length() > 50 * 1024 * 1024) {
      throw const FormatException('Le fichier d’extension dépasse 50 Mo.');
    }

    var target = path;
    var temporaryTarget = false;
    if (Platform.isIOS && extension == '.zip') {
      final converted = await IosContentScriptPackage.convertZip(path);
      target = converted.path;
      temporaryTarget = true;
    }
    try {
      await _channel.invokeMethod('ext.installFile', {'path': target});
    } finally {
      if (temporaryTarget) {
        final temporary = File(target);
        if (await temporary.exists()) await temporary.delete();
      }
    }
  }
  @override
  Future<void> setEnabled(String id, bool enabled) => _channel.invokeMethod('ext.setEnabled', {'id': id, 'enabled': enabled});

  @override
  Future<void> uninstall(String id) => _channel.invokeMethod('ext.uninstall', {'id': id});

  @override
  Future<PopupHandle?> openPopup(String id) async {
    if (!Platform.isAndroid) return null;
    final ok = await _channel.invokeMethod<bool>('ext.openPopup', {'id': id}) ?? false;
    if (!ok) return null;
    return PopupHandle(widget: NativeTabView(viewType: 'strasse/popup_view', params: {'extId': id}, keyId: 'popup-$id'));
  }
}
