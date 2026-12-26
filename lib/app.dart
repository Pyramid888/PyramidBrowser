import 'dart:async';
import 'dart:io';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import 'core/theme.dart';
import 'data/strasse_vault.dart';
import 'core/utils.dart';
import 'services/i18n.dart';
import 'state/browser_notifier.dart';
import 'state/providers.dart';
import 'state/services.dart';
import 'ui/desktop/desktop_shell.dart';
import 'ui/mobile/mobile_shell.dart';
import 'ui/shared/common.dart';
import 'ui/shared/feature_panels.dart';
import 'ui/shared/home_view.dart';

class LaunchArgs {
  static String? appUrl;
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class StrasseBrowserApp extends StatefulWidget {
  const StrasseBrowserApp({super.key});

  @override
  State<StrasseBrowserApp> createState() => _StrasseBrowserAppState();
}

class _StrasseBrowserAppState extends State<StrasseBrowserApp> {
  String _status = 'Démarrage de StrasseBrowser…';
  Object? _error;
  bool _ready = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    if (_busy) return;
    _busy = true;
    setState(() {
      _error = null;
      _status = 'Préparation du stockage local…';
    });
    try {
      await AppServices.bootstrap(status: (message) {
        if (mounted) setState(() => _status = message);
      });
      if (mounted) setState(() => _ready = true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return const _ReadyApp();

    final dark = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF4D9CFF),
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF0B0D12),
      useMaterial3: true,
    );
    return MaterialApp(
      title: 'StrasseBrowser',
      debugShowCheckedModeBanner: false,
      theme: dark,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.public_rounded, size: 62),
                    const SizedBox(height: 18),
                    Text('StrasseBrowser', style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 20),
                    if (_error == null) ...[
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text(_status, textAlign: TextAlign.center),
                    ] else ...[
                      const Icon(Icons.error_outline_rounded, size: 36),
                      const SizedBox(height: 12),
                      const Text('Le navigateur n’a pas pu démarrer.', textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      SelectableText('$_error', textAlign: TextAlign.center),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: _busy ? null : _bootstrap,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Réessayer'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadyApp extends ConsumerStatefulWidget {
  const _ReadyApp();
  @override
  ConsumerState<_ReadyApp> createState() => _ReadyAppState();
}

class _ReadyAppState extends ConsumerState<_ReadyApp> with WidgetsBindingObserver, WindowListener {
  late final NativeOverlayObserver _observer = NativeOverlayObserver(ref);
  StreamSubscription<Uri>? _linkSub;
  Timer? _dropTimer;
  bool _engineLoading = true;
  bool _closing = false;
  bool _locking = false;
  bool _sensitiveUiHidden = false;
  bool _lockFailed = false;
  Timer? _idleLockTimer;
  Object? _engineError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleVaultIdleLock();
    if (Platform.isWindows) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startBrowser());
    });
  }

  Future<void> _startBrowser() async {
    try {
      await ref.read(browserProvider.notifier).start();
      if (!mounted) return;
      if (LaunchArgs.appUrl != null) {
        await ref.read(browserProvider.notifier).openTab(url: LaunchArgs.appUrl, appMode: true);
      }
      _listenLinks();
      final services = ref.read(servicesProvider);
      if (services.adblock.isStale) {
        unawaited(services.adblock.update().then((ok) async {
          if (ok) await ref.read(settingsProvider.notifier).refreshEngine();
        }));
      }
      _dropTimer ??= Timer.periodic(const Duration(seconds: 90), (_) => _checkDrop());
    } catch (error) {
      if (mounted) setState(() => _engineError = error);
    } finally {
      if (mounted) setState(() => _engineLoading = false);
    }
  }

  void _scheduleVaultIdleLock() {
    _idleLockTimer?.cancel();
    if (!mounted || !AppServices.ready || !AppServices.instance.vaultUnlocked || _closing) return;
    _idleLockTimer = Timer(const Duration(minutes: 5), () {
      unawaited(_lockForBackground());
    });
  }

  void _registerInteraction() {
    if (AppServices.ready && AppServices.instance.vaultUnlocked) {
      _scheduleVaultIdleLock();
    }
  }

  @override
  void onWindowBlur() {
    if (!Platform.isWindows || _closing || _lockFailed || !mounted) return;
    if (AppServices.instance.vaultUnlocked) {
      setState(() => _sensitiveUiHidden = true);
      _scheduleVaultIdleLock();
    }
  }

  @override
  void onWindowFocus() {
    if (Platform.isWindows && mounted && !_locking && !_closing && !_lockFailed) {
      setState(() => _sensitiveUiHidden = false);
      _registerInteraction();
    }
  }

  @override
  void onWindowClose() {
    if (!Platform.isWindows || _closing) return;
    _closing = true;
    _idleLockTimer?.cancel();
    _sensitiveUiHidden = true;
    unawaited(_closeWindowsApp());
  }

  Future<void> _closeWindowsApp() async {
    try {
      if (AppServices.ready) {
        appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
        await ref.read(browserProvider.notifier).lockSecretTabs();
      }
      await AppServices.shutdown();
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (error) {
      _closing = false;
      if (mounted) setState(() { _sensitiveUiHidden = true; _lockFailed = true; });
      messengerKey.currentState?.showSnackBar(
        SnackBar(content: Text('Impossible de verrouiller StrasseVault : $error')),
      );
    }
  }

  Future<void> _lockForBackground({bool keepHidden = false}) async {
    if (_locking || _closing || !mounted || !AppServices.ready) {
      if (!keepHidden && mounted) setState(() => _sensitiveUiHidden = false);
      return;
    }
    _locking = true;
    _idleLockTimer?.cancel();
    if (mounted) setState(() => _sensitiveUiHidden = true);
    try {
      appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      await ref.read(browserProvider.notifier).lockSecretTabs();
      ref.invalidate(passwordsProvider);
      ref.invalidate(autofillProvider);
      ref.invalidate(vaultBookmarksProvider);
      ref.invalidate(vaultDownloadsProvider);
      _lockFailed = false;
      if (mounted && !keepHidden) setState(() => _sensitiveUiHidden = false);
    } catch (error) {
      _lockFailed = true;
      if (mounted) {
        setState(() => _sensitiveUiHidden = true);
        ref.read(toastProvider.notifier).state =
            'StrasseVault n’a pas pu se verrouiller correctement : $error';
      }
    } finally {
      _locking = false;
    }
  }

  Future<void> _checkDrop() async {
    try {
      final sync = await buildSync(ref);
      if (sync == null) return;
      await sync.heartbeat();
      final items = await sync.receive();
      if (items.isNotEmpty) {
        ref.read(dropInboxProvider.notifier).state = [...ref.read(dropInboxProvider), ...items];
        ref.read(toastProvider.notifier).state = '${tr('Reçu de')} ${items.first.from} : ${items.first.title}';
      }
    } catch (_) {}
  }

  Future<void> _listenLinks() async {
    try {
      final links = AppLinks();
      final initial = await links.getInitialLink();
      if (initial != null) _handleUri(initial);
      _linkSub = links.uriLinkStream.listen(_handleUri);
    } catch (_) {}
  }

  void _handleUri(Uri uri) {
    final nb = ref.read(browserProvider.notifier);
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      nb.openTab(url: uri.toString());
    } else if (uri.scheme == 'pyramid' && uri.host == 'app' && uri.queryParameters['url'] != null) {
      nb.openTab(url: uri.queryParameters['url'], appMode: true);
    } else if (uri.path.toLowerCase().endsWith('.xpi') && (uri.scheme == 'file' || uri.scheme == 'content')) {
      ref.read(engineProvider).extensions.installFromFile(uri.scheme == 'file' ? uri.toFilePath() : uri.toString()).then((_) {
        ref.invalidate(extensionsProvider);
        ref.read(toastProvider.notifier).state = 'Extension installée';
      }).catchError((Object e) {
        ref.read(toastProvider.notifier).state = "Échec de l'installation : $e";
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if ((AppServices.instance.vaultUnlocked || StrasseVault.isUnlocked) && mounted && !_sensitiveUiHidden) {
        setState(() => _sensitiveUiHidden = true);
      }
    }

    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      unawaited(_lockForBackground(keepHidden: true));
    }

    if (state == AppLifecycleState.resumed && !_locking && !_lockFailed && mounted) {
      setState(() => _sensitiveUiHidden = false);
      _registerInteraction();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isWindows) windowManager.removeListener(this);
    _idleLockTimer?.cancel();
    _linkSub?.cancel();
    _dropTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(secretUnlockedProvider, (previous, next) {
      if (next) {
        _scheduleVaultIdleLock();
      } else {
        _idleLockTimer?.cancel();
        _idleLockTimer = null;
      }
    });
    final s = ref.watch(settingsProvider);
    final mode = switch (s.themeMode) { 1 => ThemeMode.light, 2 => ThemeMode.dark, _ => ThemeMode.system };
    final desktop = isDesktopPlatform;
    final preset = kThemePresets[s.str('themePreset', 'default')]?.$2;
    final amoled = s.b('amoled', false);
    ThemeData light = desktop ? desktopTheme(Brightness.light) : mobileTheme(Brightness.light);
    ThemeData dark = desktop ? desktopTheme(Brightness.dark) : mobileTheme(Brightness.dark);
    light = withAccent(light, Brightness.light, preset);
    dark = withAccent(dark, Brightness.dark, preset, amoled: amoled);
    return MaterialApp(
      key: ValueKey('app-${I18n.code}'),
      title: 'StrasseBrowser',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      scaffoldMessengerKey: messengerKey,
      themeMode: mode,
      theme: light,
      darkTheme: dark,
      locale: Locale(I18n.code),
      supportedLocales: [for (final c in kUiLanguages.keys) Locale(c)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorObservers: desktop ? [_observer] : const [],
      builder: (ctx, child) => ToastHost(snack: !desktop, child: child ?? const SizedBox.shrink()),
      home: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _registerInteraction(),
        onPointerSignal: (_) => _registerInteraction(),
        child: Focus(
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent) _registerInteraction();
            return KeyEventResult.ignored;
          },
          child: Stack(
            children: [
          Positioned.fill(
            child: AbsorbPointer(
              absorbing: _engineLoading || _engineError != null,
              child: desktop ? const DesktopShell() : const MobileShell(),
            ),
          ),
          if (_engineLoading)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  elevation: 2,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const LinearProgressIndicator(minHeight: 2),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tr('Démarrage du moteur Gecko…'),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_engineError != null)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor.withOpacity(0.94),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline_rounded, size: 38),
                            const SizedBox(height: 12),
                            Text(
                              tr('Impossible de démarrer le moteur Gecko'),
                              style: Theme.of(context).textTheme.titleMedium,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 10),
                            SelectableText(
                              '$_engineError',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              tr('Fermez puis relancez StrasseBrowser après avoir vérifié son installation.'),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_sensitiveUiHidden)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.lock_outline_rounded, size: 44),
                        const SizedBox(height: 12),
                        Text(
                          _lockFailed
                              ? 'StrasseVault n’a pas pu verrouiller toutes les données. Fermez l’application et relancez-la avant de reprendre.'
                              : 'StrasseVault a verrouillé les données sensibles.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ],
          ),
        ),
      ),
    );
  }
}
