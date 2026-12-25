import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import '../../core/utils.dart';
import '../../services/i18n.dart';
import '../mobile/toolbar_editor.dart';
import '../shared/actions.dart';
import '../shared/shortcuts.dart';
import 'desktop_shell.dart';
import '../../data/models.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../shared/common.dart';
import '../shared/panels.dart';
import '../shared/settings_view.dart';

/// Affiche un panneau flottant ancré (le masquage de la vue Gecko native est géré par NativeOverlayObserver).
Future<T?> showPopover<T>(
  BuildContext context, {
  required Widget Function(BuildContext) builder,
  double width = 360,
  double? height,
  Alignment alignment = Alignment.topRight,
  EdgeInsets margin = const EdgeInsets.fromLTRB(8, 84, 8, 8),
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'fermer',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, __) => SafeArea(
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: margin,
          child: Material(
            elevation: 10,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            color: Theme.of(ctx).colorScheme.surface,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width, maxHeight: height ?? (MediaQuery.of(ctx).size.height - 110)),
              child: SizedBox(width: width, height: height, child: builder(ctx)),
            ),
          ),
        ),
      ),
    ),
  );
}

class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? shortcut;
  final VoidCallback onTap;
  final bool checked;
  const _MenuRow({required this.icon, required this.label, required this.onTap, this.shortcut, this.checked = false});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(children: [
            Icon(icon, size: 19),
            const SizedBox(width: 14),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5))),
            if (checked) Icon(Icons.check_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
            if (shortcut != null) Text(shortcut!, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ]),
        ),
      );
}

/// Menu hamburger (style Firefox), entièrement personnalisable (réglage « desktopMenu »).
Future<void> showMainMenu(BuildContext context, WidgetRef ref, {required Future<void> Function(String) onAction}) {
  return showPopover<void>(context, width: 340, builder: (ctx) {
    return Consumer(builder: (ctx, ref, _) {
      final s = ref.watch(settingsProvider);
      final tab = ref.watch(browserProvider).active;
      final nb = ref.read(browserProvider.notifier);
      final ids = s.list('desktopMenu', kDefaultMenuDesktop).where(kActions.containsKey).toList();
      void close() => Navigator.of(ctx).pop();
      return SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            margin: const EdgeInsets.all(10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF6B3FE0), Color(0xFF3A1D8F)]), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              const Icon(Icons.shield_moon_rounded, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(child: Text('Protection renforcée active : traqueurs, publicités et fingerprinting bloqués.', style: const TextStyle(color: Colors.white, fontSize: 12.5))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Row(children: [
              const Icon(Icons.zoom_in_rounded, size: 19),
              const SizedBox(width: 14),
              const Expanded(child: Text('Zoom', style: TextStyle(fontSize: 13.5))),
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove_rounded), onPressed: () => nb.changeZoom(-0.1)),
              SizedBox(width: 48, child: Text('${((tab?.zoom ?? 1) * 100).round()} %', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5))),
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_rounded), onPressed: () => nb.changeZoom(0.1)),
            ]),
          ),
          const Divider(height: 8),
          for (final id in ids)
            _MenuRow(
              icon: kActions[id]!.icon,
              label: tr(kActions[id]!.label),
              checked: MobileLikeEnabled.active(ref, id),
              onTap: () {
                close();
                onAction(id);
              },
            ),
          const Divider(height: 8),
          _MenuRow(
            icon: Icons.tune_rounded,
            label: tr('Personnaliser le menu et la barre d\'outils…'),
            onTap: () {
              close();
              showPanel(context, tr('Personnaliser'), const ToolbarEditorPage(desktop: true), width: 660, height: 660);
            },
          ),
          _MenuRow(
            icon: Icons.keyboard_alt_outlined,
            label: tr('Raccourcis clavier…'),
            onTap: () {
              close();
              showPanel(context, tr('Raccourcis clavier'), const ShortcutsPanel(), width: 520, height: 640);
            },
          ),
          _MenuRow(icon: Icons.power_settings_new_rounded, label: tr('Quitter'), shortcut: 'Ctrl+Maj+Q', onTap: () => windowManager.close()),
          const SizedBox(height: 6),
        ]),
      );
    });
  });
}

Future<void> showSettingsDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(children: [
              Expanded(child: Text('Paramètres', style: Theme.of(ctx).textTheme.titleLarge)),
              IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx)),
            ]),
          ),
          const Expanded(child: SettingsView()),
        ]),
      ),
    ),
  );
}

Future<void> showShieldPopover(BuildContext context) =>
    showPopover<void>(context, width: 380, alignment: Alignment.topLeft, margin: const EdgeInsets.fromLTRB(150, 84, 8, 8), builder: (_) => const ShieldPanel());

Future<void> showDownloadsPopover(BuildContext context, WidgetRef ref, {bool secure = false}) =>
    showPopover<void>(
      context,
      width: 440,
      height: 480,
      builder: (_) => DownloadsPanel(secure: secure),
    );

Future<void> showExtensionsPopover(BuildContext context, WidgetRef ref) => showPopover<void>(context, width: 460, height: 540, builder: (_) => const ExtensionsPanel());

Future<void> showProfilePopover(BuildContext context, WidgetRef ref) {
  return showPopover<void>(context, width: 300, builder: (ctx) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 16),
      const CircleAvatar(radius: 28, backgroundColor: Color(0xFF6B3FE0), child: Icon(Icons.person_rounded, color: Colors.white, size: 30)),
      const SizedBox(height: 8),
      const Text('Profil local', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      const Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Text('Vos données restent chiffrées sur cet appareil. Aucune synchronisation cloud.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5)),
      ),
      const Divider(height: 1),
      _MenuRow(icon: Icons.local_fire_department_outlined, label: 'Broyeur', onTap: () {
        Navigator.pop(ctx);
        runShredder(context, ref);
      }),
      _MenuRow(icon: Icons.settings_outlined, label: 'Paramètres', onTap: () {
        Navigator.pop(ctx);
        showSettingsDialog(context);
      }),
      const SizedBox(height: 6),
    ]);
  });
}

Future<void> showTabListPopover(BuildContext context, WidgetRef ref) {
  return showPopover<void>(context, width: 340, alignment: Alignment.topLeft, margin: const EdgeInsets.fromLTRB(300, 40, 8, 8), builder: (ctx) {
    return Consumer(builder: (ctx, ref, _) {
      final st = ref.watch(browserProvider);
      final nb = ref.read(browserProvider.notifier);
      return ListView(shrinkWrap: true, children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 6), child: Text('Tous les onglets', style: TextStyle(fontWeight: FontWeight.w700))),
        for (final t in st.tabs)
          ListTile(
            dense: true,
            selected: t.id == st.activeId,
            leading: t.showHome ? const Icon(Icons.home_outlined, size: 20) : FaviconView(url: t.url, size: 20),
            title: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: t.showHome ? null : Text(displayUrl(t.url), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(icon: const Icon(Icons.close_rounded, size: 18), onPressed: () => nb.closeTab(t.id)),
            onTap: () {
              nb.selectTab(t.id);
              Navigator.pop(ctx);
            },
          ),
      ]);
    });
  });
}

Future<void> showBookmarkFolderPopover(BuildContext context, WidgetRef ref, BookmarkItem folder, Offset anchor) {
  return showPopover<void>(context, width: 300, alignment: Alignment.topLeft, margin: EdgeInsets.fromLTRB(anchor.dx.clamp(0, 2000), 112, 8, 8), builder: (ctx) {
    return Consumer(builder: (ctx, ref, _) {
      final items = ref.watch(bookmarksProvider(folder.id));
      return items.when(
        loading: () => const Padding(padding: EdgeInsets.all(20), child: LinearProgressIndicator()),
        error: (e, _) => Text('$e'),
        data: (list) => list.isEmpty
            ? const Padding(padding: EdgeInsets.all(16), child: Text('Dossier vide'))
            : ListView(shrinkWrap: true, children: [
                for (final b in list)
                  ListTile(
                    dense: true,
                    leading: b.isFolder ? const Icon(Icons.folder_rounded, color: Colors.amber) : FaviconView(url: b.url, size: 18),
                    title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: b.isFolder
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            ref.read(browserProvider.notifier).navigate(b.url);
                          },
                  ),
              ]),
      );
    });
  });
}
