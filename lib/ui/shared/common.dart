import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../core/constants.dart';
import '../../core/utils.dart';
import '../../state/browser_notifier.dart';
import '../../engine/windows/webview2_windows_engine.dart';
import '../../state/providers.dart';
import '../../services/i18n.dart';

final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

/// Écoute le provider de messages et affiche un SnackBar.
class ToastHost extends ConsumerWidget {
  final Widget child;
  final bool snack;
  const ToastHost({super.key, required this.child, this.snack = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<String?>(toastProvider, (prev, next) {
      if (!snack || next == null || next.isEmpty) return;
      messengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(next), duration: const Duration(seconds: 3), behavior: SnackBarBehavior.floating));
      Future<void>.microtask(() => ref.read(toastProvider.notifier).state = null);
    });
    return child;
  }
}

void toast(WidgetRef ref, String message) => ref.read(toastProvider.notifier).state = tr(message);

class FaviconView extends StatelessWidget {
  final String url;
  final double size;
  final Color? fallbackColor;
  const FaviconView({super.key, required this.url, this.size = 18, this.fallbackColor});

  @override
  Widget build(BuildContext context) {
    final fav = faviconUrl(url);
    final host = hostOf(url);
    final letter = (host.isEmpty ? '?' : host.replaceFirst('www.', '')[0]).toUpperCase();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fallbackColor ?? Theme.of(context).colorScheme.primary.withOpacity(0.18),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Text(letter, style: TextStyle(fontSize: size * 0.55, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
    );
    if (fav.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.network(
        fav,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback,
        loadingBuilder: (c, child, p) => p == null ? child : fallback,
      ),
    );
  }
}

Future<String?> promptText(BuildContext context, String title, {String initial = '', String hint = '', bool obscure = false}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        obscureText: obscure,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('OK')),
      ],
    ),
  );
}

Future<bool> confirmDialog(BuildContext context, String title, String message, {String action = 'Confirmer'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
      ],
    ),
  );
  return r ?? false;
}

// ---------------------------------------------------------------------------- suggestions
enum SuggestionKind { bookmark, history, search }

class Suggestion {
  final SuggestionKind kind;
  final String text;
  final String title;
  final String? url;
  const Suggestion(this.kind, this.text, {this.title = '', this.url});
}

class SuggestionService {
  static Future<List<String>> remote(SearchEngine engine, String q) async {
    try {
      final r = await http.get(Uri.parse(engine.suggestFor(q))).timeout(const Duration(milliseconds: 1500));
      if (r.statusCode != 200) return const [];
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is List && j.length > 1 && j[1] is List) {
        return (j[1] as List).map((e) => e is Map ? '${e['phrase'] ?? ''}' : '$e').where((s) => s.isNotEmpty).take(6).toList();
      }
      if (j is Map && j['data'] is Map) {
        final items = (j['data'] as Map)['items'];
        if (items is List) return items.map((e) => '${(e as Map)['value']}').take(6).toList();
      }
    } catch (_) {}
    return const [];
  }

  static Future<List<Suggestion>> query(WidgetRef ref, String raw, {bool includeRemote = true}) async {
    final q = raw.trim();
    if (q.isEmpty) return const [];
    final out = <Suggestion>[];
    final seen = <String>{};
    final low = q.toLowerCase();
    final bm = await ref.read(bookmarkRepoProvider).all();
    for (final b in bm) {
      if (b.isFolder) continue;
      if (b.title.toLowerCase().contains(low) || b.url.toLowerCase().contains(low)) {
        if (seen.add(b.url)) out.add(Suggestion(SuggestionKind.bookmark, b.url, title: b.title, url: b.url));
        if (out.length >= 3) break;
      }
    }
    final hist = await ref.read(historyRepoProvider).search(q, limit: 400);
    var h = 0;
    for (final it in hist) {
      if (seen.add(it.url)) {
        out.add(Suggestion(SuggestionKind.history, it.url, title: it.title, url: it.url));
        if (++h >= 4) break;
      }
    }
    if (includeRemote) {
      final engine = ref.read(settingsProvider).engine;
      for (final s in await remote(engine, q)) {
        out.add(Suggestion(SuggestionKind.search, s));
      }
    }
    if (!out.any((s) => s.kind == SuggestionKind.search && s.text == q)) {
      out.add(Suggestion(SuggestionKind.search, q));
    }
    return out;
  }
}

class SuggestionTile extends StatelessWidget {
  final Suggestion s;
  final VoidCallback onTap;
  final VoidCallback? onFill;
  const SuggestionTile({super.key, required this.s, required this.onTap, this.onFill});

  @override
  Widget build(BuildContext context) {
    final icon = switch (s.kind) {
      SuggestionKind.bookmark => const Icon(Icons.star_rounded, color: Colors.amber),
      SuggestionKind.history => const Icon(Icons.history_rounded),
      SuggestionKind.search => const Icon(Icons.search_rounded),
    };
    return ListTile(
      dense: true,
      leading: icon,
      title: Text(s.kind == SuggestionKind.search ? s.text : (s.title.isEmpty ? displayUrl(s.text) : s.title),
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: s.kind == SuggestionKind.search ? null : Text(displayUrl(s.text), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: onFill == null ? null : IconButton(icon: const Icon(Icons.north_west_rounded, size: 18), onPressed: onFill),
      onTap: onTap,
    );
  }
}

// ---------------------------------------------------------------------------- recherche dans la page
class FindBar extends ConsumerStatefulWidget {
  const FindBar({super.key});
  @override
  ConsumerState<FindBar> createState() => _FindBarState();
}

class _FindBarState extends ConsumerState<FindBar> {
  final TextEditingController _c = TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fs = ref.watch(findProvider);
    final nb = ref.read(browserProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _c,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(hintText: 'Rechercher dans la page', border: InputBorder.none, isDense: true),
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 250), () => nb.findInPage(v));
              },
              onSubmitted: (v) => nb.findInPage(v),
            ),
          ),
          Text(fs.text.isEmpty ? '' : (fs.total == 0 ? '0/0' : '${fs.current}/${fs.total}'),
              style: TextStyle(color: fs.total == 0 && fs.text.isNotEmpty ? cs.error : cs.onSurfaceVariant)),
          IconButton(icon: const Icon(Icons.keyboard_arrow_up_rounded), onPressed: () => nb.findInPage(_c.text, forward: false)),
          IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => nb.findInPage(_c.text)),
          IconButton(icon: const Icon(Icons.close_rounded), onPressed: nb.closeFind),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- bouclier vie privée
class ShieldPanel extends ConsumerWidget {
  const ShieldPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(browserProvider).active;
    final s = ref.watch(settingsProvider);
    final stats = ref.watch(statsProvider);
    final sn = ref.read(settingsProvider.notifier);
    final services = ref.read(servicesProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(Icons.shield_rounded, color: Theme.of(context).colorScheme.primary, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Text(displayUrl(tab?.url ?? '').isEmpty ? 'Protection de la vie privée' : displayUrl(tab!.url),
                style: Theme.of(context).textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ]),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withOpacity(0.10), borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${tab?.blockedCount ?? 0}', style: Theme.of(context).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700)),
            const Text('traqueurs et publicités bloqués sur cette page'),
            const SizedBox(height: 6),
            stats.when(
              data: (st) => Text("Aujourd'hui : ${st.today} · Total : ${st.total}", style: Theme.of(context).textTheme.bodySmall),
              loading: () => const SizedBox.shrink(),
              error: (_, __) => const SizedBox.shrink(),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bloqueur de publicités et traqueurs'),
          value: s.adblock,
          onChanged: (v) => sn.update((x) => x.copyWith(adblock: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Anti-fingerprinting'),
          value: s.antiFingerprint,
          onChanged: (v) => sn.update((x) => x.copyWith(antiFingerprint: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mode HTTPS uniquement'),
          value: s.httpsOnly,
          onChanged: (v) => sn.update((x) => x.copyWith(httpsOnly: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.security_rounded),
          title: const Text('Mode Isolement'),
          subtitle: Text(
            s.b('isolationMode', false)
                ? 'Restrictions supplémentaires actives pour les pages web.'
                : 'Renforce les restrictions JavaScript, WebGL, WebRTC et les accès locaux lorsque le moteur le permet.',
          ),
          value: s.b('isolationMode', false),
          onChanged: (value) => sn.put('isolationMode', value),
        ),
        const SizedBox(height: 8),
        Text(
          'Sur Android, GeckoView peut désactiver le JIT, WebGL et WebRTC. Sur iOS, les interfaces WebGL, WebRTC et certains capteurs sont neutralisés au niveau de la page ; WKWebView ne permet pas de désactiver son JIT. Sur Windows, certains réglages nécessitent un redémarrage du moteur.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.refresh_rounded),
            label: Text('Mettre à jour les listes (${services.adblock.rules.ruleCount} règles)'),
            onPressed: () async {
              toast(ref, 'Mise à jour des listes…');
              final ok = await services.adblock.update();
              await sn.refreshEngine();
              toast(ref, ok ? 'Listes mises à jour' : 'Échec de la mise à jour');
            },
          ),
        ),
      ]),
    );
  }
}

/// Sélecteur de fichier + installation d'une extension (le moteur décide du format accepté).
Future<bool> _confirmWebView2ExtensionPermissions(BuildContext context, String path) async {
  final manifest = await WebView2ExtensionPackage.inspect(path);
  final requested = [...manifest.permissions, ...manifest.hostPermissions];
  final granted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Autoriser ' + manifest.name + ' ?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Version ' + manifest.version),
              if (manifest.description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(manifest.description),
              ],
              const SizedBox(height: 14),
              const Text('Autorisations demandées', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              if (requested.isEmpty)
                const Text('Aucune autorisation supplémentaire déclarée.')
              else
                for (final permission in requested)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.circle, size: 7),
                        const SizedBox(width: 8),
                        Expanded(child: SelectableText(permission)),
                      ],
                    ),
                  ),
              const SizedBox(height: 12),
              const Text('Une extension autorisée peut lire ou modifier les pages et les données associées aux sites indiqués. Elle ne sera pas chargée dans l’espace StrasseVault.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Refuser')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Autoriser et installer')),
      ],
    ),
  );
  return granted == true;
}

Future<void> pickAndInstallExtension(BuildContext context, WidgetRef ref) async {
  final api = ref.read(engineProvider).extensions;
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: api.importExtensions);
  final path = r?.files.single.path;
  if (path == null) return;
  try {
    if (Platform.isWindows && !await _confirmWebView2ExtensionPermissions(context, path)) return;
    await api.installFromFile(path);
    ref.invalidate(extensionsProvider);
    toast(ref, 'Extension installée');
  } catch (e) {
    toast(ref, "Échec de l'installation : $e");
  }
}


Future<void> pickAndInstallWebView2Directory(BuildContext context, WidgetRef ref) async {
  final path = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choisir un dossier d’extension Manifest V3');
  if (path == null) return;
  final api = ref.read(engineProvider).extensions;
  try {
    if (!await _confirmWebView2ExtensionPermissions(context, path)) return;
    await api.installFromFile(path);
    ref.invalidate(extensionsProvider);
    toast(ref, 'Extension installée');
  } catch (error) {
    toast(ref, "Échec de l'installation : $error");
  }
}

Future<void> installExtensionFromUrlDialog(BuildContext context, WidgetRef ref) async {
  final hint = Platform.isAndroid
      ? 'https://…/extension.xpi'
      : 'https://…/extension.js, extension.json ou extension.zip';
  final url = await promptText(context, "Installer depuis une URL", hint: hint);
  if (url == null || url.trim().isEmpty) return;
  try {
    await ref.read(engineProvider).extensions.installFromUrl(url.trim());
    ref.invalidate(extensionsProvider);
    toast(ref, 'Extension installée');
  } catch (e) {
    toast(ref, "Échec de l'installation : $e");
  }
}

Future<void> openExtensionPopup(BuildContext context, WidgetRef ref, String id, String name) async {
  final handle = await ref.read(engineProvider).extensions.openPopup(id);
  if (handle == null) {
    toast(ref, "$name n'a pas de fenêtre popup");
    return;
  }
  if (handle.url != null) {
    await ref.read(browserProvider.notifier).openTab(url: handle.url);
    return;
  }
  if (handle.widget != null && context.mounted) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SizedBox(height: MediaQuery.of(ctx).size.height * 0.6, child: handle.widget),
    );
  }
}
