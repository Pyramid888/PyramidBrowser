import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils.dart';
import '../../services/i18n.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../shared/common.dart';
import 'mobile_actions.dart';
import 'toolbar_editor.dart';

/// Menu contextuel mobile en panneau inférieur, avec grille d'actions personnalisable.
Future<void> showMenuPanel(BuildContext context, WidgetRef ref) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Fermer le menu'),
    barrierColor: Colors.black.withOpacity(0.34),
    transitionDuration: const Duration(milliseconds: 230),
    pageBuilder: (routeContext, animation, secondaryAnimation) =>
        _MenuPanel(parentContext: context, parentRef: ref),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 0.12), end: Offset.zero).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _MenuPanel extends ConsumerWidget {
  final BuildContext parentContext;
  final WidgetRef parentRef;
  const _MenuPanel({required this.parentContext, required this.parentRef});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final state = ref.watch(browserProvider);
    final tab = state.active;
    final secret = state.secretView;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final items = settings.menuItems.where(kActions.containsKey).toList();
    final screen = MediaQuery.sizeOf(context);
    final width = (screen.width * 0.96).clamp(280.0, 540.0).toDouble();
    final height = (screen.height * 0.72).clamp(340.0, 690.0).toDouble();
    final panelColor = secret
        ? const Color(0xFF161A22)
        : dark
            ? const Color(0xFF20232B)
            : const Color(0xFFF8F8FB);

    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 24, 8, 8),
          child: SizedBox(
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: panelColor.withOpacity(0.97),
                    border: Border.all(
                      color: dark ? Colors.white.withOpacity(0.11) : const Color(0xFFE2E2E8),
                    ),
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: const [
                      BoxShadow(color: Color(0x42000000), blurRadius: 30, offset: Offset(0, 10)),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                    child: Column(
                      children: [
                        Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: colors.onSurfaceVariant.withOpacity(0.42),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tab != null && !tab.showHome ? tab.displayTitle : tr('StrasseBrowser'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(
                                      tab != null && !tab.showHome ? displayUrl(tab.url) : tr('Outils et navigation'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (tab != null && !tab.showHome)
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 20,
                                tooltip: tr('Partager'),
                                icon: const Icon(Icons.share_outlined),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  MobileActions.run(parentContext, parentRef, 'share');
                                },
                              ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              iconSize: 20,
                              tooltip: tr('Fermer le menu'),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Divider(height: 1, color: colors.onSurface.withOpacity(0.12)),
                        const SizedBox(height: 8),
                        Expanded(
                          child: GridView.builder(
                            padding: const EdgeInsets.only(bottom: 6),
                            itemCount: items.length,
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: screen.width < 340 ? 3 : 4,
                              crossAxisSpacing: 4,
                              mainAxisSpacing: 4,
                              childAspectRatio: 1.10,
                            ),
                            itemBuilder: (context, index) {
                              final id = items[index];
                              return _MenuRow(
                                def: kActions[id]!,
                                actionContext: parentContext,
                                actionRef: parentRef,
                              );
                            },
                          ),
                        ),
                        Divider(height: 1, color: colors.onSurface.withOpacity(0.10)),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            icon: const Icon(Icons.tune_rounded, size: 17),
                            label: Text(tr('Personnaliser')),
                            onPressed: () {
                              Navigator.of(context).pop();
                              Navigator.of(parentContext).push(
                                MaterialPageRoute<void>(builder: (_) => const ToolbarEditorPage()),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends ConsumerWidget {
  final ActionDef def;
  final BuildContext actionContext;
  final WidgetRef actionRef;
  const _MenuRow({required this.def, required this.actionContext, required this.actionRef});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = MobileActions.isEnabled(ref, def.id);
    final active = MobileActions.isActive(ref, def.id);
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: enabled
              ? () async {
                  Navigator.of(context).pop();
                  await MobileActions.run(actionContext, actionRef, def.id);
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 43,
                  height: 43,
                  decoration: BoxDecoration(
                    color: active
                        ? colors.primary.withOpacity(0.15)
                        : (dark ? Colors.white.withOpacity(0.07) : const Color(0xFFEDEDF2)),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  alignment: Alignment.center,
                  child: Icon(def.icon, size: 21, color: active ? colors.primary : colors.onSurface),
                ),
                const SizedBox(height: 5),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Text(
                    tr(def.label),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5, height: 1.12, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
