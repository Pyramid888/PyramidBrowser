import 'dart:async';
import 'dart:io';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import 'core/theme.dart';
import 'core/utils.dart';
import 'services/i18n.dart';
import 'state/browser_notifier.dart';
import 'state/providers.dart';
import 'state/services.dart';
import 'data/strasse_vault.dart';
import 'ui/desktop/desktop_shell.dart';
import 'ui/mobile/mobile_shell.dart';
import 'ui/shared/common.dart';
import 'ui/shared/feature_panels.dart';
import 'ui/shared/home_view.dart';

class LaunchArgs {
  static String? appUrl;
}

class StrasseBrowserApp extends StatefulWidget {
  const StrasseBrowserApp({super.key});
  @override
  State<StrasseBrowserApp> createState() => _StrasseBrowserAppState();
}

class _StrasseBrowserAppState extends State<StrasseBrowserApp> {
  final ValueNotifier<String> _status = ValueNotifier<String>('Démarrage…');
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _confirmation = TextEditingController();

  bool _checkingVault = true;
  bool _vaultExists = false;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  bool _busy = false;
  bool _ready = false;
  int _sessionEpoch = 0;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _checkVault();
  }

  Future<void> _checkVault() async {
    try {
      final exists = await StrasseVault.hasExistingVault();
      final biometricAvailable = await StrasseVault.canUseBiometrics();
      final biometricEnabled = await StrasseVault.biometricUnlockEnabled();
      if (!mounted) return;
      setState(() {
        _vaultExists = exists;
        _biometricAvailable = biometricAvailable;
        _biometricEnabled = biometricAvailable && biometricEnabled;
        _checkingVault = false;
      });
      if (StrasseVault.isUnlocked) await _boot();
    } catch (error) {
      if (mounted) {
        setState(() {
          _checkingVault = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _unlockOrCreate() async {
    if (_busy) return;
    final password = _passphrase.text;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_vaultExists) {
        await StrasseVault.unlock(password, requireBiometrics: _biometricEnabled);
      } else {
        if (password != _confirmation.text) {
          throw const StrasseVaultException('Les deux phrases secrètes ne correspondent pas.');
        }
        await StrasseVault.create(password);
        await StrasseVault.setBiometricUnlockEnabled(_biometricEnabled);
        _vaultExists = true;
      }
      _passphrase.clear();
      _confirmation.clear();
      await _boot();
    } catch (error) {
      await StrasseVault.lock();
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _boot() async {
    try {
      await AppServices.bootstrap(status: (message) => _status.value = message);
      if (mounted) {
        setState(() {
          _ready = true;
          _error = null;
        });
      }
    } catch (error) {
      try {
        await AppServices.shutdown();
      } catch (_) {}
      await StrasseVault.lock();
      if (mounted) {
        setState(() {
          _ready = false;
          _error = error;
        });
      }
    }
  }

  void _onVaultLocked() {
    if (!mounted) return;
    setState(() {
      _ready = false;
      _vaultExists = true;
      _checkingVault = false;
      _error = null;
      _sessionEpoch++;
    });
    _passphrase.clear();
    _confirmation.clear();
  }

  @override
  void dispose() {
    _passphrase.dispose();
    _confirmation.dispose();
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6B3FE0)),
      useMaterial3: true,
    );
    final darkTheme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF6B3FE0),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    );

    if (_ready) {
      return ProviderScope(
        key: ValueKey<int>(_sessionEpoch),
        child: _ReadyApp(onVaultLocked: _onVaultLocked),
      );
    }

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      darkTheme: darkTheme,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: PyramidLogo(size: 84)),
                    const SizedBox(height: 18),
                    const Text(
                      'StrasseBrowser',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'StrasseVault',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _vaultExists
                          ? 'Déverrouillez votre coffre pour accéder aux profils, favoris, mots de passe et sessions.'
                          : 'Créez une phrase secrète pour protéger les données locales de StrasseBrowser.',
                      textAlign: TextAlign.center,
                    ),
                    if (Platform.isWindows) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Sur Windows, les vérifications de réputation SmartScreen de WebView2 sont désactivées afin d’éviter les requêtes facultatives de réputation vers Microsoft. La protection anti-hameçonnage et les avertissements de téléchargement de SmartScreen sont donc réduits. Certains diagnostics WebView2 nécessaires restent gérés par Windows.',
                        style: TextStyle(fontSize: 12),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 22),
                    if (_checkingVault) ...[
                      const Center(child: CircularProgressIndicator()),
                      const SizedBox(height: 10),
                      const Text('Vérification du coffre…', textAlign: TextAlign.center),
                    ] else ...[
                      if (_biometricAvailable) ...[
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          value: _biometricEnabled,
                          onChanged: _busy
                              ? null
                              : (enabled) async {
                                  try {
                                    await StrasseVault.setBiometricUnlockEnabled(enabled);
                                    if (mounted) {
                                      setState(() {
                                        _biometricEnabled = enabled;
                                        _error = null;
                                      });
                                    }
                                  } catch (error) {
                                    if (mounted) setState(() => _error = error);
                                  }
                                },
                          title: Text(
                            Platform.isWindows
                                ? 'Utiliser Windows Hello'
                                : Platform.isIOS
                                    ? 'Face ID, Touch ID ou code de l’appareil'
                                    : 'Exiger une biométrie forte',
                          ),
                          subtitle: const Text(
                            'Vérification supplémentaire. La phrase secrète reste nécessaire.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      TextField(
                        controller: _passphrase,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: _vaultExists ? TextInputAction.done : TextInputAction.next,
                        onSubmitted: (_) {
                          if (_vaultExists) _unlockOrCreate();
                        },
                        decoration: const InputDecoration(
                          labelText: 'Phrase secrète',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                      if (!_vaultExists) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _confirmation,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _unlockOrCreate(),
                          decoration: const InputDecoration(
                            labelText: 'Confirmer la phrase secrète',
                            border: OutlineInputBorder(),
                            prefixIcon: Icon(Icons.lock_reset),
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Utilisez au moins 12 caractères. La phrase secrète n’est pas enregistrée. Si vous la perdez, les données du coffre ne pourront pas être récupérées.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          '$_error',
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: _busy ? null : _unlockOrCreate,
                        icon: _busy
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : Icon(_vaultExists ? Icons.lock_open : Icons.security),
                        label: Text(_vaultExists ? 'Déverrouiller' : 'Créer le coffre'),
                      ),
                      if (_busy) ...[
                        const SizedBox(height: 12),
                        ValueListenableBuilder<String>(
                          valueListenable: _status,
                          builder: (_, value, __) => Text(value, textAlign: TextAlign.center),
                        ),
                      ],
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
  final VoidCallback onVaultLocked;
  const _ReadyApp({required this.onVaultLocked});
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
  Timer? _windowBlurLockTimer;
  Object? _engineError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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

  @override
  void onWindowBlur() {
    if (!Platform.isWindows || _closing || _lockFailed || !mounted) return;
    setState(() => _sensitiveUiHidden = true);
    _windowBlurLockTimer?.cancel();
    _windowBlurLockTimer = Timer(const Duration(seconds: 45), () {
      unawaited(_lockForBackground());
    });
  }

  @override
  void onWindowFocus() {
    _windowBlurLockTimer?.cancel();
    _windowBlurLockTimer = null;
    if (Platform.isWindows && mounted && !_locking && !_closing && !_lockFailed) {
      setState(() => _sensitiveUiHidden = false);
    }
  }

  @override
  void onWindowClose() {
    if (!Platform.isWindows || _closing) return;
    _closing = true;
    _windowBlurLockTimer?.cancel();
    _sensitiveUiHidden = true;
    unawaited(_closeWindowsApp());
  }

  Future<void> _closeWindowsApp() async {
    try {
      await ref.read(browserProvider.notifier).prepareForVaultLock();
      await AppServices.shutdown();
      await StrasseVault.lock();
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

  Future<void> _lockForBackground() async {
    if (_locking || _closing || !mounted) return;
    _locking = true;
    if (mounted) setState(() => _sensitiveUiHidden = true);
    try {
      await ref.read(browserProvider.notifier).prepareForVaultLock();
      await AppServices.shutdown();
      await StrasseVault.lock();
      _lockFailed = false;
      if (mounted) widget.onVaultLocked();
    } catch (error) {
      _lockFailed = true;
      if (mounted) {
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
      if (mounted && !_sensitiveUiHidden) {
        setState(() => _sensitiveUiHidden = true);
      }
    }

    if (state == AppLifecycleState.paused) {
      unawaited(_lockForBackground());
      if (isMobilePlatform) {
        ref.read(secretUnlockedProvider.notifier).state = false;
        if (ref.read(browserProvider).secretView && ref.read(browserProvider).standardCount > 0) {
          ref.read(browserProvider.notifier).setSecretView(false);
        }
      }
    }

    if (state == AppLifecycleState.resumed && !_locking && !_lockFailed && !Platform.isWindows) {
      if (mounted) setState(() => _sensitiveUiHidden = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isWindows) windowManager.removeListener(this);
    _windowBlurLockTimer?.cancel();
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
      title: 'StrasseBrowser',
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
      home: Stack(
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
                              : 'StrasseVault verrouille vos données…',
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
    );
  }
}
