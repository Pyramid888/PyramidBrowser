import 'package:flutter/material.dart' hide Text, Actions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models.dart';
import '../../services/i18n.dart';
import '../../services/translator.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import 'actions.dart';

/// Bandeau contextuel : proposition de traduction, remplissage des identifiants, progression.
class PageBannerView extends ConsumerWidget {
  const PageBannerView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banner = ref.watch(bannerProvider);
    final progress = ref.watch(translateProgressProvider);
    final tab = ref.watch(browserProvider).active;
    final cs = Theme.of(context).colorScheme;
    final nb = ref.read(browserProvider.notifier);
    Widget wrap(List<Widget> children) => Material(
          color: cs.primaryContainer,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: Row(children: children)),
        );
    if (progress != null) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        wrap([const Icon(Icons.translate_rounded, size: 18), const SizedBox(width: 10), const Expanded(child: Text('Traduction en cours…'))]),
        LinearProgressIndicator(value: progress, minHeight: 2),
      ]);
    }
    if (banner != null && tab != null && banner.tabId == tab.id) {
      if (banner.kind == 'translate') {
        final lang = kTranslateLanguages[banner.data] ?? banner.data;
        return wrap([
          const Icon(Icons.translate_rounded, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text('${tr('Page en')} $lang. ${tr('Traduire ?')}', maxLines: 1, overflow: TextOverflow.ellipsis)),
          TextButton(onPressed: () => nb.translateActive(), child: const Text('Traduire')),
          IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close_rounded, size: 18), onPressed: () => ref.read(bannerProvider.notifier).state = null),
        ]);
      }
      if (banner.kind == 'autofill') {
        return wrap([
          const Icon(Icons.key_outlined, size: 18),
          const SizedBox(width: 10),
          const Expanded(child: Text('Des identifiants sont enregistrés pour ce site')),
          TextButton(
            onPressed: () async {
              ref.read(bannerProvider.notifier).state = null;
              await Actions.fill(context, ref, tab);
            },
            child: const Text('Remplir'),
          ),
          IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close_rounded, size: 18), onPressed: () => ref.read(bannerProvider.notifier).state = null),
        ]);
      }
    }
    if (tab != null && tab.translated) {
      return wrap([
        const Icon(Icons.translate_rounded, size: 18),
        const SizedBox(width: 10),
        const Expanded(child: Text('Page traduite')),
        TextButton(onPressed: nb.restoreTranslation, child: const Text('Afficher l\'original')),
      ]);
    }
    return const SizedBox.shrink();
  }
}

/// Petites pastilles d'état d'un onglet : conteneur, son, veille, écran partagé.
class TabBadges extends ConsumerWidget {
  final TabState tab;
  final double size;
  const TabBadges({super.key, required this.tab, this.size = 14});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final children = <Widget>[];
    if (tab.containerId != null) {
      final c = Actions.containers(ref).where((d) => d.id == tab.containerId).firstOrNull;
      children.add(Container(width: size - 3, height: size - 3, decoration: BoxDecoration(color: Color(c?.color ?? 0xFF8A8F98), shape: BoxShape.circle)));
    }
    if (tab.muted) {
      children.add(Icon(Icons.volume_off_rounded, size: size));
    } else if (tab.audible) {
      children.add(Icon(Icons.volume_up_rounded, size: size, color: Theme.of(context).colorScheme.primary));
    }
    if (tab.sleeping) children.add(Icon(Icons.bedtime_outlined, size: size));
    if (tab.splitWith != null) children.add(Icon(Icons.vertical_split_rounded, size: size));
    if (tab.pinned) children.add(Icon(Icons.push_pin_rounded, size: size));
    if (children.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [for (final c in children) Padding(padding: const EdgeInsets.only(right: 3), child: c)]);
  }
}
