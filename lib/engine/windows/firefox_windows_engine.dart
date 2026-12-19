import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:win32/win32.dart';
import '../../core/utils.dart';
import '../../data/models.dart';
import '../browser_engine_controller.dart';
import 'gecko_provisioner.dart';
import 'marionette.dart';

final class _StartupInfoW extends Struct {
  @Uint32()
  external int cb;
  external Pointer<Uint16> lpReserved;
  external Pointer<Uint16> lpDesktop;
  external Pointer<Uint16> lpTitle;
  @Uint32()
  external int dwX;
  @Uint32()
  external int dwY;
  @Uint32()
  external int dwXSize;
  @Uint32()
  external int dwYSize;
  @Uint32()
  external int dwXCountChars;
  @Uint32()
  external int dwYCountChars;
  @Uint32()
  external int dwFillAttribute;
  @Uint32()
  external int dwFlags;
  @Uint16()
  external int wShowWindow;
  @Uint16()
  external int cbReserved2;
  external Pointer<Uint8> lpReserved2;
  external Pointer<Void> hStdInput;
  external Pointer<Void> hStdOutput;
  external Pointer<Void> hStdError;
}

final class _ProcessInformation extends Struct {
  external Pointer<Void> hProcess;
  external Pointer<Void> hThread;
  @Uint32()
  external int dwProcessId;
  @Uint32()
  external int dwThreadId;
}

typedef _CreateProcessWNative = Int32 Function(
  Pointer<Uint16>,
  Pointer<Uint16>,
  Pointer<Void>,
  Pointer<Void>,
  Int32,
  Uint32,
  Pointer<Void>,
  Pointer<Uint16>,
  Pointer<_StartupInfoW>,
  Pointer<_ProcessInformation>,
);
typedef _SetEnvironmentVariableWNative = Int32 Function(Pointer<Uint16>, Pointer<Uint16>);
typedef _SetEnvironmentVariableWDart = int Function(Pointer<Uint16>, Pointer<Uint16>);
final _SetEnvironmentVariableWDart _setEnvironmentVariableW =
    DynamicLibrary.open('kernel32.dll').lookupFunction<_SetEnvironmentVariableWNative, _SetEnvironmentVariableWDart>('SetEnvironmentVariableW');

typedef _CreateProcessWDart = int Function(
  Pointer<Uint16>,
  Pointer<Uint16>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  int,
  Pointer<Void>,
  Pointer<Uint16>,
  Pointer<_StartupInfoW>,
  Pointer<_ProcessInformation>,
);

final _CreateProcessWDart _createProcessW = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<_CreateProcessWNative, _CreateProcessWDart>('CreateProcessW');

String _quoteWindowsArgument(String value) {
  if (value.isNotEmpty && !value.contains(RegExp(r'[\s"]'))) return value;
  const slash = '\\';
  final result = StringBuffer('"');
  var backslashes = 0;
  for (final character in value.split('')) {
    if (character == slash) {
      backslashes++;
    } else if (character == '"') {
      result
        ..write(slash * (backslashes * 2 + 1))
        ..write('"');
      backslashes = 0;
    } else {
      if (backslashes > 0) {
        result.write(slash * backslashes);
        backslashes = 0;
      }
      result.write(character);
    }
  }
  if (backslashes > 0) result.write(slash * (backslashes * 2));
  result.write('"');
  return result.toString();
}

void _startGeckoHidden(
  String executable,
  List<String> arguments,
  void Function(int, Pointer<Void>) onStarted,
) {
  final application = executable.toNativeUtf16();
  final commandLine = <String>[executable, ...arguments]
      .map(_quoteWindowsArgument)
      .join(' ')
      .toNativeUtf16();
  final currentDirectory = p.dirname(executable).toNativeUtf16();
  final startup = calloc<_StartupInfoW>();
  final process = calloc<_ProcessInformation>();
  startup.ref
    ..cb = sizeOf<_StartupInfoW>()
    ..dwFlags = 0x00000001
    ..wShowWindow = SW_HIDE;

  final envName = 'MOZ_REMOTE_ALLOW_SYSTEM_ACCESS'.toNativeUtf16();
  final envValue = '1'.toNativeUtf16();
  final envWasSet = _setEnvironmentVariableW(envName.cast<Uint16>(), envValue.cast<Uint16>()) != 0;
  if (!envWasSet) {
    free(envName);
    free(envValue);
    free(application);
    free(commandLine);
    free(currentDirectory);
    calloc.free(startup);
    calloc.free(process);
    throw Exception('Impossible de configurer MOZ_REMOTE_ALLOW_SYSTEM_ACCESS pour Gecko.');
  }
  try {
    final created = _createProcessW(
      application.cast<Uint16>(),
      commandLine.cast<Uint16>(),
      Pointer<Void>.fromAddress(0),
      Pointer<Void>.fromAddress(0),
      0,
      0,
      Pointer<Void>.fromAddress(0),
      currentDirectory.cast<Uint16>(),
      startup,
      process,
    );
    if (created == 0) {
      throw Exception(
        'Impossible de démarrer le moteur Gecko (erreur Windows ' +
            GetLastError().toString() +
            ').',
      );
    }
    CloseHandle(process.ref.hThread.address);
    onStarted(process.ref.dwProcessId, process.ref.hProcess);
  } finally {
    if (envWasSet) {
      _setEnvironmentVariableW(envName.cast<Uint16>(), nullptr);
    }
    free(envName);
    free(envValue);
    free(application);
    free(commandLine);
    free(currentDirectory);
    calloc.free(startup);
    calloc.free(process);
  }
}

int _enumPid = 0;
int _enumFound = 0;

int _enumProc(int hwnd, int lParam) {
  final pid = calloc<Uint32>();
  GetWindowThreadProcessId(hwnd, pid);
  final same = pid.value == _enumPid;
  calloc.free(pid);
  if (same) {
    final buf = wsalloc(256);
    GetClassName(hwnd, buf, 256);
    final cls = buf.toDartString();
    free(buf);
    if (cls == 'MozillaWindowClass') {
      _enumFound = hwnd;
      return 0;
    }
  }
  return 1;
}

const int _secretContainer = 99;

/// Moteur Windows : Gecko (Firefox) piloté via Marionette et incrusté dans la fenêtre Flutter
/// (SetParent). Les extensions Firefox (.xpi) sont gérées nativement par le moteur.
class FirefoxWindowsEngine implements BrowserEngineController {
  final StreamController<EngineEvent> _ctrl = StreamController<EngineEvent>.broadcast();
  late final _FirefoxExtensions _ext = _FirefoxExtensions(this);
  Pointer<Void>? _geckoProcessHandle;
  int _geckoProcessId = 0;
  MarionetteClient? _m;
  Timer? _pollTimer;
  HttpServer? _server;
  Directory? _shieldDir;
  EngineConfig? _config;
  int _version = 1;
  int _ffHwnd = 0;
  int _parentHwnd = 0;
  Rect _bounds = Rect.zero;
  double _dpr = 1;
  bool _visible = true;
  bool _polling = false;
  int _tick = 0;
  String? _selected;
  Future<void> _queue = Future<void>.value();
  final Map<String, Map<String, dynamic>> _last = {};
  final Map<String, int> _browserIds = {};
  final Map<String, String> _hostOfTab = {};
  final Set<String> _secretTabs = {};
  final Map<String, double> _zoom = {};
  final Map<String, int> _containers = {};

  int _containerCtx(String? name) {
    if (name == null || name.isEmpty) return 0;
    return _containers.putIfAbsent(name, () => 100 + _containers.length);
  }

  @override
  String get name => 'Gecko (Firefox)';
  @override
  Stream<EngineEvent> get events => _ctrl.stream;
  @override
  ExtensionApi get extensions => _ext;

  void _notice(String m) => _ctrl.add(EngineNotice(m));

  // ---------------------------------------------------------------- exécution sérialisée
  Future<T> _sync<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        c.complete(await f());
      } catch (e, st) {
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  Future<dynamic> _chrome(String script, [List<dynamic> args = const []]) async {
    final r = await _m!.send('WebDriver:ExecuteScript', {'script': script, 'args': args});
    return r is Map ? r['value'] : r;
  }

  Future<dynamic> _chromeAsync(String script, [List<dynamic> args = const []]) async {
    final r = await _m!.send('WebDriver:ExecuteAsyncScript', {'script': script, 'args': args});
    return r is Map ? r['value'] : r;
  }

  Future<dynamic> _inTab(String tabId, String script, [List<dynamic> args = const []]) async {
    final bid = _browserIds[tabId];
    if (bid == null) return null;
    try {
      await _m!.send('Marionette:SetContext', {'value': 'content'});
      await _m!.send('WebDriver:SwitchToWindow', {'handle': '$bid', 'focus': false});
      final r = await _m!.send('WebDriver:ExecuteScript', {'script': script, 'args': args, 'newSandbox': false});
      return r is Map ? r['value'] : r;
    } finally {
      await _m!.send('Marionette:SetContext', {'value': 'chrome'});
    }
  }

  static const String _find = r'''
const id = arguments[0];
const t = [...gBrowser.tabs].find(x => x.getAttribute('pyr-id') === id);
''';

  // ---------------------------------------------------------------- démarrage
  @override
  Future<void> initialize(EngineConfig config) async {
    _config = config;
    final exe = await GeckoProvisioner.ensure(_notice);
    _notice('Démarrage du moteur Gecko…');
    final support = await getApplicationSupportDirectory();
    final profile = Directory(p.join(support.path, 'gecko-profile'));
    await Directory(p.join(profile.path, 'chrome')).create(recursive: true);
    final dl = await getDownloadsDirectory();
    await File(p.join(profile.path, 'chrome', 'userChrome.css')).writeAsString(_userChrome);
    await File(p.join(profile.path, 'user.js')).writeAsString(_userJs(config, dl?.path ?? support.path));
    await _startShieldServer(config);

    _startGeckoHidden(
      exe,
      ['-no-remote', '-new-instance', '-profile', profile.path, '-marionette', '-remote-allow-system-access', 'about:blank'],
      (pid, handle) {
        _geckoProcessId = pid;
        _geckoProcessHandle = handle;
      },
    );
    final m = MarionetteClient();
    await m.connect(timeout: const Duration(seconds: 20));
    _m = m;
    await m.send('WebDriver:NewSession', {'capabilities': {}});
    await m.send('Marionette:SetContext', {'value': 'chrome'});
    unawaited(m.onClosed.then((_) => _notice('Le moteur Gecko a été fermé.')));

    final pid = await _chrome('return Services.appinfo.processID;') as int;
    await _chrome(r'''
let n = 0;
for (const t of gBrowser.tabs) { if (!t.hasAttribute('pyr-id')) t.setAttribute('pyr-id', '__boot'); }
window.__pyrCounter = 0;
return 1;''');
    await _attachWindow(pid);
    await _installShield(config);
    _pollTimer = Timer.periodic(const Duration(milliseconds: 700), (_) => _poll());
  }

  static const String _userChrome = '''
@namespace url("http://www.mozilla.org/keymaster/gatekeeper/there.is.only.xul");
#navigator-toolbox { visibility: collapse !important; height: 0 !important; min-height: 0 !important; }
#titlebar, #TabsToolbar, #nav-bar, #PersonalToolbar, #sidebar-box, #sidebar-splitter { display: none !important; }
''';

  String _userJs(EngineConfig c, String downloadDir) {
    final esc = downloadDir.replaceAll('\\', '\\\\');
    final prefs = <String, Object>{
      'toolkit.legacyUserProfileCustomizations.stylesheets': true,
      'browser.tabs.inTitlebar': 0,
      'browser.startup.page': 0,
      'browser.startup.homepage': 'about:blank',
      'browser.newtabpage.enabled': false,
      'browser.aboutwelcome.enabled': false,
      'browser.shell.checkDefaultBrowser': false,
      'browser.tabs.warnOnClose': false,
      'browser.sessionstore.resume_from_crash': false,
      'browser.toolbars.bookmarks.visibility': 'never',
      'datareporting.policy.dataSubmissionPolicyBypassNotification': true,
      'datareporting.healthreport.uploadEnabled': false,
      'toolkit.telemetry.enabled': false,
      'app.shield.optoutstudies.enabled': false,
      'app.update.auto': false,
      'extensions.autoDisableScopes': 0,
      'extensions.enabledScopes': 15,
      'places.history.enabled': false,
      'privacy.userContext.enabled': true,
      'privacy.trackingprotection.enabled': true,
      'privacy.trackingprotection.socialtracking.enabled': true,
      'privacy.trackingprotection.cryptomining.enabled': true,
      'privacy.trackingprotection.fingerprinting.enabled': true,
      'network.cookie.cookieBehavior': c.cookiePolicy == 0 ? 5 : c.cookiePolicy,
      'browser.contentblocking.category': 'strict',
      'browser.download.useDownloadDir': true,
      'browser.download.folderList': 2,
      'browser.download.dir': downloadDir,
      'browser.download.alwaysOpenPanel': false,
      'browser.download.manager.addToRecentDocs': false,
      'dom.security.https_only_mode': c.httpsOnly,
      'dom.security.https_only_mode_pbm': c.httpsOnly,
      'privacy.resistFingerprinting': c.resistFingerprinting,
      'network.trr.mode': c.dohUri.isEmpty ? 0 : 2,
      'network.trr.uri': c.dohUri,
      'network.trr.custom_uri': c.dohUri,
      'network.proxy.type': 5,
    };
    final b = StringBuffer();
    prefs.forEach((k, v) {
      final val = v is String ? '"${v.replaceAll('\\', '\\\\')}"' : '$v';
      b.writeln('user_pref("$k", $val);');
    });
    b.writeln('// dossier de téléchargement: $esc');
    return b.toString();
  }

  // ---------------------------------------------------------------- fenêtre Win32
  Future<void> _attachWindow(int pid) async {
    _enumPid = pid;
    for (var i = 0; i < 80; i++) {
      _enumFound = 0;
      EnumWindows(Pointer.fromFunction<WNDENUMPROC>(_enumProc, 1), 0);
      if (_enumFound != 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (_enumFound == 0) throw Exception('Fenêtre Gecko introuvable.');
    _ffHwnd = _enumFound;
    final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    _parentHwnd = FindWindow(cls, nullptr);
    free(cls);
    if (_parentHwnd == 0) throw Exception('Fenêtre Flutter introuvable.');
    ShowWindow(_ffHwnd, SW_HIDE);
    var style = GetWindowLongPtr(_ffHwnd, GWL_STYLE);
    style &= ~(WS_POPUP | WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_BORDER | WS_DLGFRAME);
    style |= WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN;
    SetWindowLongPtr(_ffHwnd, GWL_STYLE, style);
    var extendedStyle = GetWindowLongPtr(_ffHwnd, GWL_EXSTYLE);
    extendedStyle &= ~WS_EX_APPWINDOW;
    extendedStyle |= WS_EX_TOOLWINDOW;
    SetWindowLongPtr(_ffHwnd, GWL_EXSTYLE, extendedStyle);
    SetParent(_ffHwnd, _parentHwnd);
    SetWindowPos(_ffHwnd, 0, 0, 0, 10, 10, SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_NOZORDER);
    _applyBounds();
  }

  void _setBounds(Rect r, double dpr) {
    _bounds = r;
    _dpr = dpr;
    _applyBounds();
  }

  void _applyBounds() {
    if (_ffHwnd == 0) return;
    if (!_visible || _bounds.isEmpty) {
      ShowWindow(_ffHwnd, SW_HIDE);
      return;
    }
    SetWindowPos(
      _ffHwnd,
      0,
      (_bounds.left * _dpr).round(),
      (_bounds.top * _dpr).round(),
      (_bounds.width * _dpr).round(),
      (_bounds.height * _dpr).round(),
      SWP_NOACTIVATE | SWP_SHOWWINDOW,
    );
  }

  @override
  Future<void> setViewVisible(bool visible) async {
    _visible = visible;
    _applyBounds();
  }

  // ---------------------------------------------------------------- bouclier (extension Pyramid Shield)
  Future<void> _startShieldServer(EngineConfig c) async {
    _version = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((req) async {
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      req.response.headers.set('Access-Control-Allow-Headers', '*');
      try {
        if (req.method == 'OPTIONS') {
          req.response.statusCode = 204;
        } else if (req.uri.path == '/rules') {
          final cfg = _config;
          req.response.headers.contentType = ContentType.json;
          req.response.write(cfg != null && cfg.adblock ? cfg.rules.toShieldJson() : '{"domains":[],"patterns":[],"cosmetic":[],"version":$_version}');
        } else if (req.uri.path == '/version') {
          req.response.write('$_version');
        } else if (req.uri.path == '/blocked' && req.method == 'POST') {
          final body = await utf8.decoder.bind(req).join();
          _onBlocked(jsonDecode(body) as Map<String, dynamic>);
        } else {
          req.response.statusCode = 404;
        }
      } catch (_) {
        req.response.statusCode = 500;
      }
      await req.response.close();
    });
  }

  void _onBlocked(Map<String, dynamic> body) {
    final items = (body['items'] as List?) ?? const [];
    final perTab = <String?, int>{};
    for (final it in items) {
      final origin = hostOf((it as Map)['origin'] as String? ?? '');
      String? tab;
      _hostOfTab.forEach((id, h) {
        if (h == origin) tab = id;
      });
      tab ??= _selected;
      perTab[tab] = (perTab[tab] ?? 0) + 1;
    }
    perTab.forEach((tab, n) => _ctrl.add(TrackersBlocked(tabId: tab, count: n)));
  }

  Future<void> _installShield(EngineConfig c) async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'shield-ext'));
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    for (final f in ['manifest.json', 'background.js', 'content.js']) {
      await File(p.join(dir.path, f)).writeAsString(await rootBundle.loadString('assets/shield/$f'));
    }
    final cfg = (await rootBundle.loadString('assets/shield/config.js')).replaceAll('__PORT__', '${_server!.port}');
    await File(p.join(dir.path, 'config.js')).writeAsString(cfg);
    _shieldDir = dir;
    try {
      await _m!.send('Addon:Install', {'path': dir.path, 'temporary': true});
    } catch (e) {
      _notice('Pyramid Shield non chargé : $e');
    }
  }

  // ---------------------------------------------------------------- sondage de l'état
  static const String _pollScript = r'''
const out = [];
for (const t of gBrowser.tabs) {
  if (!t.hasAttribute('pyr-id') || t.getAttribute('pyr-id') === '__boot') {
    if (t.getAttribute('pyr-id') !== '__boot') t.setAttribute('pyr-id', 'ff' + (++window.__pyrCounter));
  }
  const b = t.linkedBrowser;
  let secure = false;
  try { secure = !!(b.securityUI && (b.securityUI.state & 0x10000)); } catch (e) {}
  out.push({
    id: t.getAttribute('pyr-id'),
    url: b.currentURI ? b.currentURI.spec : '',
    title: b.contentTitle || '',
    loading: b.webProgress ? b.webProgress.isLoadingDocument : false,
    back: b.canGoBack, fwd: b.canGoForward, secure: secure,
    bid: b.browsingContext ? b.browsingContext.browserId : 0
  });
}
const sel = gBrowser.selectedTab ? gBrowser.selectedTab.getAttribute('pyr-id') : '';
return JSON.stringify({ tabs: out, sel: sel });
''';

  static const String _downloadsScript = r'''
const resolve = arguments[arguments.length - 1];
const { Downloads } = ChromeUtils.importESModule("resource://gre/modules/Downloads.sys.mjs");
Downloads.getList(Downloads.ALL).then(async (list) => {
  const all = await list.getAll();
  const out = [];
  for (const d of all) {
    out.push({ url: d.source.url, name: (d.target.path || '').split('\\').pop(), mime: d.contentType || '', size: d.totalBytes || -1 });
    try { await d.cancel(); await d.finalize(true); } catch (e) {}
    try { await list.remove(d); } catch (e) {}
  }
  resolve(JSON.stringify(out));
}).catch(() => resolve('[]'));
''';

  Future<void> _poll() async {
    if (_polling || _m == null || !_m!.connected) return;
    _polling = true;
    try {
      await _sync(() async {
        final raw = await _chrome(_pollScript) as String;
        final j = jsonDecode(raw) as Map<String, dynamic>;
        _selected = j['sel'] as String?;
        for (final t in (j['tabs'] as List).cast<Map<String, dynamic>>()) {
          final id = t['id'] as String;
          if (id == '__boot') continue;
          _browserIds[id] = (t['bid'] as num).toInt();
          final url = t['url'] as String;
          _hostOfTab[id] = hostOf(url);
          final prev = _last[id];
          if (prev == null && id.startsWith('ff')) {
            _last[id] = {};
            _ctrl.add(TabAdopted(id, url));
          }
          final patch = <String, dynamic>{};
          void diff(String key, dynamic val) {
            if ((_last[id] ??= {})[key] != val) {
              _last[id]![key] = val;
              patch[key] = val;
            }
          }

          diff('url', url);
          diff('title', t['title']);
          diff('isLoading', t['loading']);
          diff('progress', (t['loading'] as bool) ? 0.5 : 1.0);
          diff('canGoBack', t['back']);
          diff('canGoForward', t['fwd']);
          diff('isSecure', t['secure']);
          if (patch.isNotEmpty) _ctrl.add(TabChanged(id, patch));
        }
        final alive = (j['tabs'] as List).map((e) => (e as Map)['id'] as String).toSet();
        _last.removeWhere((k, _) => !alive.contains(k));
        if (++_tick % 3 == 0) {
          final dl = await _chromeAsync(_downloadsScript) as String;
          for (final d in (jsonDecode(dl) as List).cast<Map<String, dynamic>>()) {
            final name = d['name'] as String? ?? '';
            _ctrl.add(DownloadRequested(
              tabId: _selected,
              url: d['url'] as String,
              fileName: name.isEmpty ? null : name,
              mimeType: d['mime'] as String?,
              contentLength: (d['size'] as num?)?.toInt() ?? -1,
            ));
          }
        }
      });
    } catch (_) {
      // un cycle raté n'est pas fatal
    } finally {
      _polling = false;
    }
  }

  // ---------------------------------------------------------------- onglets
  @override
  Future<void> createTab(String id, {String? url, bool secret = false, bool desktopMode = false, String? containerId}) => _sync(() async {
        if (secret) _secretTabs.add(id);
        final ctxId = secret ? _secretContainer : _containerCtx(containerId);
        await _chrome('''
const id = arguments[0], url = arguments[1], secret = arguments[2], z = arguments[3], ctxId = arguments[4];
const opts = { triggeringPrincipal: Services.scriptSecurityManager.getSystemPrincipal() };
if (ctxId > 0) opts.userContextId = ctxId;
const tab = gBrowser.addTab(url || 'about:blank', opts);
tab.setAttribute('pyr-id', id);
gBrowser.selectedTab = tab;
try { gBrowser.getBrowserForTab(tab).fullZoom = z; } catch (e) {}
for (const t of [...gBrowser.tabs]) { if (t.getAttribute('pyr-id') === '__boot') gBrowser.removeTab(t); }
return 1;''', [id, url ?? 'about:blank', secret, _config?.textScale ?? 1.0, ctxId]);
        _selected = id;
      });

  @override
  Future<void> closeTab(String id) => _sync(() async {
        await _chrome('$_find if (t) gBrowser.removeTab(t); return 1;', [id]);
        _last.remove(id);
        _browserIds.remove(id);
        _hostOfTab.remove(id);
        _zoom.remove(id);
        _secretTabs.remove(id);
      });

  @override
  Future<void> selectTab(String id) => _sync(() async {
        await _chrome('$_find if (t) gBrowser.selectedTab = t; return 1;', [id]);
        _selected = id;
      });

  @override
  Future<void> loadUrl(String id, String url) => _sync(() async {
        await _chrome('''
$_find
if (t) { t.linkedBrowser.fixupAndLoadURIString(arguments[1], { triggeringPrincipal: Services.scriptSecurityManager.getSystemPrincipal() }); }
return 1;''', [id, url]);
      });

  Future<void> _simple(String id, String body) => _sync(() async {
        await _chrome('$_find if (t) { const b = t.linkedBrowser; $body } return 1;', [id]);
      });

  @override
  Future<void> goBack(String id) => _simple(id, 'b.goBack();');
  @override
  Future<void> goForward(String id) => _simple(id, 'b.goForward();');
  @override
  Future<void> reload(String id) => _simple(id, 'b.reload();');
  @override
  Future<void> stop(String id) => _simple(id, 'b.stop();');

  @override
  Future<void> setZoom(String id, double zoom) async {
    _zoom[id] = zoom;
    await _sync(() async {
      await _chrome('$_find if (t) { t.linkedBrowser.fullZoom = arguments[1]; } return 1;', [id, zoom]);
    });
  }

  @override
  Future<void> setDesktopMode(String id, bool enabled) async {}

  @override
  Future<void> setDarkMode(String id, bool enabled) => _sync(() async {
        final script = _config?.darkScript ?? '';
        if (script.isEmpty) return;
        await _inTab(id, 'return (${_darkWrapper(enabled)});');
      });

  String _darkWrapper(bool on) {
    // darkScript = "(function(on){...})(true);" : on rebascule la valeur voulue.
    final s = _config!.darkScript.trim().replaceAll(RegExp(r';\s*$'), '');
    return s.replaceFirst(RegExp(r'\((true|false)\)$'), '(${on ? 'true' : 'false'})');
  }

  @override
  Future<FindResult> find(String id, String text, {bool forward = true}) => _sync(() async {
        final lib = _config?.findScript ?? '';
        final r = await _inTab(id, '$lib\nreturn window.__pyrFind(arguments[0], arguments[1]);', [text, forward]);
        if (r is List && r.length >= 2) {
          final fr = FindResult((r[0] as num).toInt(), (r[1] as num).toInt());
          _ctrl.add(FindChanged(id, fr.current, fr.total));
          return fr;
        }
        return const FindResult(0, 0);
      });

  @override
  Future<void> clearFind(String id) => _sync(() async {
        await _inTab(id, 'if (window.__pyrFindClear) window.__pyrFindClear(); return 1;');
      });

  @override
  Future<Uint8List?> captureThumbnail(String id) => _sync(() async {
        try {
          final r = await _chromeAsync(r'''
const resolve = arguments[arguments.length - 1];
(async () => {
  const bc = gBrowser.selectedBrowser.browsingContext;
  const img = await bc.currentWindowGlobal.drawSnapshot(null, 0.35, 'white');
  const c = document.createElementNS('http://www.w3.org/1999/xhtml', 'canvas');
  c.width = img.width; c.height = img.height;
  c.getContext('2d').drawImage(img, 0, 0);
  resolve(c.toDataURL('image/jpeg', 0.7));
})().catch(() => resolve(''));''') as String?;
          if (r == null || !r.startsWith('data:')) return null;
          return base64Decode(r.substring(r.indexOf(',') + 1));
        } catch (_) {
          return null;
        }
      });

  @override
  Future<void> clearAllData() => _sync(() async {
        await _chromeAsync(r'''
const resolve = arguments[arguments.length - 1];
Services.clearData.deleteData(Ci.nsIClearDataService.CLEAR_ALL, { onDataDeleted() { resolve(1); } });''');
      });

  @override
  Future<void> clearSecretData() => _sync(() async {
        await _chrome('Services.clearData.deleteDataFromOriginAttributesPattern({ userContextId: $_secretContainer }); return 1;');
      });

  @override
  Future<void> applyConfig(EngineConfig config) async {
    _config = config;
    _version++;
    await _sync(() async {
      await _chrome(r'''
const P = Services.prefs, o = arguments[0];
for (const k in o) {
  const v = o[k];
  if (typeof v === 'boolean') P.setBoolPref(k, v);
  else if (typeof v === 'number') P.setIntPref(k, v);
  else P.setStringPref(k, v);
}
return 1;''', [
        {
          'dom.security.https_only_mode': config.httpsOnly,
          'dom.security.https_only_mode_pbm': config.httpsOnly,
          'privacy.resistFingerprinting': config.resistFingerprinting,
          'network.trr.mode': config.dohUri.isEmpty ? 0 : 2,
          'network.trr.uri': config.dohUri,
          'network.trr.custom_uri': config.dohUri,
          'network.cookie.cookieBehavior': config.cookiePolicy == 0 ? 5 : config.cookiePolicy,
        }
      ]);
    });
  }

  @override
  Future<String?> evaluate(String id, String js) => _sync(() async {
        final bid = _browserIds[id];
        if (bid == null) return null;
        try {
          await _m!.send('Marionette:SetContext', {'value': 'content'});
          await _m!.send('WebDriver:SwitchToWindow', {'handle': '$bid', 'focus': false});
          final r = await _m!.send('WebDriver:ExecuteAsyncScript', {
            'script': 'const done = arguments[arguments.length - 1];'
                'Promise.resolve(($js)).then(function (v) { done(JSON.stringify(v === undefined ? null : v)); }).catch(function () { done(null); });',
            'args': <dynamic>[],
            'newSandbox': false,
          });
          final v = r is Map ? r['value'] : r;
          return v is String ? v : null;
        } catch (_) {
          return null;
        } finally {
          await _m!.send('Marionette:SetContext', {'value': 'chrome'});
        }
      });

  @override
  Future<Uint8List?> exportPdf(String id) => _sync(() async {
        final bid = _browserIds[id];
        if (bid == null) return null;
        try {
          await _m!.send('Marionette:SetContext', {'value': 'content'});
          await _m!.send('WebDriver:SwitchToWindow', {'handle': '$bid', 'focus': false});
          final r = await _m!.send('WebDriver:Print', {'background': true, 'shrinkToFit': true});
          final v = r is Map ? r['value'] : r;
          return v is String ? base64Decode(v) : null;
        } catch (_) {
          return null;
        } finally {
          await _m!.send('Marionette:SetContext', {'value': 'chrome'});
        }
      });

  @override
  Future<void> openDevTools(String id) => _sync(() async {
        await _chrome(r'''
try {
  const { gDevToolsBrowser } = ChromeUtils.importESModule("resource://devtools/client/framework/devtools-browser.sys.mjs");
  gDevToolsBrowser.toggleToolboxCommand(gBrowser, Cu.now());
} catch (e) {}
return 1;''');
      });

  @override
  Future<void> setSitePermission(String host, String type, String value) => _sync(() async {
        const map = {'camera': 'camera', 'microphone': 'microphone', 'geolocation': 'geo', 'notifications': 'desktop-notification', 'popups': 'popup'};
        final t = map[type];
        if (t == null) return;
        await _chrome(r'''
const pr = Services.scriptSecurityManager.createContentPrincipalFromOrigin("https://" + arguments[0]);
const pr2 = Services.scriptSecurityManager.createContentPrincipalFromOrigin("http://" + arguments[0]);
for (const p of [pr, pr2]) {
  if (arguments[2] === 'ask') Services.perms.removeFromPrincipal(p, arguments[1]);
  else Services.perms.addFromPrincipal(p, arguments[1], arguments[2] === 'allow' ? 1 : 2);
}
return 1;''', [host, t, value]);
      });

  @override
  Future<void> enterPip(String id) async {
    _notice("Cliquez sur le bouton « Picture-in-Picture » qui s'affiche sur la vidéo.");
  }

  @override
  Future<bool> pinShortcut(String title, String url) async {
    try {
      final desktop = '${Platform.environment['USERPROFILE'] ?? ''}\\Desktop';
      final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final exe = Platform.resolvedExecutable.replaceAll("'", "''");
      final script = "\$s=(New-Object -ComObject WScript.Shell).CreateShortcut('$desktop\\$safe.lnk');"
          "\$s.TargetPath='$exe';\$s.Arguments='--app=\"$url\"';\$s.Save()";
      final r = await Process.run('powershell', ['-NoProfile', '-Command', script]);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget buildView(String tabId) => _FirefoxViewport(engine: this);

  @override
  Future<void> dispose() async {
    _pollTimer?.cancel();
    try {
      await _m?.send('Marionette:Quit', {'flags': ['eForceQuit']});
    } catch (_) {}
    await _m?.close();
    final processHandle = _geckoProcessHandle;
    if (processHandle != null && processHandle.address != 0) {
      try {
        TerminateProcess(processHandle.address, 0);
        WaitForSingleObject(processHandle.address, 3000);
      } catch (_) {}
      CloseHandle(processHandle.address);
      _geckoProcessHandle = null;
      _geckoProcessId = 0;
    }
    await _server?.close(force: true);
    await _ctrl.close();
  }
}

/// Zone vide dont la position écran est transmise à la fenêtre Gecko incrustée.
class _FirefoxViewport extends StatefulWidget {
  final FirefoxWindowsEngine engine;
  const _FirefoxViewport({required this.engine});
  @override
  State<_FirefoxViewport> createState() => _FirefoxViewportState();
}

class _FirefoxViewportState extends State<_FirefoxViewport> with WidgetsBindingObserver {
  final GlobalKey _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didChangeMetrics() => _schedule();

  @override
  void didUpdateWidget(covariant _FirefoxViewport old) {
    super.didUpdateWidget(old);
    _schedule();
  }

  void _schedule() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rb = _key.currentContext?.findRenderObject() as RenderBox?;
      if (rb == null || !rb.attached || !rb.hasSize) return;
      final off = rb.localToGlobal(Offset.zero);
      widget.engine._setBounds(off & rb.size, View.of(context).devicePixelRatio);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.engine._setBounds(Rect.zero, 1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    return LayoutBuilder(builder: (_, __) => SizedBox.expand(key: _key));
  }
}

class _FirefoxExtensions implements ExtensionApi {
  final FirefoxWindowsEngine e;
  _FirefoxExtensions(this.e);

  @override
  bool get supportsXpi => true;
  @override
  List<String> get importExtensions => ['xpi'];

  @override
  Future<List<ExtensionInfo>> list() => e._sync(() async {
        final raw = await e._chromeAsync(r'''
const resolve = arguments[arguments.length - 1];
const { AddonManager } = ChromeUtils.importESModule("resource://gre/modules/AddonManager.sys.mjs");
async function icon(u) {
  try {
    if (!u) return '';
    const r = await fetch(u);
    const b = await r.blob();
    return await new Promise((ok) => { const fr = new FileReader(); fr.onload = () => ok(fr.result); fr.onerror = () => ok(''); fr.readAsDataURL(b); });
  } catch (e) { return ''; }
}
AddonManager.getAddonsByTypes(["extension"]).then(async (list) => {
  const out = [];
  for (const a of list) {
    if (a.hidden || a.isSystem) continue;
    let popup = false;
    try {
      const pol = WebExtensionPolicy.getByID(a.id);
      const m = pol && pol.extension ? pol.extension.manifest : null;
      const act = m ? (m.action || m.browser_action) : null;
      popup = !!(act && act.default_popup);
    } catch (e) {}
    out.push({ id: a.id, name: a.name, version: a.version, desc: a.description || '', enabled: !a.userDisabled,
      icon: await icon(a.iconURL), popup: popup, removable: !!(a.permissions & AddonManager.PERM_CAN_UNINSTALL), builtin: a.id === 'shield@pyramid.browser' });
  }
  resolve(JSON.stringify(out));
}).catch(() => resolve('[]'));''') as String;
        return (jsonDecode(raw) as List).cast<Map<String, dynamic>>().map((m) {
          final ic = m['icon'] as String? ?? '';
          return ExtensionInfo(
            id: m['id'] as String,
            name: m['name'] as String? ?? '',
            version: m['version'] as String? ?? '',
            description: m['desc'] as String? ?? '',
            enabled: m['enabled'] as bool? ?? true,
            icon: ic.startsWith('data:') ? base64Decode(ic.substring(ic.indexOf(',') + 1)) : null,
            hasPopup: m['popup'] as bool? ?? false,
            removable: (m['removable'] as bool? ?? true) && m['builtin'] != true,
            kind: m['builtin'] == true ? ExtensionKind.builtin : ExtensionKind.xpi,
          );
        }).toList();
      });

  @override
  Future<void> installFromUrl(String url) async {
    final tmp = p.join(Directory.systemTemp.path, 'pyramid_ext_${DateTime.now().millisecondsSinceEpoch}.xpi');
    await Dio().download(url, tmp, options: Options(followRedirects: true));
    await installFromFile(tmp);
  }

  @override
  Future<void> installFromFile(String path) async {
    await e._sync(() async {
      try {
        await e._m!.send('Addon:Install', {'path': path, 'temporary': false});
      } catch (err) {
        // Extension non signée : installation temporaire (valable jusqu'à la fermeture du moteur).
        await e._m!.send('Addon:Install', {'path': path, 'temporary': true});
        e._notice('Extension chargée temporairement (non signée).');
      }
    });
    e._ctrl.add(const ExtensionsChanged());
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    await e._sync(() async {
      await e._chromeAsync('''
const resolve = arguments[arguments.length - 1];
const { AddonManager } = ChromeUtils.importESModule("resource://gre/modules/AddonManager.sys.mjs");
AddonManager.getAddonByID(arguments[0]).then(async (a) => { if (a) { if (arguments[1]) await a.enable(); else await a.disable(); } resolve(1); }).catch(() => resolve(0));''', [id, enabled]);
    });
    e._ctrl.add(const ExtensionsChanged());
  }

  @override
  Future<void> uninstall(String id) async {
    await e._sync(() async {
      await e._chromeAsync(r'''
const resolve = arguments[arguments.length - 1];
const { AddonManager } = ChromeUtils.importESModule("resource://gre/modules/AddonManager.sys.mjs");
AddonManager.getAddonByID(arguments[0]).then(async (a) => { if (a) await a.uninstall(); resolve(1); }).catch(() => resolve(0));''', [id]);
    });
    e._ctrl.add(const ExtensionsChanged());
  }

  @override
  Future<PopupHandle?> openPopup(String id) => e._sync(() async {
        final url = await e._chrome(r'''
try {
  const pol = WebExtensionPolicy.getByID(arguments[0]);
  const m = pol.extension.manifest;
  const act = m.action || m.browser_action;
  return act && act.default_popup ? pol.getURL(act.default_popup) : '';
} catch (err) { return ''; }''', [id]) as String?;
        if (url == null || url.isEmpty) return null;
        return PopupHandle(url: url);
      });
}
