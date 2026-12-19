import 'dart:ui' show ImageFilter;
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

/// Panneau mobile translucide, arrondi et défilant inspiré de Samsung Internet.
Future<void> showMenuPanel(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black38,
    builder: (_) => const _MenuPanel(),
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
    final cs = Theme.of(context).colorScheme;
    final items = s.menuItems.where(kActions.containsKey).toList();
    final panelColor = secret
        ? PyramidColors.secretSurface.withOpacity(0.90)
        : (dark ? const Color(0xD91B2028) : const Color(0xDDF8F8FA));

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(30),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              decoration: BoxDecoration(
                color: panelColor,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: Colors.white.withOpacity(dark ? 0.18 : 0.66)),
                boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 28, offset: Offset(0, 10))],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (tab != null && !tab.showHome)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Row(children: [
                      FaviconView(url: tab.url, size: 36),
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
                          Navigator.of(context).pop();
                          MobileActions.run(context, ref, 'share');
                        },
                      ),
                    ]),
                  ),
                Divider(height: 1, color: cs.onSurface.withOpacity(0.12)),
                const SizedBox(height: 8),
                Flexible(
                  fit: FlexFit.loose,
                  child: ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    children: [
                      for (final id in items)
                        _MenuRow(def: kActions[id]!),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Personnaliser'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ToolbarEditorPage()));
                    },
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends ConsumerWidget {
  final ActionDef def;
  const _MenuRow({required this.def});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = MobileActions.isEnabled(ref, def.id);
    final active = MobileActions.isActive(ref, def.id);
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1 : 0.42,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: active ? cs.primary.withOpacity(0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            dense: true,
            minLeadingWidth: 34,
            leading: Icon(def.icon, size: 22, color: active ? cs.primary : cs.onSurface),
            title: Text(def.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            onTap: enabled
                ? () async {
                    Navigator.of(context).pop();
                    await MobileActions.run(context, ref, def.id);
                  }
                : null,
          ),
        ),
      ),
    );
  }
}
