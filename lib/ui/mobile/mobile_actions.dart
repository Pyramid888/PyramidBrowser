import 'package:flutter/material.dart' hide Text, Actions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../services/i18n.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../shared/actions.dart';
import '../shared/common.dart';
import '../shared/settings_view.dart';
import 'mobile_menu.dart';
import 'mobile_pages.dart';
import 'mobile_tabs.dart';

export '../shared/actions.dart' show ActionDef, kActions, kDefaultMenuMobile;

class MobileActions {
  static Future<void> run(BuildContext context, WidgetRef ref, String id) async {
    switch (id) {
      case 'tabs':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TabsManagerPage()));
      case 'menu':
        await showMenuPanel(context, ref);
      case 'secret':
        await enterSecretMode(context, ref);
      case 'qr':
        final r = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const QrScannerPage()));
        if (r != null && r.isNotEmpty) await ref.read(browserProvider.notifier).navigate(r);
      case 'textSize':
        await _textSizeDialog(context, ref);
      default:
        await Actions.run(context, ref, id);
    }
  }

  static Future<void> _textSizeDialog(BuildContext context, WidgetRef ref) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Consumer(builder: (ctx, ref, _) {
        final z = ref.watch(browserProvider).active?.zoom ?? 1.0;
        final nb = ref.read(browserProvider.notifier);
        return AlertDialog(
          title: const Text('Taille du texte'),
          content: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () => nb.changeZoom(-0.1)),
            SizedBox(width: 70, child: Text('${(z * 100).round()} %', textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.titleLarge)),
            IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => nb.changeZoom(0.1)),
          ]),
          actions: [
            TextButton(onPressed: nb.resetZoom, child: const Text('Réinitialiser')),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        );
      }),
    );
  }

  static bool isActive(WidgetRef ref, String id) {
    final st = ref.watch(browserProvider);
    final t = st.active;
    if (t == null) return false;
    return switch (id) {
      'desktop' => t.desktopMode,
      'dark' => t.darkMode || ref.watch(settingsProvider).forceDark,
      'secret' => st.secretView,
      'pin' => t.pinned,
      'mute' => t.muted,
      'translate' => t.translated,
      'split' => t.splitWith != null,
      _ => false,
    };
  }

  static bool isEnabled(WidgetRef ref, String id) {
    final st = ref.watch(browserProvider);
    final t = st.active;
    final page = t != null && !t.showHome;
    switch (id) {
      case 'back':
        return page;
      case 'forward':
        return t != null && ((t.showHome && t.url.isNotEmpty) || t.canGoForward);
      case 'find':
      case 'desktop':
      case 'dark':
      case 'textSize':
      case 'share':
      case 'addBookmark':
      case 'reader':
      case 'tts':
      case 'hide':
      case 'translate':
      case 'pdf':
      case 'print':
      case 'devtools':
      case 'pip':
      case 'videoSpeed':
      case 'addCollection':
      case 'savePassword':
      case 'fill':
      case 'installApp':
      case 'visualSearch':
        return page;
      default:
        return true;
    }
  }
}

// ---------------------------------------------------------------------------------- Mode Secret
Future<bool> _authenticate(BuildContext context, WidgetRef ref) async {
  final s = ref.read(settingsProvider);
  if (ref.read(secretUnlockedProvider)) return true;
  switch (s.secretLock) {
    case SecretLock.none:
      return true;
    case SecretLock.biometric:
      try {
        final auth = LocalAuthentication();
        final supported = await auth.isDeviceSupported();
        if (!supported) return true;
        return await auth.authenticate(
          localizedReason: 'Déverrouillez le Mode Secret',
          options: const AuthenticationOptions(stickyAuth: true),
        );
      } catch (_) {
        return false;
      }
    case SecretLock.password:
      final pw = await promptText(context, 'Mot de passe du Mode Secret', obscure: true);
      if (pw == null) return false;
      final ok = hashPassword(pw) == s.secretPasswordHash;
      if (!ok) toast(ref, 'Mot de passe incorrect');
      return ok;
  }
}

Future<void> enterSecretMode(BuildContext context, WidgetRef ref) async {
  final nb = ref.read(browserProvider.notifier);
  if (ref.read(browserProvider).secretView) {
    await nb.setSecretView(false);
    return;
  }
  if (!ref.read(settingsProvider).secretIntroSeen) {
    final go = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const SecretIntroPage()));
    if (go != true) return;
    ref.read(settingsProvider.notifier).update((x) => x.copyWith(secretIntroSeen: true));
  }
  if (!context.mounted) return;
  final ok = await _authenticate(context, ref);
  if (!ok) return;
  ref.read(secretUnlockedProvider.notifier).state = true;
  await nb.setSecretView(true);
}

Future<bool> authenticateForSecret(BuildContext context, WidgetRef ref) async {
  final ok = await _authenticate(context, ref);
  if (ok) ref.read(secretUnlockedProvider.notifier).state = true;
  return ok;
}

class SecretIntroPage extends StatelessWidget {
  const SecretIntroPage({super.key});

  @override
  Widget build(BuildContext context) => Theme(
        data: mobileTheme(Brightness.dark, secret: true),
        child: Scaffold(
          appBar: AppBar(leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context, false))),
          body: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.visibility_off_rounded, size: 56, color: PyramidColors.secretAccent),
              const SizedBox(height: 18),
              Text('Gardez votre navigation privée et sûre', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              const Text("Le Mode Secret offre la même navigation qu'habituellement, avec une protection supplémentaire.", style: TextStyle(height: 1.5, color: Colors.white70)),
              const SizedBox(height: 8),
              const Text("Les cookies et l'historique des sites visités sont isolés et effacés dès que tous vos onglets secrets sont fermés.", style: TextStyle(height: 1.5, color: Colors.white70)),
              const SizedBox(height: 8),
              const Text("Les pages ajoutées aux favoris ou téléchargées restent sur l'appareil.", style: TextStyle(height: 1.5, color: Colors.white70)),
              const SizedBox(height: 18),
              const Text("Lorsque vous utilisez le Mode Secret, vos activités peuvent rester visibles par :", style: TextStyle(height: 1.5, color: Colors.white70)),
              const Text("• les sites web que vous visitez et votre fournisseur d'accès", style: TextStyle(height: 1.5, color: Colors.white70)),
              const Text("• les applications que vous utilisez en parallèle (clavier, accessibilité)", style: TextStyle(height: 1.5, color: Colors.white70)),
              const Spacer(),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: PyramidColors.secretAccent, padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14)),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Démarrer'),
                ),
              ),
            ]),
          ),
        ),
      );
}
