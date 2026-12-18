import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme.dart';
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

class PyramidApp extends StatefulWidget {
  const PyramidApp({super.key});
  @override
  State<PyramidApp> createState() => _PyramidAppState();
}

class _PyramidAppState extends State<PyramidApp> {
  final ValueNotifier<String> _status = ValueNotifier<String>('Démarrage…');
  bool _ready = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    setState(() {
      _error = null;
      _ready = false;
    });
    try {
      await AppServices.bootstrap(status: (s) => _status.value = s);
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return const _ReadyApp();
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: isDesktopPlatform ? desktopTheme(Brightness.light) : mobileTheme(Brightness.light),
      darkTheme: isDesktopPlatform ? desktopTheme(Brightness.dark) : mobileTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const PyramidLogo(size: 84),
              const SizedBox(height: 18),
              const Text('PyramidBrowser', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              const SizedBox(height: 28),
              if (_error == null) ...[
                const CircularProgressIndicator(),
                const SizedBox(height: 18),
                ValueListenableBuilder<String>(valueListenable: _status, builder: (_, v, __) => Text(v, textAlign: TextAlign.center)),
              ] else ...[
                Text('Impossible de démarrer : $_error', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: _boot, child: const Text('Réessayer')),
              ],
            ]),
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

class _ReadyAppState extends ConsumerState<_ReadyApp> with WidgetsBindingObserver {
  late final NativeOverlayObserver _observer = NativeOverlayObserver(ref);
  StreamSubscription<Uri>? _linkSub;
  Timer? _dropTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref.read(browserProvider.notifier).start();
      if (LaunchArgs.appUrl != null) await ref.read(browserProvider.notifier).openTab(url: LaunchArgs.appUrl, appMode: true);
      _listenLinks();
      final services = ref.read(servicesProvider);
      if (services.adblock.isStale) {
        unawaited(services.adblock.update().then((ok) async {
          if (ok) await ref.read(settingsProvider.notifier).refreshEngine();
        }));
      }
      _dropTimer = Timer.periodic(const Duration(seconds: 90), (_) => _checkDrop());
    });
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
    if (state == AppLifecycleState.paused && isMobilePlatform) {
      // Le Mode Secret se reverrouille quand l'application passe en arrière-plan.
      ref.read(secretUnlockedProvider.notifier).state = false;
      if (ref.read(browserProvider).secretView && ref.read(browserProvider).standardCount > 0) {
        ref.read(browserProvider.notifier).setSecretView(false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _linkSub?.cancel();
    _dropTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
      title: 'PyramidBrowser',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: messengerKey,
      themeMode: mode,
      theme: light,
      darkTheme: dark,
      locale: Locale(I18n.code),
      supportedLocales: [for (final c in kUiLanguages.keys) Locale(c)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorObservers: desktop ? [_observer] : const [],
      builder: (ctx, child) => ToastHost(snack: !desktop, child: child ?? const SizedBox.shrink()),
      home: desktop ? const DesktopShell() : const MobileShell(),
    );
  }
}
