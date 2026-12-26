import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Text, Actions;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../data/models.dart';
import '../../services/i18n.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../mobile/toolbar_editor.dart';
import '../shared/actions.dart';
import '../shared/vault_access.dart';
import '../shared/banners.dart';
import '../shared/common.dart';
import '../shared/home_view.dart';
import '../shared/panels.dart';
import '../shared/settings_view.dart';
import '../shared/shortcuts.dart';
import '../shared/feature_panels.dart';
import 'desktop_popovers.dart';

final overlayOpenProvider = StateProvider<bool>((ref) => false);

/// Masque la fenêtre Gecko incrustée sous les surcouches Flutter (menus, boîtes de dialogue).
/// La vue native est une fenêtre Win32 : elle passerait sinon au-dessus des widgets Flutter.
class NativeOverlayObserver extends NavigatorObserver {
  final WidgetRef ref;
  int _count = 0;
  NativeOverlayObserver(this.ref);

  void _changed(Route<dynamic> r, int delta) {
    if (r is! PopupRoute) return;
    _count += delta;
    if (_count < 0) _count = 0;
    unawaited(_sync());
  }

  Future<void> _sync() async {
    final open = _count > 0;
    if (open == ref.read(overlayOpenProvider)) return;
    if (open) {
      final st = ref.read(browserProvider);
      final id = st.activeId;
      if (id != null && st.active != null && !st.active!.showHome) {
        await ref.read(browserProvider.notifier).captureThumbnail(id);
      }
    }
    ref.read(overlayOpenProvider.notifier).state = open;
    await ref.read(engineProvider).setViewVisible(!open);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed(route, 1);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed(route, -1);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed(route, -1);
}

class DesktopShell extends ConsumerStatefulWidget {
  const DesktopShell({super.key});
  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends ConsumerState<DesktopShell> {
  String? _panel; // null | tabs | history | bookmarks | notes | collections
  String? _toast;
  Timer? _toastTimer;
  final GlobalKey<_AwesomeBarState> _bar = GlobalKey<_AwesomeBarState>();

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
  }

  void _openPanel(String p) {
    final s = ref.read(settingsProvider);
    if (!s.showSidebar) ref.read(settingsProvider.notifier).update((x) => x.copyWith(showSidebar: true));
    setState(() => _panel = _panel == p ? null : p);
  }

  void _toggleSidebar() {
    final s = ref.read(settingsProvider);
    ref.read(settingsProvider.notifier).update((x) => x.copyWith(showSidebar: !x.showSidebar));
    if (s.showSidebar) setState(() => _panel = null);
  }

  Future<void> _runAction(String id) async {
    final nb = ref.read(browserProvider.notifier);
    switch (id) {
      case 'sidebar':
        _toggleSidebar();
      case 'verticalTabs':
        ref.read(settingsProvider.notifier).put('verticalTabs', !ref.read(settingsProvider).b('verticalTabs', false));
      case 'secret':
        if (await ensureVaultAccess(context, ref)) {
          await nb.setSecretView(true);
        }
      case 'textSize':
        await nb.changeZoom(0.1);
      case 'bookmarks':
        _openPanel('bookmarks');
      case 'history':
        _openPanel('history');
      case 'notes':
        _openPanel('notes');
      case 'collections':
        _openPanel('collections');
      case 'downloads':
        final secure = ref.read(browserProvider).secretView;
        if (secure && !await ensureVaultAccess(context, ref)) return;
        await showDownloadsPopover(context, ref, secure: secure);
      case 'extensions':
        if (ref.read(browserProvider).secretView) {
          toast(ref, 'Les extensions sont désactivées dans StrasseVault.');
          return;
        }
        await showExtensionsPopover(context, ref);
      case 'profiles':
        await showProfilePopover(context, ref);
      case 'shield':
        await showShieldPopover(context);
      case 'menu':
        await showMainMenu(context, ref, onAction: _runAction);
      default:
        await Actions.run(context, ref, id);
    }
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(BrowserState st) {
    final nb = ref.read(browserProvider.notifier);
    final tab = st.active;
    final custom = ref.read(settingsProvider).x['shortcuts'];
    final cm = custom is Map ? Map<String, dynamic>.from(custom) : <String, dynamic>{};
    final actions = <String, VoidCallback>{
      'newTab': () => nb.openTab(),
      'privateTab': () => _runAction('secret'),
      'closeTab': () {
        if (tab != null) nb.closeTab(tab.id);
      },
      'reopenTab': nb.reopenClosedTab,
      'focusUrl': () => _bar.currentState?.focusAndSelect(),
      'reload': nb.reloadOrStop,
      'back': nb.goBack,
      'forward': nb.goForward,
      'find': () => _runAction('find'),
      'history': () => _openPanel('history'),
      'bookmarks': () => _openPanel('bookmarks'),
      'downloads': () => _runAction('downloads'),
      'bookmarkPage': () => _runAction('addBookmark'),
      'nextTab': () {
        final tabs = st.tabs;
        if (tabs.length < 2 || tab == null) return;
        nb.selectTab(tabs[(tabs.indexWhere((t) => t.id == tab.id) + 1) % tabs.length].id);
      },
      'zoomIn': () => nb.changeZoom(0.1),
      'zoomOut': () => nb.changeZoom(-0.1),
      'zoomReset': nb.resetZoom,
      'reader': () => _runAction('reader'),
      'devtools': () => _runAction('devtools'),
      'shredder': () => runShredder(context, ref),
      'pin': () => _runAction('pin'),
      'sidebar': _toggleSidebar,
    };
    final out = <ShortcutActivator, VoidCallback>{};
    for (final d in kShortcuts) {
      final act = parseCombo(shortcutFor(cm, d));
      final cb = actions[d.id];
      if (act != null && cb != null) out[act] = cb;
    }
    out[const SingleActivator(LogicalKeyboardKey.escape)] = () {
      if (ref.read(findProvider).open) nb.closeFind();
    };
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(browserProvider);
    final s = ref.watch(settingsProvider);
    final find = ref.watch(findProvider);
    final overlay = ref.watch(overlayOpenProvider);
    final tab = st.active;
    final cs = Theme.of(context).colorScheme;
    final vertical = s.b('verticalTabs', false);
    final compact = s.b('desktopCompactMode', false);
    final appMode = tab?.appMode ?? false;

    ref.listen<String?>(toastProvider, (prev, next) {
      if (next == null || next.isEmpty) return;
      _toastTimer?.cancel();
      setState(() => _toast = next);
      _toastTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _toast = null);
      });
      Future<void>.microtask(() => ref.read(toastProvider.notifier).state = null);
    });

    return CallbackShortcuts(
      bindings: _shortcuts(st),
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Stack(children: [
            Column(children: [
              if (appMode)
                _AppBarDesktop(tab: tab!)
              else ...[
                _TabStrip(
                  vertical: vertical,
                  compact: compact,
                  onTabList: () => showTabListPopover(context, ref),
                ),
                _NavBar(barKey: _bar, onAction: _runAction, compact: compact),
              ],
              const PageBannerView(),
              if (!appMode && s.showBookmarksBar) const _BookmarksBar(),
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (!appMode && s.showSidebar) _SidebarRail(current: _panel, onSelect: _openPanel),
                  if (!appMode && s.showSidebar && _panel != null) ...[
                    SizedBox(width: 310, child: _SidebarPanel(panel: _panel!, onClose: () => setState(() => _panel = null))),
                    VerticalDivider(width: 1, color: cs.outlineVariant),
                  ],
                  if (!appMode && vertical) ...[const _VerticalTabs(), VerticalDivider(width: 1, color: cs.outlineVariant)],
                  Expanded(
                    child: Column(children: [
                      Expanded(child: _content(tab, overlay)),
                      if (find.open) const FindBar(),
                    ]),
                  ),
                ]),
              ),
            ]),
            if (_toast != null)
              Positioned(
                top: 90,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Material(
                      elevation: 6,
                      color: cs.inverseSurface,
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10), child: Text(_toast!, style: TextStyle(color: cs.onInverseSurface))),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _content(TabState? tab, bool overlay) {
    if (tab == null) return const HomeView(desktop: true);
    final state = ref.watch(browserProvider);
    final partner = tab.splitWith == null ? null : state.tabById(tab.splitWith);

    if (partner != null && !tab.showHome && !partner.showHome && !tab.sleeping && !partner.sleeping) {
      return Row(
        children: [
          Expanded(child: _tabContent(tab, overlay)),
          VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant),
          Expanded(child: _tabContent(partner, overlay)),
        ],
      );
    }
    return _tabContent(tab, overlay);
  }

  Widget _tabContent(TabState tab, bool overlay) {
    if (tab.showHome) {
      return HomeView(desktop: true, key: ValueKey('home-${tab.id}'));
    }
    if (tab.sleeping) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.bedtime_rounded, size: 52),
          const SizedBox(height: 10),
          const Text('Onglet en veille'),
          TextButton(
            onPressed: () => ref.read(browserProvider.notifier).selectTab(tab.id),
            child: const Text('Réactiver'),
          ),
        ]),
      );
    }
    if (overlay) {
      return Container(
        color: Theme.of(context).colorScheme.surface,
        child: tab.thumbnail == null
            ? null
            : Image.memory(tab.thumbnail!, fit: BoxFit.cover, alignment: Alignment.topLeft, gaplessPlayback: true),
      );
    }
    return KeyedSubtree(
      key: ValueKey('webview2-viewport-${tab.id}'),
      child: ref.read(engineProvider).buildView(tab.id),
    );
  }
}

// ======================================================================= barre d'onglets
class _TabStrip extends ConsumerWidget {
  final bool vertical;
  final bool compact;
  final VoidCallback onTabList;
  const _TabStrip({required this.vertical, required this.compact, required this.onTabList});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(browserProvider);
    final nb = ref.read(browserProvider.notifier);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? StrasseColors.stripDark : StrasseColors.stripLight;
    return Container(
      height: compact ? 40 : 48,
      color: bg,
      padding: EdgeInsets.only(left: compact ? 7 : 10, top: compact ? 3 : 7, right: 4),
      child: Row(children: [
        if (!vertical)
          Flexible(
            child: LayoutBuilder(builder: (ctx, c) {
              final items = <Widget>[];
              String? lastGroup;
              var normalCount = 0;
              var fixed = 44.0;
              final entries = <Object>[];
              for (final t in st.tabs) {
                final g = st.groupOf(t);
                if (g != null && g.id != lastGroup) {
                  entries.add(g);
                  fixed += 74;
                }
                lastGroup = g?.id;
                if (g != null && g.collapsed) continue;
                entries.add(t);
                if (t.pinned) {
                  fixed += 40;
                } else {
                  normalCount++;
                }
              }
              final w = normalCount == 0 ? 200.0 : ((c.maxWidth - fixed) / normalCount).clamp(70.0, 240.0);
              for (final e in entries) {
                if (e is TabGroup) {
                  items.add(_GroupChip(group: e));
                } else if (e is TabState) {
                  items.add(_TabItem(
                    tab: e,
                    width: e.pinned ? 38 : w,
                    selected: e.id == st.activeId,
                    group: st.groupOf(e),
                    compact: compact,
                  ));
                }
              }
              items.add(_StripButton(icon: Icons.add_rounded, tooltip: 'Nouvel onglet (Ctrl+T)', onTap: () => nb.openTab()));
              return Row(mainAxisSize: MainAxisSize.min, children: items);
            }),
          )
        else
          _StripButton(icon: Icons.add_rounded, tooltip: 'Nouvel onglet (Ctrl+T)', onTap: () => nb.openTab()),
        _StripButton(icon: Icons.keyboard_arrow_down_rounded, tooltip: 'Lister tous les onglets', onTap: onTabList),
        Expanded(
          child: DragToMoveArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTap: () async => (await windowManager.isMaximized()) ? windowManager.unmaximize() : windowManager.maximize(),
              child: SizedBox(height: compact ? 40 : 48),
            ),
          ),
        ),
        const _WindowButtons(),
      ]),
    );
  }
}

class _StripButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _StripButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4, left: 2, right: 2),
        child: IconButton(tooltip: tooltip, iconSize: 18, splashRadius: 16, visualDensity: VisualDensity.compact, icon: Icon(icon), onPressed: onTap),
      );
}

class _GroupChip extends ConsumerWidget {
  final TabGroup group;
  const _GroupChip({required this.group});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nb = ref.read(browserProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(right: 3, bottom: 4),
      child: GestureDetector(
        onTap: () => nb.updateGroup(group.id, collapsed: !group.collapsed),
        onSecondaryTapDown: (d) async {
          final r = await showMenu<String>(
            context: context,
            position: RelativeRect.fromLTRB(d.globalPosition.dx, d.globalPosition.dy, d.globalPosition.dx + 1, d.globalPosition.dy + 1),
            items: [
              PopupMenuItem(value: 'ren', child: Text('Renommer')),
              PopupMenuItem(value: 'col', child: Text('Changer la couleur')),
              PopupMenuItem(value: 'ung', child: Text('Dissocier')),
              PopupMenuItem(value: 'cls', child: Text('Fermer le groupe')),
            ],
          );
          if (r == 'ren' && context.mounted) {
            final n = await promptText(context, 'Nom du groupe', initial: group.name);
            if (n != null && n.trim().isNotEmpty) nb.updateGroup(group.id, name: n.trim());
          } else if (r == 'col') {
            nb.updateGroup(group.id, color: kGroupColors[(kGroupColors.indexOf(group.color) + 1) % kGroupColors.length]);
          } else if (r == 'ung') {
            nb.ungroup(group.id);
          } else if (r == 'cls') {
            nb.closeGroup(group.id);
          }
        },
        child: Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Color(group.color), borderRadius: BorderRadius.circular(12)),
          child: Text(group.collapsed ? '${group.name} ›' : group.name, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

class _TabItem extends ConsumerStatefulWidget {
  final TabState tab;
  final double width;
  final bool selected;
  final bool compact;
  final TabGroup? group;
  const _TabItem({
    required this.tab,
    required this.width,
    required this.selected,
    required this.compact,
    this.group,
  });
  @override
  ConsumerState<_TabItem> createState() => _TabItemState();
}

class _TabItemState extends ConsumerState<_TabItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tab;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final sel = widget.selected;
    final color = sel
        ? (dark ? StrasseColors.desktopTabDark : StrasseColors.desktopTabLight)
        : (_hover ? (dark ? Colors.white.withOpacity(0.055) : Colors.black.withOpacity(0.045)) : Colors.transparent);
    final nb = ref.read(browserProvider.notifier);
    final accent = t.isSecret ? StrasseColors.secretAccent : (widget.group != null ? Color(widget.group!.color) : (sel ? cs.primary : null));
    final tile = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        onPointerDown: (e) {
          if (e.buttons == kMiddleMouseButton && !t.pinned) nb.closeTab(t.id);
        },
        child: GestureDetector(
          onTap: () => nb.selectTab(t.id),
          onSecondaryTapDown: (d) => showTabMenu(context, ref, t, position: d.globalPosition),
          child: Container(
            width: widget.width,
            height: widget.compact ? 30 : 35,
            margin: EdgeInsets.symmetric(horizontal: 2, vertical: widget.compact ? 1 : 0),
            padding: EdgeInsets.only(left: t.pinned ? 0 : 11, right: 5),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: accent != null
                    ? accent.withOpacity(sel ? 0.70 : 0.38)
                    : (sel ? cs.outlineVariant.withOpacity(0.72) : Colors.transparent),
                width: sel ? 1.0 : 0.7,
              ),
              boxShadow: sel
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(dark ? 0.16 : 0.055),
                        blurRadius: 5,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: t.pinned
                ? Center(child: t.showHome ? const Icon(Icons.home_outlined, size: 16) : FaviconView(url: t.url, size: 16))
                : Row(children: [
                    t.isLoading && !t.showHome
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : (t.showHome ? Icon(t.isSecret ? Icons.visibility_off_rounded : Icons.home_outlined, size: 16) : FaviconView(url: t.url, size: 16)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: sel ? FontWeight.w600 : FontWeight.w400, fontStyle: t.sleeping ? FontStyle.italic : FontStyle.normal))),
                    if (t.muted || t.audible || t.sleeping || t.containerId != null) TabBadges(tab: t, size: 13),
                    if (widget.width > 100 && (sel || _hover))
                      SizedBox(width: 24, height: 24, child: IconButton(padding: EdgeInsets.zero, iconSize: 14, splashRadius: 12, icon: const Icon(Icons.close_rounded), onPressed: () => nb.closeTab(t.id))),
                  ]),
          ),
        ),
      ),
    );
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => d.data != t.id,
      onAcceptWithDetails: (d) => nb.moveTabBefore(d.data, t.id),
      builder: (ctx, cand, rej) => Draggable<String>(
        data: t.id,
        feedback: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(8),
          child: Container(width: 160, height: 32, padding: const EdgeInsets.symmetric(horizontal: 10), alignment: Alignment.centerLeft, child: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: tile),
        child: Container(decoration: cand.isNotEmpty ? BoxDecoration(border: Border(left: BorderSide(color: cs.primary, width: 2))) : null, child: tile),
      ),
    );
  }
}

/// Onglets verticaux : colonne latérale lisible même avec beaucoup d'onglets.
class _VerticalTabs extends ConsumerWidget {
  const _VerticalTabs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(browserProvider);
    final nb = ref.read(browserProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rows = <Widget>[];
    String? last;
    for (final t in st.tabs) {
      final g = st.groupOf(t);
      if (g != null && g.id != last) {
        rows.add(InkWell(
          onTap: () => nb.updateGroup(g.id, collapsed: !g.collapsed),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 2),
            child: Row(children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: Color(g.color), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(child: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
              Icon(g.collapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded, size: 18),
            ]),
          ),
        ));
      }
      last = g?.id;
      if (g != null && g.collapsed) continue;
      final sel = t.id == st.activeId;
      rows.add(DragTarget<String>(
        onWillAcceptWithDetails: (d) => d.data != t.id,
        onAcceptWithDetails: (d) => nb.moveTabBefore(d.data, t.id),
        builder: (ctx, cand, rej) => Draggable<String>(
          data: t.id,
          feedback: Material(elevation: 6, child: Container(width: 200, padding: const EdgeInsets.all(10), child: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis))),
          child: GestureDetector(
            onSecondaryTapDown: (d) => showTabMenu(context, ref, t, position: d.globalPosition),
            child: Container(
              margin: EdgeInsets.fromLTRB(g != null ? 14 : 6, 1, 6, 1),
              decoration: BoxDecoration(
                color: sel ? cs.primary.withOpacity(0.16) : (cand.isNotEmpty ? cs.primary.withOpacity(0.08) : null),
                borderRadius: BorderRadius.circular(8),
                border: g != null ? Border(left: BorderSide(color: Color(g.color), width: 3)) : null,
              ),
              child: ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: t.showHome ? const Icon(Icons.home_outlined, size: 18) : FaviconView(url: t.url, size: 18),
                title: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: sel ? FontWeight.w600 : FontWeight.w400)),
                subtitle: (t.muted || t.audible || t.sleeping || t.pinned || t.containerId != null) ? TabBadges(tab: t, size: 12) : null,
                trailing: IconButton(iconSize: 14, splashRadius: 12, icon: const Icon(Icons.close_rounded), onPressed: () => nb.closeTab(t.id)),
                onTap: () => nb.selectTab(t.id),
              ),
            ),
          ),
        ),
      ));
    }
    return Container(
      width: 250,
      color: dark ? StrasseColors.toolbarDark : StrasseColors.toolbarLight,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 6, 0),
          child: Row(children: [
            Expanded(child: Text('Onglets', style: Theme.of(context).textTheme.titleSmall)),
            IconButton(icon: const Icon(Icons.add_rounded, size: 20), tooltip: 'Nouvel onglet', onPressed: () => nb.openTab()),
          ]),
        ),
        Expanded(child: ListView(children: rows)),
      ]),
    );
  }
}

class _AppBarDesktop extends ConsumerWidget {
  final TabState tab;
  const _AppBarDesktop({required this.tab});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nb = ref.read(browserProvider.notifier);
    return Container(
      height: 42,
      color: dark ? StrasseColors.stripDark : StrasseColors.stripLight,
      child: Row(children: [
        const SizedBox(width: 12),
        FaviconView(url: tab.url, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: DragToMoveArea(child: Align(alignment: Alignment.centerLeft, child: Text(tab.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)))),
        ),
        IconButton(iconSize: 18, icon: const Icon(Icons.refresh_rounded), onPressed: nb.reloadOrStop),
        const _WindowButtons(),
      ]),
    );
  }
}

class _WindowButtons extends StatefulWidget {
  const _WindowButtons();
  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> with WindowListener {
  bool _max = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((v) {
      if (mounted) setState(() => _max = v);
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _max = true);
  @override
  void onWindowUnmaximize() => setState(() => _max = false);

  @override
  Widget build(BuildContext context) => Row(children: [
        _WinBtn(icon: Icons.remove_rounded, onTap: windowManager.minimize),
        _WinBtn(icon: _max ? Icons.filter_none_rounded : Icons.crop_square_rounded, small: _max, onTap: () => _max ? windowManager.unmaximize() : windowManager.maximize()),
        _WinBtn(icon: Icons.close_rounded, danger: true, onTap: windowManager.close),
      ]);
}

class _WinBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  final bool small;
  const _WinBtn({required this.icon, required this.onTap, this.danger = false, this.small = false});
  @override
  State<_WinBtn> createState() => _WinBtnState();
}

class _WinBtnState extends State<_WinBtn> {
  bool _h = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _h = true),
        onExit: (_) => setState(() => _h = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 46,
            height: 42,
            alignment: Alignment.center,
            color: _h ? (widget.danger ? Colors.red : Colors.black12) : Colors.transparent,
            child: Icon(widget.icon, size: widget.small ? 14 : 17, color: _h && widget.danger ? Colors.white : null),
          ),
        ),
      );
}

// ======================================================================= barre de navigation + AwesomeBar
class _NavBar extends ConsumerWidget {
  final GlobalKey<_AwesomeBarState> barKey;
  final Future<void> Function(String) onAction;
  final bool compact;
  const _NavBar({required this.barKey, required this.onAction, required this.compact});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(browserProvider);
    final s = ref.watch(settingsProvider);
    final nb = ref.read(browserProvider.notifier);
    final tab = st.active;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final exts = ref.watch(extensionsProvider).valueOrNull ?? const <ExtensionInfo>[];
    final pinned = st.secretView ? const <ExtensionInfo>[] : exts.where((e) => e.enabled && e.kind != ExtensionKind.builtin).take(4).toList();
    final dls = ref.watch(downloadsProvider);
    final dlActive = dls.any((d) => d.isActive);
    final prog = ref.read(downloadsProvider.notifier).globalProgress;
    final ids = s.list('desktopToolbar', kDefaultToolbarDesktop).where(kActions.containsKey).toList();
    final cs = Theme.of(context).colorScheme;
    final page = tab != null && !tab.showHome;

    Widget nav(String id) {
      final def = kActions[id]!;
      VoidCallback? f = () => onAction(id);
      var icon = def.icon;
      var tip = tr(def.label);
      switch (id) {
        case 'back':
          icon = Icons.arrow_back_rounded;
          tip = tr('Précédent (Alt+←)');
          f = page ? nb.goBack : null;
        case 'forward':
          icon = Icons.arrow_forward_rounded;
          tip = tr('Suivant (Alt+→)');
          f = nb.canGoForward ? nb.goForward : null;
        case 'reload':
          icon = tab != null && tab.isLoading ? Icons.close_rounded : Icons.refresh_rounded;
          tip = tab != null && tab.isLoading ? tr('Arrêter') : tr('Actualiser (Ctrl+R)');
          f = page ? nb.reloadOrStop : null;
        case 'home':
          icon = Icons.home_outlined;
          f = nb.goHome;
        case 'extensions':
          icon = Icons.extension_outlined;
          if (st.secretView) f = null;
        case 'profiles':
          icon = Icons.account_circle_outlined;
        case 'shield':
          final isolationEnabled = st.secretView || s.b('isolationMode', false);
          icon = isolationEnabled ? Icons.security_rounded : Icons.shield_outlined;
          tip = st.secretView
              ? tr('Mode Isolement obligatoire dans StrasseVault')
              : isolationEnabled
                  ? tr('Désactiver le Mode Isolement')
                  : tr('Activer le Mode Isolement');
          f = () {
            if (st.secretView) {
              toast(ref, 'Le Mode Isolement reste actif dans StrasseVault.');
            } else {
              ref.read(settingsProvider.notifier).put('isolationMode', !isolationEnabled);
              toast(
                ref,
                isolationEnabled
                    ? 'Mode Isolement désactivé. Les options moteur WebView2 seront réinitialisées au prochain démarrage.'
                    : 'Mode Isolement activé. Les protections de page sont immédiates ; les options moteur WebView2 seront complètes au prochain démarrage.',
              );
            }
          };
        case 'menu':
          icon = Icons.menu_rounded;
          tip = tr('Ouvrir le menu');
        default:
          if (!MobileLikeEnabled.enabled(ref, id)) f = null;
      }
      final active = MobileLikeEnabled.active(ref, id);
      final highlighted = (id == 'shield' && (st.secretView || s.b('isolationMode', false))) || active;
      final btn = IconButton(
        tooltip: tip,
        iconSize: compact ? 18 : 20,
        splashRadius: 18,
        icon: Icon(icon, color: highlighted ? cs.primary : null),
        style: IconButton.styleFrom(
          shape: const CircleBorder(),
          backgroundColor: highlighted ? cs.primary.withOpacity(0.13) : null,
          minimumSize: Size(compact ? 32 : 36, compact ? 32 : 36),
        ),
        onPressed: f,
      );
      if (id == 'shield') {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: () => onAction('shield'),
          child: btn,
        );
      }
      if (id == 'downloads') {
        return Stack(alignment: Alignment.center, children: [
          if (dlActive) SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 2.5, value: prog > 0 ? prog : null)),
          btn,
        ]);
      }
      return btn;
    }

    final left = ids.where((i) => ['back', 'forward', 'reload', 'home'].contains(i)).toList();
    final right = ids.where((i) => !left.contains(i)).toList();
    return Container(
      height: compact ? 42 : 50,
      color: dark ? StrasseColors.toolbarDark : StrasseColors.toolbarLight,
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 8),
      child: Row(children: [
        for (final i in left) nav(i),
        SizedBox(width: compact ? 2 : 5),
        Expanded(child: _AwesomeBar(key: barKey, compact: compact)),
        const SizedBox(width: 6),
        for (final e in pinned)
          Tooltip(
            message: e.name,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => openExtensionPopup(context, ref, e.id, e.name),
              child: Padding(
                padding: const EdgeInsets.all(7),
                child: e.icon != null
                    ? Image.memory(e.icon!, width: 20, height: 20, errorBuilder: (_, __, ___) => const Icon(Icons.extension_rounded, size: 20))
                    : const Icon(Icons.extension_rounded, size: 20),
              ),
            ),
          ),
        for (final i in right) nav(i),
        IconButton(
          tooltip: tr('Personnaliser la barre d\'outils'),
          iconSize: 16,
          splashRadius: 14,
          icon: const Icon(Icons.tune_rounded),
          onPressed: () => showPanel(context, tr('Personnaliser'), const ToolbarEditorPage(desktop: true), width: 660, height: 660),
        ),
      ]),
    );
  }
}

/// États actif / disponible partagés avec l'interface mobile (même registre d'actions).
class MobileLikeEnabled {
  static bool active(WidgetRef ref, String id) {
    final st = ref.watch(browserProvider);
    final s = ref.watch(settingsProvider);
    final t = st.active;
    return switch (id) {
      'sidebar' => s.showSidebar,
      'shield' => st.secretView || s.b('isolationMode', false),
      'verticalTabs' => s.b('verticalTabs', false),
      'dark' => (t?.darkMode ?? false) || s.forceDark,
      'desktop' => t?.desktopMode ?? false,
      'pin' => t?.pinned ?? false,
      'mute' => t?.muted ?? false,
      'translate' => t?.translated ?? false,
      'split' => t?.splitWith != null,
      _ => false,
    };
  }

  static bool enabled(WidgetRef ref, String id) {
    final t = ref.watch(browserProvider).active;
    final page = t != null && !t.showHome;
    const needsPage = {'find', 'desktop', 'dark', 'share', 'addBookmark', 'reader', 'tts', 'hide', 'translate', 'pdf', 'print', 'devtools', 'pip', 'videoSpeed',
        'addCollection', 'savePassword', 'fill', 'installApp', 'visualSearch'};
    return !needsPage.contains(id) || page;
  }
}

class _AwesomeBar extends ConsumerStatefulWidget {
  final bool compact;
  const _AwesomeBar({super.key, required this.compact});
  @override
  ConsumerState<_AwesomeBar> createState() => _AwesomeBarState();
}

class _AwesomeBarState extends ConsumerState<_AwesomeBar> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final LayerLink _link = LayerLink();
  OverlayEntry? _entry;
  List<Suggestion> _sugg = const [];
  Timer? _debounce;
  int _highlight = -1;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _removeEntry();
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void focusAndSelect() {
    _focus.requestFocus();
    _ctrl.selection = TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
  }

  String _shownUrl() {
    final t = ref.read(browserProvider).active;
    return (t == null || t.showHome) ? '' : t.url;
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _ctrl.selection = TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
    } else {
      Future<void>.delayed(const Duration(milliseconds: 180), () {
        if (!mounted || _focus.hasFocus) return;
        _closeDropdown();
        _ctrl.text = _shownUrl();
      });
    }
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), () async {
      final secret = ref.read(browserProvider).secretView;
      final res = await SuggestionService.query(ref, v, includeRemote: !secret);
      if (!mounted || !_focus.hasFocus) return;
      _sugg = res;
      _highlight = -1;
      if (res.isEmpty) {
        _closeDropdown();
      } else {
        await _openDropdown();
        _entry?.markNeedsBuild();
      }
    });
  }

  Future<void> _openDropdown() async {
    if (_entry != null) return;
    final st = ref.read(browserProvider);
    final id = st.activeId;
    if (id != null && st.active != null && !st.active!.showHome) {
      await ref.read(browserProvider.notifier).captureThumbnail(id);
    }
    if (!mounted || !_focus.hasFocus) return;
    ref.read(overlayOpenProvider.notifier).state = true;
    await ref.read(engineProvider).setViewVisible(false);
    final box = context.findRenderObject() as RenderBox;
    _entry = OverlayEntry(builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Positioned(
        width: box.size.width,
        child: CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          offset: Offset(0, box.size.height + 4),
          child: Material(
            elevation: 10,
            borderRadius: BorderRadius.circular(12),
            color: cs.surface,
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: _sugg.length,
                itemBuilder: (_, i) {
                  final s = _sugg[i];
                  return Container(
                    color: i == _highlight ? cs.primary.withOpacity(0.12) : null,
                    child: SuggestionTile(s: s, onTap: () => _go(s.kind == SuggestionKind.search ? s.text : (s.url ?? s.text))),
                  );
                },
              ),
            ),
          ),
        ),
      );
    });
    if (mounted) Overlay.of(context).insert(_entry!);
  }

  void _removeEntry() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void _closeDropdown() {
    if (_entry == null) return;
    _removeEntry();
    ref.read(overlayOpenProvider.notifier).state = false;
    ref.read(engineProvider).setViewVisible(true);
  }

  Future<void> _go(String input) async {
    _closeDropdown();
    _focus.unfocus();
    await ref.read(browserProvider.notifier).navigate(input);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(browserProvider);
    final tab = st.active;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final blocked = tab?.blockedCount ?? 0;
    final home = tab == null || tab.showHome;
    final secure = !home && tab.url.startsWith('https://');
    final bookmarked = ref.watch(isBookmarkedProvider(home ? '' : tab.url)).valueOrNull ?? false;

    ref.listen<String>(browserProvider.select((s) => '${s.active?.id}|${s.active?.showHome}|${s.active?.url}'), (_, __) {
      if (!_focus.hasFocus) _ctrl.text = _shownUrl();
    });

    return CompositedTransformTarget(
      link: _link,
      child: Container(
        height: widget.compact ? 32 : 40,
        decoration: BoxDecoration(
          color: dark ? StrasseColors.desktopFieldDark : StrasseColors.desktopFieldLight,
          borderRadius: BorderRadius.circular(21),
          border: Border.all(
            color: _focus.hasFocus ? cs.primary : cs.outlineVariant.withOpacity(0.55),
            width: _focus.hasFocus ? 1.5 : 0.8,
          ),
        ),
        child: Row(children: [
          const SizedBox(width: 4),
          Tooltip(
            message: 'Protection renforcée contre le pistage',
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => showShieldPopover(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(children: [
                  Icon(Icons.shield_rounded, size: 17, color: cs.primary),
                  if (blocked > 0) Padding(padding: const EdgeInsets.only(left: 4), child: Text('$blocked', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: cs.primary))),
                ]),
              ),
            ),
          ),
          if (!home) Icon(secure ? Icons.lock_rounded : Icons.lock_open_rounded, size: 15, color: secure ? cs.onSurfaceVariant : Colors.orange),
          const SizedBox(width: 6),
          Expanded(
            child: Focus(
              onKeyEvent: (node, e) {
                if (e is KeyDownEvent && _entry != null) {
                  if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                    setState(() => _highlight = (_highlight + 1) % _sugg.length);
                    _entry?.markNeedsBuild();
                    return KeyEventResult.handled;
                  }
                  if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                    setState(() => _highlight = (_highlight - 1) < 0 ? _sugg.length - 1 : _highlight - 1);
                    _entry?.markNeedsBuild();
                    return KeyEventResult.handled;
                  }
                  if (e.logicalKey == LogicalKeyboardKey.escape) {
                    _closeDropdown();
                    _focus.unfocus();
                    return KeyEventResult.handled;
                  }
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                style: const TextStyle(fontSize: 13.5),
                autocorrect: false,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  hintText: 'Rechercher ou saisir une adresse',
                  contentPadding: EdgeInsets.symmetric(vertical: widget.compact ? 6 : 9),
                ),
                onChanged: _onChanged,
                onSubmitted: (v) {
                  if (_highlight >= 0 && _highlight < _sugg.length) {
                    final s = _sugg[_highlight];
                    _go(s.kind == SuggestionKind.search ? s.text : (s.url ?? s.text));
                  } else {
                    _go(v);
                  }
                },
              ),
            ),
          ),
          IconButton(
            tooltip: bookmarked ? 'Modifier le marque-page' : 'Ajouter aux marque-pages (Ctrl+D)',
            iconSize: 19,
            splashRadius: 16,
            visualDensity: VisualDensity.compact,
            icon: Icon(bookmarked ? Icons.star_rounded : Icons.star_border_rounded, color: bookmarked ? Colors.amber : null),
            onPressed: home
                ? null
                : () async {
                    final added = await ref.read(bookmarkRepoProvider).toggle(tab.title, tab.url);
                    ref.invalidate(isBookmarkedProvider);
                    ref.invalidate(bookmarksProvider);
                    ref.invalidate(allBookmarksProvider);
                    toast(ref, added ? 'Marque-page ajouté' : 'Marque-page supprimé');
                  },
          ),
        ]),
      ),
    );
  }
}

// ======================================================================= barre de favoris
class _BookmarksBar extends ConsumerWidget {
  const _BookmarksBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(bookmarksProvider(null));
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 32,
      color: dark ? StrasseColors.toolbarDark : StrasseColors.toolbarLight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: items.when(
        loading: () => const SizedBox.shrink(),
        error: (_, __) => const SizedBox.shrink(),
        data: (list) => list.isEmpty
            ? const Align(alignment: Alignment.centerLeft, child: Text('Les marque-pages ajoutés apparaîtront ici.', style: TextStyle(fontSize: 12)))
            : ListView(scrollDirection: Axis.horizontal, children: [
                for (final b in list)
                  Builder(builder: (ctx) {
                    return InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () {
                        if (b.isFolder) {
                          final pos = (ctx.findRenderObject() as RenderBox).localToGlobal(Offset.zero);
                          showBookmarkFolderPopover(context, ref, b, pos);
                        } else {
                          ref.read(browserProvider.notifier).navigate(b.url);
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(children: [
                          b.isFolder ? const Icon(Icons.folder_rounded, size: 16, color: Colors.amber) : FaviconView(url: b.url, size: 15),
                          const SizedBox(width: 6),
                          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160), child: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                        ]),
                      ),
                    );
                  }),
              ]),
      ),
    );
  }
}

// ======================================================================= panneau latéral
class _SidebarRail extends ConsumerWidget {
  final String? current;
  final void Function(String) onSelect;
  const _SidebarRail({required this.current, required this.onSelect});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget btn(String id, IconData icon, String tip) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: IconButton(
            tooltip: tip,
            icon: Icon(icon, size: 20),
            style: IconButton.styleFrom(backgroundColor: current == id ? cs.primary.withOpacity(0.18) : null),
            onPressed: () => onSelect(id),
          ),
        );
    return Container(
      width: 46,
      color: dark ? StrasseColors.toolbarDark : StrasseColors.toolbarLight,
      child: Column(children: [
        const SizedBox(height: 6),
        btn('tabs', Icons.tab_rounded, 'Onglets'),
        btn('history', Icons.history_rounded, 'Historique (Ctrl+H)'),
        btn('bookmarks', Icons.star_outline_rounded, 'Marque-pages (Ctrl+B)'),
        btn('collections', Icons.collections_bookmark_outlined, 'Collections'),
        btn('notes', Icons.sticky_note_2_outlined, 'Notes rapides'),
        const Spacer(),
        IconButton(tooltip: 'Paramètres', icon: const Icon(Icons.settings_outlined, size: 20), onPressed: () => showSettingsDialog(context)),
        const SizedBox(height: 6),
      ]),
    );
  }
}

class _SidebarPanel extends ConsumerWidget {
  final String panel;
  final VoidCallback onClose;
  const _SidebarPanel({required this.panel, required this.onClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nb = ref.read(browserProvider.notifier);
    final st = ref.watch(browserProvider);
    final title = switch (panel) { 'history' => 'Historique', 'bookmarks' => 'Marque-pages', 'notes' => 'Notes rapides', 'collections' => 'Collections', _ => 'Onglets' };
    Widget body;
    switch (panel) {
      case 'history':
        body = HistoryPanel(onOpen: nb.navigate);
      case 'bookmarks':
        body = BookmarksPanel(onOpen: nb.navigate);
      case 'notes':
        body = const NotesPanel();
      case 'collections':
        body = CollectionsPanel(onOpen: nb.navigate);
      default:
        body = ListView(children: [
          for (final t in st.tabs)
            ListTile(
              dense: true,
              selected: t.id == st.activeId,
              leading: t.showHome ? const Icon(Icons.home_outlined, size: 20) : FaviconView(url: t.url, size: 20),
              title: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(icon: const Icon(Icons.close_rounded, size: 16), onPressed: () => nb.closeTab(t.id)),
              onTap: () => nb.selectTab(t.id),
            ),
        ]);
    }
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 6, 0),
          child: Row(children: [
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            IconButton(icon: const Icon(Icons.close_rounded, size: 18), onPressed: onClose),
          ]),
        ),
        Expanded(child: body),
      ]),
    );
  }
}
