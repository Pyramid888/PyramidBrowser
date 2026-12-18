import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../shared/common.dart';
import '../shared/actions.dart';
import 'mobile_actions.dart';
import 'toolbar_editor.dart';
import '../../services/i18n.dart';

/// Panneau flottant arrondi, grille 4 colonnes, personnalisable.
Future<void> showMenuPanel(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black38,
    builder: (ctx) => const _MenuPanel(),
  );
}

class _MenuPanel extends ConsumerWidget {
  const _MenuPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final tab = ref.watch(browserProvider).active;
    final secret = ref.watch(browserProvider).secretView;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = secret ? PyramidColors.secretSurface : (dark ? const Color(0xFF1E1E22) : Colors.white);
    final cs = Theme.of(context).colorScheme;
    final items = s.menuItems.where(kActions.containsKey).toList();
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(30)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (tab != null && !tab.showHome)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Row(children: [
                FaviconView(url: tab.url, size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tab.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(displayUrl(tab.url), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  ]),
                ),
                IconButton(
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () {
                    Navigator.pop(context);
                    MobileActions.run(context, ref, 'share');
                  },
                ),
              ]),
            ),
          const Divider(height: 1),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.52),
            child: GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              childAspectRatio: 0.88,
              children: [
                for (final id in items) _MenuCell(def: kActions[id]!),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Personnaliser'),
              onPressed: () {
                Navigator.pop(context);
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ToolbarEditorPage()));
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _MenuCell extends ConsumerWidget {
  final ActionDef def;
  const _MenuCell({required this.def});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = MobileActions.isEnabled(ref, def.id);
    final active = MobileActions.isActive(ref, def.id);
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: enabled
          ? () async {
              Navigator.pop(context);
              await MobileActions.run(context, ref, def.id);
            }
          : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.35,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: active ? cs.primary.withOpacity(0.18) : Colors.transparent, shape: BoxShape.circle),
            child: Icon(def.icon, size: 26, color: active ? cs.primary : null),
          ),
          const SizedBox(height: 4),
          Text(def.label, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, height: 1.15)),
        ]),
      ),
    );
  }
}
