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

class _ToolbarEditorPageState extends ConsumerState<ToolbarEditorPage>
    with SingleTickerProviderStateMixin {
  late List<String> _toolbar;
  late List<String> _menu;
  late final TabController _tabs;
  int get _maxToolbar => widget.desktop ? 12 : 6;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _toolbar = widget.desktop
        ? settings.list('desktopToolbar', kDefaultToolbarDesktop)
        : List<String>.from(settings.toolbarButtons);
    _menu = widget.desktop
        ? settings.list('desktopMenu', kDefaultMenuDesktop)
        : List<String>.from(settings.menuItems);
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
    const defaults = BrowserSettings();
    setState(() {
      _toolbar = widget.desktop
          ? List<String>.from(kDefaultToolbarDesktop)
          : List<String>.from(defaults.toolbarButtons);
      _menu = widget.desktop
          ? List<String>.from(kDefaultMenuDesktop)
          : List<String>.from(defaults.menuItems);
    });
  }

  void _done() {
    if (widget.desktop) {
      ref.read(settingsProvider.notifier).update(
            (settings) => settings.with_('desktopToolbar', _toolbar).with_('desktopMenu', _menu),
          );
    } else {
      ref.read(settingsProvider.notifier).update(
            (settings) => settings.copyWith(toolbarButtons: _toolbar, menuItems: _menu),
          );
    }
    Navigator.pop(context);
  }

  void _reorderToolbar(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) newIndex--;
      final item = _toolbar.removeAt(oldIndex);
      _toolbar.insert(newIndex, item);
    });
  }

  Future<void> _openMenuEditor() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(tr('Personnaliser le menu')),
            actions: [
              TextButton(
                onPressed: () {
                  setState(() => _menu = List<String>.from(const BrowserSettings().menuItems));
                },
                child: Text(tr('Réinitialiser')),
              ),
            ],
          ),
          body: _menuTab(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (widget.desktop) {
      return SizedBox(
        width: 640,
        height: 620,
        child: Scaffold(
          appBar: _desktopBar(),
          body: TabBarView(
            controller: _tabs,
            children: [_toolbarTab(colors), _menuTab()],
          ),
        ),
      );
    }
    return _mobileEditor(colors);
  }

  AppBar _desktopBar() => AppBar(
        leading: TextButton(onPressed: _reset, child: Text(tr('Réinitialiser'))),
        leadingWidth: 130,
        actions: [TextButton(onPressed: _done, child: Text(tr('Terminé')))],
        bottom: TabBar(
          controller: _tabs,
          tabs: [Tab(text: tr("Barre d'outils")), Tab(text: tr('Menu'))],
        ),
      );

  Widget _mobileEditor(ColorScheme colors) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final available = kActions.keys.where((id) => !_toolbar.contains(id)).toList();
    final pageBackground = dark ? const Color(0xFF17191E) : const Color(0xFFF0F0F3);
    final cardBackground = dark ? const Color(0xFF24262C) : const Color(0xFFFCFCFD);
    final toolbarBackground = dark ? const Color(0xFF30333A) : const Color(0xFFE7E7EB);

    return Scaffold(
      backgroundColor: pageBackground,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _pillButton(tr('Réinitialiser'), _reset, colors),
                  _pillButton(tr('Terminé'), _done, colors),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
              child: Text(
                tr('Maintenez et glissez pour déplacer les boutons'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.onSurface.withOpacity(0.78),
                  fontSize: 13,
                ),
              ),
            ),
            Container(
              height: 50,
              margin: const EdgeInsets.symmetric(horizontal: 20),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: toolbarBackground,
                borderRadius: BorderRadius.circular(16),
              ),
              child: ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: false,
                itemCount: _toolbar.length,
                onReorder: _reorderToolbar,
                itemBuilder: (context, index) {
                  final id = _toolbar[index];
                  final def = kActions[id]!;
                  final canRemove = id != 'menu' && id != 'tabs';
                  return SizedBox(
                    key: ValueKey('mobile-toolbar-$id'),
                    width: 42,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Center(
                          child: ReorderableDelayedDragStartListener(
                            index: index,
                            child: Icon(def.icon, size: 23, color: colors.onSurface),
                          ),
                        ),
                        if (canRemove)
                          Positioned(
                            left: -1,
                            top: 1,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() => _toolbar.remove(id)),
                              child: Container(
                                width: 17,
                                height: 17,
                                decoration: BoxDecoration(
                                  color: dark ? const Color(0xFF9B424B) : const Color(0xFFFFF1F1),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: dark ? const Color(0xFFFFA0A8) : const Color(0xFFE8A0A5),
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.remove_rounded,
                                  size: 13,
                                  color: dark ? Colors.white : const Color(0xFFB63F48),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(9, 0, 9, 0),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                decoration: BoxDecoration(
                  color: cardBackground,
                  borderRadius: BorderRadius.circular(25),
                  border: Border.all(color: colors.outlineVariant.withOpacity(0.25)),
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 8),
                      child: Text(
                        tr('Boutons disponibles'),
                        style: TextStyle(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.only(top: 2, bottom: 8),
                        itemCount: available.length,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          childAspectRatio: 0.88,
                          crossAxisSpacing: 4,
                          mainAxisSpacing: 2,
                        ),
                        itemBuilder: (context, index) {
                          final id = available[index];
                          final def = kActions[id]!;
                          final canAdd = _toolbar.length < _maxToolbar;
                          return InkWell(
                            borderRadius: BorderRadius.circular(13),
                            onTap: canAdd ? () => setState(() => _toolbar.add(id)) : null,
                            child: Opacity(
                              opacity: canAdd ? 1 : 0.38,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(def.icon, size: 21, color: colors.onSurface),
                                  const SizedBox(height: 4),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 2),
                                    child: Text(
                                      tr(def.label),
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        height: 1.1,
                                        color: colors.onSurface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 3, 12, 3),
              child: TextButton.icon(
                onPressed: _openMenuEditor,
                icon: const Icon(Icons.tune_rounded, size: 17),
                label: Text(tr('Personnaliser les éléments du menu')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pillButton(String label, VoidCallback onPressed, ColorScheme colors) {
    return Material(
      color: colors.surfaceContainerHighest.withOpacity(0.92),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbarTab(ColorScheme colors) {
    final available = kActions.keys.where((id) => !_toolbar.contains(id)).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(tr('Maintenez et glissez pour déplacer les boutons (12 maximum).')),
        ),
        Container(
          height: 70,
          margin: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
          ),
          child: ReorderableListView(
            scrollDirection: Axis.horizontal,
            buildDefaultDragHandles: true,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            onReorder: _reorderToolbar,
            children: [
              for (final id in _toolbar)
                Container(
                  key: ValueKey('desktop-toolbar-$id'),
                  width: 56,
                  alignment: Alignment.center,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(kActions[id]?.icon ?? Icons.help_outline, size: 26),
                      if (id != 'menu' && id != 'tabs')
                        Positioned(
                          left: -10,
                          top: -10,
                          child: GestureDetector(
                            onTap: () => setState(() => _toolbar.remove(id)),
                            child: const CircleAvatar(
                              radius: 9,
                              backgroundColor: Colors.redAccent,
                              child: Icon(Icons.remove, size: 13, color: Colors.white),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                Text(tr('Boutons disponibles'), style: Theme.of(context).textTheme.titleSmall),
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
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(kActions[id]!.icon),
                                const SizedBox(height: 4),
                                Text(
                                  tr(kActions[id]!.label),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _menuTab() {
    final all = [
      ..._menu,
      ...kActions.keys.where(
        (id) => !_menu.contains(id) && id != 'menu' && id != 'back' && id != 'forward',
      ),
    ];
    return ReorderableListView.builder(
      itemCount: all.length,
      onReorder: (oldIndex, newIndex) {
        setState(() {
          if (newIndex > oldIndex) newIndex--;
          final item = all.removeAt(oldIndex);
          all.insert(newIndex, item);
          final enabled = _menu.toSet();
          _menu = all.where(enabled.contains).toList();
        });
      },
      itemBuilder: (context, index) {
        final id = all[index];
        final def = kActions[id]!;
        return CheckboxListTile(
          key: ValueKey('menu-$id'),
          secondary: Icon(def.icon),
          title: Text(tr(def.label)),
          value: _menu.contains(id),
          onChanged: (enabled) => setState(() {
            if (enabled == true) {
              _menu = all.where((item) => _menu.contains(item) || item == id).toList();
            } else {
              _menu.remove(id);
            }
          }),
        );
      },
    );
  }
}
