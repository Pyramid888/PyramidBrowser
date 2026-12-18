import 'package:flutter/material.dart' hide Text;
import '../../services/i18n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../shared/actions.dart';

/// Édition de la barre d'outils du bas (appui long pour déplacer) et des éléments du menu.
class ToolbarEditorPage extends ConsumerStatefulWidget {
  final bool desktop;
  const ToolbarEditorPage({super.key, this.desktop = false});
  @override
  ConsumerState<ToolbarEditorPage> createState() => _ToolbarEditorPageState();
}

class _ToolbarEditorPageState extends ConsumerState<ToolbarEditorPage> with SingleTickerProviderStateMixin {
  late List<String> _toolbar;
  late List<String> _menu;
  late final TabController _tabs;
  int get _maxToolbar => widget.desktop ? 12 : 6;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _toolbar = widget.desktop ? s.list('desktopToolbar', kDefaultToolbarDesktop) : List<String>.from(s.toolbarButtons);
    _menu = widget.desktop ? s.list('desktopMenu', kDefaultMenuDesktop) : List<String>.from(s.menuItems);
    _toolbar = _toolbar.where(kActions.containsKey).toList();
    _menu = _menu.where(kActions.containsKey).toList();
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _reset() {
    const d = BrowserSettings();
    setState(() {
      _toolbar = widget.desktop ? List<String>.from(kDefaultToolbarDesktop) : List<String>.from(d.toolbarButtons);
      _menu = widget.desktop ? List<String>.from(kDefaultMenuDesktop) : List<String>.from(d.menuItems);
    });
  }

  void _done() {
    if (widget.desktop) {
      ref.read(settingsProvider.notifier).update((x) => x.with_('desktopToolbar', _toolbar).with_('desktopMenu', _menu));
    } else {
      ref.read(settingsProvider.notifier).update((x) => x.copyWith(toolbarButtons: _toolbar, menuItems: _menu));
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (widget.desktop) {
      return SizedBox(width: 640, height: 620, child: Scaffold(appBar: _bar(), body: TabBarView(controller: _tabs, children: [_toolbarTab(cs), _menuTab()])));
    }
    return Scaffold(
      appBar: _bar(),
      body: TabBarView(controller: _tabs, children: [_toolbarTab(cs), _menuTab()]),
    );
  }

  AppBar _bar() => AppBar(
        leading: TextButton(onPressed: _reset, child: const Text('Réinitialiser')),
        leadingWidth: 130,
        actions: [TextButton(onPressed: _done, child: const Text('Terminé'))],
        bottom: TabBar(controller: _tabs, tabs: [Tab(text: tr("Barre d'outils")), Tab(text: tr('Menu'))]),
      );

  Widget _toolbarTab(ColorScheme cs) {
    final available = kActions.keys.where((k) => !_toolbar.contains(k)).toList();
    return Column(children: [
      const Padding(padding: EdgeInsets.all(16), child: Text('Maintenez et glissez pour déplacer les boutons (6 maximum).')),
      Container(
        height: 70,
        margin: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
        child: ReorderableListView(
          scrollDirection: Axis.horizontal,
          buildDefaultDragHandles: true,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          onReorder: (a, b) {
            setState(() {
              if (b > a) b--;
              final it = _toolbar.removeAt(a);
              _toolbar.insert(b, it);
            });
          },
          children: [
            for (final id in _toolbar)
              Container(
                key: ValueKey('tb-$id'),
                width: 56,
                alignment: Alignment.center,
                child: Stack(clipBehavior: Clip.none, children: [
                  Icon(kActions[id]?.icon ?? Icons.help_outline, size: 26),
                  if (id != 'menu' && id != 'tabs')
                    Positioned(
                      left: -10,
                      top: -10,
                      child: GestureDetector(
                        onTap: () => setState(() => _toolbar.remove(id)),
                        child: const CircleAvatar(radius: 9, backgroundColor: Colors.redAccent, child: Icon(Icons.remove, size: 13, color: Colors.white)),
                      ),
                    ),
                ]),
              ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(24)),
          child: Column(children: [
            Text('Boutons disponibles', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Expanded(
              child: GridView.count(
                crossAxisCount: 4,
                childAspectRatio: 0.95,
                children: [
                  for (final id in available)
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _toolbar.length >= _maxToolbar ? null : () => setState(() => _toolbar.add(id)),
                      child: Opacity(
                        opacity: _toolbar.length >= _maxToolbar ? 0.4 : 1,
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(kActions[id]!.icon),
                          const SizedBox(height: 4),
                          Text(kActions[id]!.label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 16),
    ]);
  }

  Widget _menuTab() {
    final all = [..._menu, ...kActions.keys.where((k) => !_menu.contains(k) && k != 'menu' && k != 'back' && k != 'forward')];
    return ReorderableListView.builder(
      itemCount: all.length,
      onReorder: (a, b) {
        setState(() {
          if (b > a) b--;
          final it = all.removeAt(a);
          all.insert(b, it);
          final enabled = _menu.toSet();
          _menu = all.where(enabled.contains).toList();
        });
      },
      itemBuilder: (_, i) {
        final id = all[i];
        final def = kActions[id]!;
        return CheckboxListTile(
          key: ValueKey('mn-$id'),
          secondary: Icon(def.icon),
          title: Text(def.label),
          value: _menu.contains(id),
          onChanged: (v) => setState(() {
            if (v == true) {
              _menu = all.where((e) => _menu.contains(e) || e == id).toList();
            } else {
              _menu.remove(id);
            }
          }),
        );
      },
    );
  }
}
