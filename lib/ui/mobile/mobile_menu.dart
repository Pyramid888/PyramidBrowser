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

/// Menu contextuel mobile flottant, avec fond translucide et arrière-plan flouté.
Future<void> showMenuPanel(BuildContext context, WidgetRef ref) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Fermer le menu'),
    barrierColor: Colors.black.withOpacity(0.24),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (routeContext, animation, secondaryAnimation) => _MenuPanel(parentContext: context, parentRef: ref),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.07, 0),
            end: Offset.zero,
          ).animate(curved),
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
    final width = (MediaQuery.sizeOf(context).width * 0.76).clamp(220.0, 330.0).toDouble();
    final height = (MediaQuery.sizeOf(context).height * 0.78).clamp(260.0, 720.0).toDouble();

    final panelGradient = secret
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xF0241B37), Color(0xED211D2C), Color(0xE94A3444)],
          )
        : dark
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xEF20232A), Color(0xEC252832), Color(0xE94B343B)],
              )
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: [0, 0.66, 1],
                colors: [Color(0xEEF8F8FA), Color(0xEBF8F8FA), Color(0xE9F7E5E3)],
              );

    return SafeArea(
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 42, right: 10, bottom: 8),
          child: SizedBox(
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(29),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: panelGradient,
                    border: Border.all(
                      color: Colors.white.withOpacity(dark ? 0.15 : 0.72),
                    ),
                    borderRadius: BorderRadius.circular(29),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x35000000),
                        blurRadius: 28,
                        offset: Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(13, 12, 13, 8),
                    child: Column(
                      children: [
                        if (tab != null && !tab.showHome)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(2, 0, 0, 10),
                            child: Row(
                              children: [
                                FaviconView(url: tab.url, size: 37),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tab.displayTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        displayUrl(tab.url),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 19,
                                  tooltip: tr('Partager'),
                                  icon: const Icon(Icons.share_outlined),
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    MobileActions.run(parentContext, parentRef, 'share');
                                  },
                                ),
                              ],
                            ),
                          ),
                        if (tab == null || tab.showHome)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 5, 0, 12),
                            child: Row(
                              children: [
                                const Icon(Icons.public_rounded, size: 30),
                                const SizedBox(width: 12),
                                Text(
                                  tr('StrasseBrowser'),
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                        Divider(height: 1, color: colors.onSurface.withOpacity(0.13)),
                        const SizedBox(height: 5),
                        Expanded(
                          child: ListView.builder(
                            padding: EdgeInsets.zero,
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              final id = items[index];
                              final startsSection = const {
                                'desktop',
                                'privacy',
                                'find',
                                'zoom',
                                'close',
                              }.contains(id);
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (startsSection)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 5),
                                      child: Divider(
                                        height: 1,
                                        color: colors.onSurface.withOpacity(0.13),
                                      ),
                                    ),
                                  _MenuRow(def: kActions[id]!, actionContext: parentContext, actionRef: parentRef),
                                ],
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
                                MaterialPageRoute<void>(
                                  builder: (_) => const ToolbarEditorPage(),
                                ),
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

    return Opacity(
      opacity: enabled ? 1 : 0.40,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: active ? colors.primary.withOpacity(0.11) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: ListTile(
            dense: true,
            minTileHeight: 40,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            minLeadingWidth: 27,
            horizontalTitleGap: 12,
            leading: Icon(
              def.icon,
              size: 20,
              color: active ? colors.primary : colors.onSurface,
            ),
            title: Text(
              tr(def.label),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onTap: enabled
                ? () async {
                    Navigator.of(context).pop();
                    await MobileActions.run(actionContext, actionRef, def.id);
                  }
                : null,
          ),
        ),
      ),
    );
  }
}
