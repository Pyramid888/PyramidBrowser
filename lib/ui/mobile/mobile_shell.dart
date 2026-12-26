import 'dart:async';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../data/models.dart';
import '../../engine/browser_engine_controller.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../shared/actions.dart';
import '../shared/common.dart';
import '../shared/feature_panels.dart';
import '../shared/home_view.dart';
import '../shared/banners.dart';
import 'mobile_actions.dart';
import '../../services/i18n.dart';

/// Interface mobile : barre d'adresse et barre d'outils en bas (ergonomie à une main).
class MobileShell extends ConsumerStatefulWidget {
  const MobileShell({super.key});
  @override
  ConsumerState<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends ConsumerState<MobileShell> {
  bool _editing = false;
  bool _barsVisible = true;
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  List<Suggestion> _suggestions = const [];
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startEdit() {
    final t = ref.read(browserProvider).active;
    setState(() {
      _editing = true;
      _suggestions = const [];
      _ctrl.text = (t == null || t.showHome) ? '' : t.url;
      _ctrl.selection = TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _stopEdit() {
    _focus.unfocus();
    setState(() => _editing = false);
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () async {
      final secret = ref.read(browserProvider).secretView;
      final res = await SuggestionService.query(ref, v, includeRemote: !secret);
      if (mounted && _editing) setState(() => _suggestions = res);
    });
  }

  Future<void> _submit(String v) async {
    _stopEdit();
    await ref.read(browserProvider.notifier).navigate(v);
  }

  Future<bool> _onBack() async {
    if (_editing) {
      _stopEdit();
      return true;
    }
    if (ref.read(findProvider).open) {
      await ref.read(browserProvider.notifier).closeFind();
      return true;
    }
    final nb = ref.read(browserProvider.notifier);
    if (nb.canGoBack) {
      await nb.goBack();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(browserProvider);
    final tab = st.active;
    final secret = st.secretView;
    final addressBarAtBottom = ref.watch(settingsProvider).b('mobileAddressBarBottom', true);
    final find = ref.watch(findProvider);
    final fullscreen = ref.watch(fullscreenProvider);
    final appMode = tab?.appMode ?? false;

    ref.listen<ContextMenuRequested?>(contextMenuProvider, (prev, next) {
      if (next != null) {
        ref.read(contextMenuProvider.notifier).state = null;
        _showContextMenu(next);
      }
    });

    final theme = secret ? mobileTheme(Brightness.dark, secret: true) : Theme.of(context);
    return Theme(
      data: theme,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final handled = await _onBack();
          if (!handled) await SystemNavigator.pop();
        },
        child: Scaffold(
          resizeToAvoidBottomInset: true,
          body: SafeArea(
            bottom: false,
            child: Column(children: [
              if (appMode && !fullscreen) _appBar(tab!),
              if (!fullscreen &&
                  !appMode &&
                  !addressBarAtBottom &&
                  (tab == null || !tab.showHome || _editing))
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: _addressBar(tab, secret, theme),
                ),
              Expanded(
                child: NotificationListener<UserScrollNotification>(
                  onNotification: (notification) {
                    if (_editing) return false;
                    if (notification.direction == ScrollDirection.reverse && _barsVisible) {
                      setState(() => _barsVisible = false);
                    } else if (notification.direction == ScrollDirection.forward && !_barsVisible) {
                      setState(() => _barsVisible = true);
                    }
                    return false;
                  },
                  child: Stack(children: [
                    Positioned.fill(child: _content(tab, st)),
                    if (_editing) Positioned.fill(child: _suggestionLayer(theme)),
                  ]),
                ),
              ),
              if (!fullscreen && !_editing)
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: _barsVisible ? const PageBannerView() : const SizedBox.shrink(),
                ),
              if (!fullscreen && find.open && !_editing) const FindBar(),
              if (!fullscreen &&
                  !appMode &&
                  addressBarAtBottom &&
                  (tab == null || !tab.showHome || _editing))
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: _barsVisible ? _addressBar(tab, secret, theme) : const SizedBox.shrink(),
                ),
              if (!fullscreen && !appMode && !_editing)
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: _barsVisible ? _bottomToolbar(secret, theme) : const SizedBox.shrink(),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _mobileTabStrip() {
    final st = ref.watch(browserProvider);
    final tabs = st.visibleTabs;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nb = ref.read(browserProvider.notifier);
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF202329) : const Color(0xFFE9EAED),
        border: Border(bottom: BorderSide(color: dark ? Colors.white12 : Colors.black12)),
      ),
      child: Row(children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(8, 4, 2, 4),
            children: [
              for (final t in tabs)
                Container(
                  constraints: const BoxConstraints(maxWidth: 148, minWidth: 92),
                  margin: const EdgeInsets.only(right: 5),
                  decoration: BoxDecoration(
                    color: t.id == st.activeId ? (dark ? const Color(0xFF3A3D45) : Colors.white) : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    const SizedBox(width: 8),
                    if (t.showHome) const Icon(Icons.home_outlined, size: 14) else FaviconView(url: t.url, size: 14),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => nb.selectTab(t.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                        ),
                      ),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => nb.closeTab(t.id),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                        child: Icon(Icons.close_rounded, size: 13),
                      ),
                    ),
                  ]),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Nouvel onglet',
          visualDensity: VisualDensity.compact,
          iconSize: 19,
          onPressed: () => nb.openTab(secret: st.secretView),
          icon: const Icon(Icons.add_rounded),
        ),
        const SizedBox(width: 3),
      ]),
    );
  }

  Widget _pane(TabState tab) {
    if (tab.showHome) return HomeView(desktop: false, onSearch: _startEdit, key: ValueKey('home-${tab.id}-${tab.isSecret}'));
    if (tab.sleeping) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.bedtime_rounded, size: 48),
          const SizedBox(height: 8),
          const Text('Onglet en veille'),
          TextButton(onPressed: () => ref.read(browserProvider.notifier).selectTab(tab.id), child: const Text('Réactiver')),
        ]),
      );
    }
    return KeyedSubtree(key: ValueKey('view-${tab.id}'), child: ref.read(engineProvider).buildView(tab.id));
  }

  Widget _content(TabState? tab, BrowserState st) {
    if (tab == null) return const HomeView(desktop: false);
    final partner = st.splitPartner;
    if (partner == null) return _pane(tab);
    final ordered = st.tabs.indexOf(tab) < st.tabs.indexOf(partner) ? [tab, partner] : [partner, tab];
    final cs = Theme.of(context).colorScheme;
    final horizontal = MediaQuery.of(context).size.width > 700;
    final panes = [
      for (final t in ordered)
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) {
              if (t.id != st.activeId) ref.read(browserProvider.notifier).selectTab(t.id);
            },
            child: Container(
              margin: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(border: Border.all(color: t.id == st.activeId ? cs.primary : Colors.transparent, width: 2)),
              child: ClipRect(child: _pane(t)),
            ),
          ),
        ),
    ];
    return horizontal ? Row(children: panes) : Column(children: panes);
  }

  Widget _appBar(TabState tab) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest,
      child: SizedBox(
        height: 44,
        child: Row(children: [
          IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => ref.read(browserProvider.notifier).closeTab(tab.id)),
          FaviconView(url: tab.url, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(tab.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: ref.read(browserProvider.notifier).reloadOrStop),
          IconButton(icon: const Icon(Icons.more_vert_rounded), onPressed: () => MobileActions.run(context, ref, 'menu')),
        ]),
      ),
    );
  }

  Widget _suggestionLayer(ThemeData theme) {
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: ListView(
        reverse: false,
        padding: const EdgeInsets.only(top: 8),
        children: [
          if (_suggestions.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_ctrl.text.isEmpty ? 'Saisissez une adresse ou une recherche' : 'Recherche…', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
            ),
          for (final s in _suggestions)
            SuggestionTile(
              s: s,
              onTap: () => _submit(s.kind == SuggestionKind.search ? s.text : s.url ?? s.text),
              onFill: () {
                _ctrl.text = s.text;
                _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
                _onChanged(s.text);
              },
            ),
        ],
      ),
    );
  }

  Widget _addressBar(TabState? tab, bool secret, ThemeData theme) {
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fill = secret ? StrasseColors.secretSurface : (dark ? const Color(0xFF1E1E22) : Colors.white);
    final blocked = tab?.blockedCount ?? 0;
    final bookmarked = ref.watch(isBookmarkedProvider(tab == null || tab.showHome ? '' : tab.url)).valueOrNull ?? false;
    final nb = ref.read(browserProvider.notifier);
    return Container(
      color: theme.scaffoldBackgroundColor,
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (tab != null && tab.isLoading && !tab.showHome)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: tab.progress > 0 && tab.progress < 1 ? tab.progress : null, minHeight: 2.5)),
          ),
        Container(
          height: 48,
          decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(26), boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, 1))]),
          child: Row(children: [
            const SizedBox(width: 4),
            if (!_editing)
              Builder(builder: (context) {
                final state = ref.watch(browserProvider);
                final isolationEnabled = state.secretView || ref.watch(settingsProvider).b('isolationMode', false);
                final isHttp = tab != null && !tab.showHome && tab.url.startsWith('http://');
                return GestureDetector(
                  onLongPress: () => MobileActions.run(context, ref, 'shield'),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: state.secretView
                        ? 'Mode Isolement obligatoire dans StrasseVault'
                        : isolationEnabled
                            ? 'Désactiver le Mode Isolement'
                            : 'Activer le Mode Isolement',
                    onPressed: () {
                      if (state.secretView) {
                        toast(ref, 'Le Mode Isolement reste actif dans StrasseVault.');
                        return;
                      }
                      ref.read(settingsProvider.notifier).put('isolationMode', !isolationEnabled);
                      toast(ref, isolationEnabled ? 'Mode Isolement désactivé' : 'Mode Isolement activé');
                    },
                    icon: Badge(
                      isLabelVisible: blocked > 0,
                      label: Text('$blocked'),
                      backgroundColor: cs.primary,
                      child: Icon(
                        isolationEnabled
                            ? Icons.security_rounded
                            : isHttp
                                ? Icons.gpp_bad_rounded
                                : Icons.shield_outlined,
                        size: 20,
                        color: isHttp && !isolationEnabled ? Colors.orange : (isolationEnabled ? cs.primary : cs.onSurfaceVariant),
                      ),
                    ),
                  ),
                );
              })
            else
              const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Icon(Icons.search_rounded, size: 20)),
            Expanded(
              child: _editing
                  ? TextField(
                      controller: _ctrl,
                      focusNode: _focus,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      autocorrect: false,
                      enableSuggestions: !secret,
                      decoration: const InputDecoration(border: InputBorder.none, isDense: true, hintText: "Rechercher ou saisir l'adresse"),
                      onChanged: _onChanged,
                      onSubmitted: _submit,
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _startEdit,
                      child: Row(children: [
                        if (tab != null && !tab.showHome) Padding(padding: const EdgeInsets.only(right: 4), child: TabBadges(tab: tab, size: 15)),
                        Expanded(
                          child: Text(
                            tab == null || tab.showHome ? tr("Rechercher ou saisir l'adresse") : displayUrl(tab.url),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15.5, color: tab == null || tab.showHome ? cs.onSurfaceVariant : cs.onSurface),
                          ),
                        ),
                      ]),
                    ),
            ),
            if (_editing)
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => _ctrl.clear())
            else ...[
              IconButton(visualDensity: VisualDensity.compact, icon: Icon(Icons.qr_code_scanner_rounded, size: 21, color: cs.onSurfaceVariant), onPressed: () => MobileActions.run(context, ref, 'qr')),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(bookmarked ? Icons.star_rounded : Icons.star_border_rounded, size: 22, color: bookmarked ? Colors.amber : cs.onSurfaceVariant),
                onPressed: tab == null || tab.showHome ? null : () => MobileActions.run(context, ref, 'addBookmark'),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(tab != null && tab.isLoading ? Icons.close_rounded : Icons.refresh_rounded, size: 22, color: cs.onSurfaceVariant),
                onPressed: tab == null || tab.showHome ? null : nb.reloadOrStop,
              ),
            ],
            const SizedBox(width: 4),
          ]),
        ),
      ]),
    );
  }

  Widget _bottomToolbar(bool secret, ThemeData theme) {
    final settings = ref.watch(settingsProvider);
    final state = ref.watch(browserProvider);
    final ids = settings.toolbarButtons.where(kActions.containsKey).toList();
    final cs = theme.colorScheme;
    final nb = ref.read(browserProvider.notifier);
    final tabs = state.visibleTabs;

    final dark = theme.brightness == Brightness.dark;
    final safeBottom = MediaQuery.of(context).padding.bottom;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (tabs.length < 2 || velocity.abs() < 180) return;
        final current = tabs.indexWhere((tab) => tab.id == state.activeId);
        if (current < 0) return;
        final step = velocity < 0 ? 1 : -1;
        final next = (current + step + tabs.length) % tabs.length;
        nb.selectTab(tabs[next].id);
      },
      child: SizedBox(
        height: 60 + safeBottom,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, safeBottom),
          child: Container(
            width: double.infinity,
            height: 54,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF252832) : Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: dark ? Colors.white.withOpacity(0.10) : const Color(0xFFE1E2E8),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(dark ? 0.24 : 0.10),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              for (final id in ids)
                Expanded(
                  child: GestureDetector(
                    onLongPress: id == 'menu'
                        ? () => MobileActions.run(context, ref, 'settings')
                        : id == 'tabs'
                            ? () => nb.openTab(secret: state.secretView)
                            : null,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      splashRadius: 20,
                      onPressed: MobileActions.isEnabled(ref, id) ? () => MobileActions.run(context, ref, id) : null,
                      icon: id == 'tabs'
                          ? Container(
                              width: 26,
                              height: 26,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: secret ? StrasseColors.secretAccent : cs.onSurface,
                                  width: 2,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${state.visibleTabs.length}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: secret ? StrasseColors.secretAccent : cs.onSurface,
                                ),
                              ),
                            )
                          : Icon(
                              kActions[id]!.icon,
                              size: id == 'back' || id == 'forward' ? 22 : 25,
                              color: MobileActions.isActive(ref, id) ? cs.primary : null,
                            ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  void _showContextMenu(ContextMenuRequested e) {
    final nb = ref.read(browserProvider.notifier);
    final secret = ref.read(browserProvider).secretView;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (e.linkUrl != null) ...[
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('Ouvrir dans un nouvel onglet'),
              onTap: () {
                Navigator.pop(ctx);
                nb.openTab(url: e.linkUrl, secret: secret);
              },
            ),
            if (!secret)
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('Ouvrir en Mode Secret'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final ok = await authenticateForSecret(context, ref);
                  if (ok) {
                    await nb.openTab(url: e.linkUrl, secret: true);
                  }
                },
              ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text("Copier l'adresse du lien"),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: e.linkUrl!));
                toast(ref, 'Lien copié');
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Partager le lien'),
              onTap: () {
                Navigator.pop(ctx);
                Share.share(e.linkUrl!);
              },
            ),
          ],
          if (e.imageUrl != null) ...[
            ListTile(
              leading: const Icon(Icons.image_search_rounded),
              title: const Text('Rechercher cette image'),
              onTap: () {
                Navigator.pop(ctx);
                final eng = ref.read(settingsProvider).str('visualEngine', 'tineye');
                nb.openTab(url: visualSearchUrl(eng, e.imageUrl!), secret: secret);
              },
            ),
            ListTile(
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: const Text('Ajouter à une collection'),
              onTap: () {
                Navigator.pop(ctx);
                addToCollectionFlow(context, ref, 'image', '', e.imageUrl!);
              },
            ),
          ],
          if (e.imageUrl != null)
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text("Enregistrer l'image"),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(downloadsProvider.notifier).enqueue(e.imageUrl!);
                toast(ref, 'Téléchargement démarré');
              },
            ),
        ]),
      ),
    );
  }
}
