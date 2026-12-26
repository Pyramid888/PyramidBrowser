import 'dart:io';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/utils.dart';
import '../../data/models.dart';
import '../../services/i18n.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import 'common.dart';
import 'feature_panels.dart';
import 'panels.dart';
import 'settings_view.dart';
import 'vault_access.dart';

class ActionDef {
  final String id;
  final String label;
  final IconData icon;
  const ActionDef(this.id, this.label, this.icon);
}

const Map<String, ActionDef> kActions = {
  'back': ActionDef('back', 'Précédent', Icons.arrow_back_ios_new_rounded),
  'forward': ActionDef('forward', 'Suivant', Icons.arrow_forward_ios_rounded),
  'reload': ActionDef('reload', 'Actualiser', Icons.refresh_rounded),
  'home': ActionDef('home', 'Accueil', Icons.home_outlined),
  'tabs': ActionDef('tabs', 'Onglets', Icons.crop_square_rounded),
  'menu': ActionDef('menu', 'Menu', Icons.menu_rounded),
  'newTab': ActionDef('newTab', 'Nouvel onglet', Icons.add_rounded),
  'secret': ActionDef('secret', 'Mode Secret', Icons.visibility_off_outlined),
  'reopen': ActionDef('reopen', 'Rouvrir un onglet', Icons.restore_page_outlined),
  'newContainer': ActionDef('newContainer', 'Onglet conteneur', Icons.layers_outlined),
  'bookmarks': ActionDef('bookmarks', 'Favoris', Icons.star_outline_rounded),
  'secretBookmarks': ActionDef('secretBookmarks', 'Favoris secrets', Icons.bookmark_rounded),
  'history': ActionDef('history', 'Historique', Icons.history_rounded),
  'downloads': ActionDef('downloads', 'Téléchargements', Icons.download_rounded),
  'extensions': ActionDef('extensions', 'Extensions', Icons.extension_outlined),
  'find': ActionDef('find', 'Rechercher', Icons.manage_search_rounded),
  'desktop': ActionDef('desktop', 'Site pour ordinateur', Icons.desktop_windows_outlined),
  'dark': ActionDef('dark', 'Mode sombre web', Icons.dark_mode_outlined),
  'textSize': ActionDef('textSize', 'Taille du texte', Icons.format_size_rounded),
  'share': ActionDef('share', 'Partager', Icons.share_outlined),
  'settings': ActionDef('settings', 'Paramètres', Icons.settings_outlined),
  'shield': ActionDef('shield', 'Protection', Icons.shield_outlined),
  'shredder': ActionDef('shredder', 'Broyeur', Icons.local_fire_department_outlined),
  'addBookmark': ActionDef('addBookmark', 'Ajouter aux favoris', Icons.star_border_rounded),
  'qr': ActionDef('qr', 'Lecteur QR', Icons.qr_code_scanner_rounded),
  'reader': ActionDef('reader', 'Mode Lecteur', Icons.chrome_reader_mode_outlined),
  'tts': ActionDef('tts', 'Lecture à voix haute', Icons.record_voice_over_outlined),
  'hide': ActionDef('hide', 'Masquer un élément', Icons.hide_source_rounded),
  'translate': ActionDef('translate', 'Traduire la page', Icons.translate_rounded),
  'pdf': ActionDef('pdf', 'Enregistrer en PDF', Icons.picture_as_pdf_outlined),
  'print': ActionDef('print', 'Imprimer', Icons.print_outlined),
  'devtools': ActionDef('devtools', 'Outils développeur', Icons.code_rounded),
  'pip': ActionDef('pip', 'Image dans l\'image', Icons.picture_in_picture_alt_outlined),
  'videoSpeed': ActionDef('videoSpeed', 'Vitesse vidéo', Icons.speed_rounded),
  'mute': ActionDef('mute', 'Couper le son', Icons.volume_off_outlined),
  'pin': ActionDef('pin', 'Épingler l\'onglet', Icons.push_pin_outlined),
  'split': ActionDef('split', 'Écran partagé', Icons.vertical_split_outlined),
  'group': ActionDef('group', 'Groupe d\'onglets', Icons.workspaces_outline),
  'collections': ActionDef('collections', 'Collections', Icons.collections_bookmark_outlined),
  'addCollection': ActionDef('addCollection', 'Ajouter à une collection', Icons.bookmark_add_outlined),
  'passwords': ActionDef('passwords', 'Mots de passe', Icons.key_outlined),
  'savePassword': ActionDef('savePassword', 'Enregistrer l\'identifiant', Icons.save_alt_rounded),
  'fill': ActionDef('fill', 'Remplir automatiquement', Icons.auto_fix_high_outlined),
  'autofill': ActionDef('autofill', 'Adresses et cartes', Icons.contact_mail_outlined),
  'notes': ActionDef('notes', 'Notes rapides', Icons.sticky_note_2_outlined),
  'drop': ActionDef('drop', 'Envoyer à un appareil', Icons.send_to_mobile_outlined),
  'sync': ActionDef('sync', 'Synchronisation', Icons.sync_rounded),
  'profiles': ActionDef('profiles', 'Profils', Icons.account_circle_outlined),
  'permissions': ActionDef('permissions', 'Autorisations du site', Icons.privacy_tip_outlined),
  'installApp': ActionDef('installApp', 'Installer comme application', Icons.install_mobile_outlined),
  'webApps': ActionDef('webApps', 'Applications web', Icons.apps_rounded),
  'visualSearch': ActionDef('visualSearch', 'Rechercher la sélection', Icons.image_search_rounded),
  'sidebar': ActionDef('sidebar', 'Panneau latéral', Icons.view_sidebar_outlined),
  'verticalTabs': ActionDef('verticalTabs', 'Onglets verticaux', Icons.view_column_outlined),
};

const List<String> kDefaultMenuMobile = [
  'newTab', 'secret', 'bookmarks', 'secretBookmarks', 'history', 'downloads', 'extensions', 'find', 'desktop', 'dark', 'textSize', 'share', 'settings',
  'reader', 'translate', 'tts', 'hide', 'pdf', 'print', 'split', 'pin', 'mute', 'pip', 'videoSpeed', 'devtools', 'collections',
  'addCollection', 'passwords', 'savePassword', 'fill', 'autofill', 'notes', 'drop', 'sync', 'profiles', 'permissions', 'installApp',
  'webApps', 'newContainer', 'reopen', 'visualSearch', 'shield', 'shredder',
];

const List<String> kDefaultMenuDesktop = [
  'newTab', 'secret', 'newContainer', 'reopen', 'bookmarks', 'secretBookmarks', 'history', 'downloads', 'extensions', 'find', 'reader', 'translate', 'tts',
  'hide', 'dark', 'pdf', 'print', 'sidebar', 'verticalTabs', 'split', 'pin', 'mute', 'pip', 'videoSpeed', 'devtools', 'collections',
  'addCollection', 'passwords', 'savePassword', 'fill', 'autofill', 'notes', 'drop', 'sync', 'profiles', 'permissions', 'installApp',
  'webApps', 'visualSearch', 'shield', 'shredder', 'settings',
];

const List<String> kDefaultToolbarDesktop = ['back', 'forward', 'reload', 'home', 'reader', 'translate', 'extensions', 'downloads', 'profiles', 'menu'];

const Map<String, String> kVisualSearchEngines = {
  'tineye': 'TinEye',
  'yandex': 'Yandex Images',
  'bing': 'Bing Visual Search',
  'google': 'Google Lens',
};

String visualSearchUrl(String engine, String imageUrl) {
  final u = Uri.encodeComponent(imageUrl);
  return switch (engine) {
    'yandex' => 'https://yandex.com/images/search?rpt=imageview&url=$u',
    'bing' => 'https://www.bing.com/images/search?view=detailv2&iss=sbi&q=imgurl:$u',
    'google' => 'https://lens.google.com/uploadbyurl?url=$u',
    _ => 'https://tineye.com/search?url=$u',
  };
}

/// Affiche un contenu : page plein écran sur mobile, boîte de dialogue sur bureau.
Future<void> showPanel(BuildContext context, String title, Widget child, {double width = 580, double height = 680}) {
  if (isDesktopPlatform) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: height),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
              child: Row(children: [
                Expanded(child: Text(title, style: Theme.of(ctx).textTheme.titleLarge)),
                IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx)),
              ]),
            ),
            Expanded(child: child),
          ]),
        ),
      ),
    );
  }
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: child)));
}

void _closeAllPanels(BuildContext context) {
  if (isDesktopPlatform) {
    Navigator.of(context).pop();
  } else {
    Navigator.of(context).popUntil((r) => r.isFirst);
  }
}

class Actions {
  static List<ContainerDef> containers(WidgetRef ref) {
    final extra = ref.read(settingsProvider).list('containers', const []);
    return [
      ...kDefaultContainers,
      for (final e in extra)
        if (e.contains(':')) ContainerDef('c-${e.split(':').first}', e.split(':').first, kGroupColors[e.hashCode.abs() % kGroupColors.length]),
    ];
  }

  static Future<void> run(BuildContext context, WidgetRef ref, String id) async {
    final nb = ref.read(browserProvider.notifier);
    final st = ref.read(browserProvider);
    final tab = st.active;
    final tools = ref.read(pageToolsProvider);
    final engine = ref.read(engineProvider);
    final hasPage = tab != null && !tab!.showHome && tab!.url.startsWith('http');
    void need() => toast(ref, 'Ouvrez d\'abord une page web');

    switch (id) {
      case 'back':
        await nb.goBack();
      case 'forward':
        await nb.goForward();
      case 'reload':
        await nb.reloadOrStop();
      case 'home':
        nb.goHome();
      case 'newTab':
        await nb.openTab(secret: st.secretView);
      case 'reopen':
        if (st.closed.isEmpty) {
          toast(ref, 'Aucun onglet fermé récemment');
        } else {
          await nb.reopenClosedTab();
        }
      case 'newContainer':
        final defs = containers(ref);
        final c = await showDialog<ContainerDef>(
          context: context,
          builder: (ctx) => SimpleDialog(title: const Text('Ouvrir dans un conteneur'), children: [
            for (final d in defs)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, d),
                child: Row(children: [CircleAvatar(radius: 7, backgroundColor: Color(d.color)), const SizedBox(width: 12), Text(d.name)]),
              ),
          ]),
        );
        if (c != null) await nb.openTab(containerId: c.id, secret: false);
      case 'bookmarks':
        await showPanel(context, tr('Favoris'), BookmarksPanel(onOpen: (u) {
          nb.navigate(u);
          _closeAllPanels(context);
        }));
      case 'secretBookmarks':
        if (!await ensureVaultAccess(context, ref)) return;
        await showPanel(context, tr('Favoris secrets'), BookmarksPanel(
          secure: true,
          onOpen: (url) {
            nb.navigate(url);
            _closeAllPanels(context);
          },
        ));
      case 'history':
        await showPanel(context, tr('Historique'), HistoryPanel(onOpen: (u) {
          nb.navigate(u);
          _closeAllPanels(context);
        }));
      case 'downloads':
        final secureDownloads = ref.read(browserProvider).secretView;
        if (secureDownloads && !await ensureVaultAccess(context, ref)) return;
        await showPanel(
          context,
          tr('Téléchargements'),
          DownloadsPanel(secure: secureDownloads),
        );
      case 'extensions':
        if (ref.read(browserProvider).secretView) {
          toast(ref, 'Les extensions sont désactivées dans StrasseVault.');
          return;
        }
        await showPanel(context, tr('Extensions'), const ExtensionsPanel());
      case 'settings':
        await showPanel(context, tr('Paramètres'), const SettingsView(), width: 720);
      case 'find':
        if (hasPage) {
          ref.read(findProvider.notifier).state = const FindState(open: true);
        } else {
          need();
        }
      case 'desktop':
        await nb.toggleDesktopMode();
      case 'dark':
        await nb.toggleDarkMode();
      case 'share':
        if (hasPage) {
          await Share.share(tab!.url, subject: tab!.title);
        } else {
          need();
        }
      case 'shield':
        await showPanel(context, tr('Protection'), const ShieldPanel(), width: 420, height: 560);
      case 'shredder':
        await runShredder(context, ref);
      case 'addBookmark':
        if (hasPage) {
          final added = await ref.read(bookmarkRepoProvider).toggle(tab!.title, tab!.url);
          ref.invalidate(isBookmarkedProvider);
          ref.invalidate(allBookmarksProvider);
          ref.invalidate(bookmarksProvider);
          toast(ref, added ? 'Ajouté aux favoris' : 'Retiré des favoris');
        } else {
          need();
        }
      case 'reader':
        if (!hasPage) return need();
        final r = await tools.toggleReader(tab!.id);
        if (r == 'unreadable') toast(ref, 'Cette page ne peut pas être affichée en mode Lecteur');
      case 'tts':
        final tts = ref.read(ttsProvider);
        if (tts.speaking.value) {
          await tts.stop();
        } else if (hasPage) {
          toast(ref, 'Lecture en cours…');
          final text = await tools.articleText(tab!.id);
          if (text.trim().isEmpty) {
            toast(ref, 'Aucun texte à lire');
          } else {
            await tts.speak(text);
          }
        } else {
          need();
        }
      case 'hide':
        if (!hasPage) return need();
        final host = hostOf(tab!.url);
        final sel = await tools.pickElement(tab!.id, tr('Touchez l\'élément à masquer'));
        if (sel != null) {
          await tools.saveHidden(host, [...tools.hiddenFor(host), sel]);
          await tools.applyHidden(tab!.id, host);
          toast(ref, 'Élément masqué');
        }
      case 'translate':
        if (!hasPage) return need();
        if (tab!.translated) {
          await nb.restoreTranslation();
        } else {
          await nb.translateActive();
        }
      case 'pdf':
        if (!hasPage) return need();
        final bytes = await engine.exportPdf(tab!.id);
        if (bytes == null) {
          toast(ref, 'Export PDF indisponible sur cette page');
        } else {
          final name = '${(tab!.title.isEmpty ? hostOf(tab!.url) : tab!.title).replaceAll(RegExp(r'[^\w\- ]'), '_')}.pdf';
          final notifier = tab!.isSecret
              ? ref.read(vaultDownloadsProvider.notifier)
              : ref.read(downloadsProvider.notifier);
          final path = await notifier.saveBytes(name, bytes);
          toast(ref, 'PDF enregistré');
          await OpenFilex.open(path);
        }
      case 'print':
        if (!hasPage) return need();
        final bytes = await engine.exportPdf(tab!.id);
        if (bytes == null) {
          toast(ref, 'Impression indisponible sur cette page');
        } else {
          await Printing.layoutPdf(onLayout: (_) async => bytes, name: tab!.title.isEmpty ? 'Page' : tab!.title);
        }
      case 'devtools':
        if (hasPage) {
          await tools.openDevTools(tab!.id);
        } else {
          need();
        }
      case 'pip':
        if (hasPage) {
          await tools.pip(tab!.id);
        } else {
          need();
        }
      case 'videoSpeed':
        if (!hasPage) return need();
        final r = await showDialog<double>(
          context: context,
          builder: (ctx) => SimpleDialog(title: const Text('Vitesse de lecture'), children: [
            for (final v in [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, v), child: Text('${v}×')),
          ]),
        );
        if (r != null) await tools.setVideoSpeed(tab!.id, r);
      case 'mute':
        if (tab != null) await nb.toggleMute(tab!.id);
      case 'pin':
        if (tab != null) nb.togglePin(tab!.id);
      case 'split':
        if (Platform.isWindows) {
          toast(ref, 'L\'écran partagé n\'est pas disponible avec le moteur Windows');
        } else {
          await nb.toggleSplit();
        }
      case 'group':
        if (tab == null) return;
        final name = await promptText(context, 'Nom du groupe', hint: 'Ex. Recherche');
        if (name == null || name.trim().isEmpty) return;
        nb.createGroup(name.trim(), kGroupColors[st.groups.length % kGroupColors.length], [tab!.id]);
      case 'collections':
        await showPanel(context, tr('Collections'), CollectionsPanel(onOpen: (u) {
          nb.navigate(u);
          _closeAllPanels(context);
        }));
      case 'addCollection':
        if (!hasPage) return need();
        final sel = await tools.selection(tab!.id);
        if (sel.trim().isNotEmpty) {
          await addToCollectionFlow(context, ref, 'text', tab!.title, sel.trim());
        } else {
          await addToCollectionFlow(context, ref, 'link', tab!.title, tab!.url);
        }
      case 'passwords':
        if (!await ensureVaultAccess(context, ref)) return;
        await showPanel(context, tr('Mots de passe'), const PasswordsPanel());
      case 'savePassword':
        if (!hasPage) return need();
        if (!await ensureVaultAccess(context, ref)) return;
        final cred = await tools.readLogin(tab!.id);
        if (cred == null) {
          toast(ref, 'Saisissez d\'abord vos identifiants dans le formulaire');
        } else {
          await ref.read(passwordRepoProvider).save('${cred['url']}', '${cred['username']}', '${cred['password']}');
          ref.invalidate(passwordsProvider);
          toast(ref, 'Identifiant enregistré');
        }
      case 'fill':
        if (!hasPage) return need();
        if (!await ensureVaultAccess(context, ref)) return;
        await fill(context, ref, tab);
      case 'autofill':
        if (!await ensureVaultAccess(context, ref)) return;
        await showPanel(context, tr('Adresses et cartes'), const AutofillPanel());
      case 'notes':
        await showPanel(context, tr('Notes rapides'), const NotesPanel());
      case 'drop':
        await showPanel(context, tr('Envoyer à un appareil'), const DropPanel());
      case 'sync':
        await showPanel(context, tr('Synchronisation'), const SyncPanel());
      case 'profiles':
        await showPanel(context, tr('Profils'), const ProfilesPanel(), width: 480);
      case 'permissions':
        await showPanel(context, tr('Autorisations'), const PermissionsPanel());
      case 'installApp':
        if (!hasPage) return need();
        final name = tab!.title.isEmpty ? hostOf(tab!.url) : tab!.title;
        await ref.read(webAppRepoProvider).add(name, tab!.url);
        ref.invalidate(webAppsProvider);
        final ok = await engine.pinShortcut(name, tab!.url);
        toast(ref, ok ? 'Application installée avec un raccourci' : 'Application ajoutée à la liste des applications web');
      case 'webApps':
        await showPanel(context, tr('Applications web'), const WebAppsPanel(), width: 480);
      case 'visualSearch':
        if (!hasPage) return need();
        final sel = await tools.selection(tab!.id);
        if (sel.trim().isEmpty) {
          toast(ref, 'Sélectionnez du texte (ou appuyez longuement sur une image)');
        } else {
          await nb.openTab(url: ref.read(settingsProvider).engine.searchFor(sel.trim()));
        }
    }
  }

  static Future<void> fill(BuildContext context, WidgetRef ref, TabState tab) async {
    final tools = ref.read(pageToolsProvider);
    final origin = Uri.parse(tab.url).origin;
    if (await tools.hasLogin(tab.id)) {
      final saved = await ref.read(passwordRepoProvider).forSite(origin);
      if (saved.isNotEmpty) {
        var pick = saved.first;
        if (saved.length > 1 && context.mounted) {
          final p = await showDialog<PasswordItemPick>(
            context: context,
            builder: (ctx) => SimpleDialog(title: const Text('Choisir un compte'), children: [
              for (final s in saved) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, PasswordItemPick(s.username, s.password)), child: Text(s.username)),
            ]),
          );
          if (p == null) return;
          await tools.fillLogin(tab.id, p.user, p.pass);
          return;
        }
        await tools.fillLogin(tab.id, pick.username, pick.password);
        return;
      }
    }
    final items = await ref.read(autofillRepoProvider).all();
    if (items.isEmpty) {
      toast(ref, 'Aucun identifiant ni adresse enregistrés');
      return;
    }
    if (!context.mounted) return;
    final item = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Remplir avec'), children: [
        for (final i in items) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, i.data), child: Text(i.label)),
      ]),
    );
    if (item != null) {
      final n = await tools.fillProfile(tab.id, item);
      toast(ref, n == 0 ? 'Aucun champ reconnu' : 'Formulaire rempli');
    }
  }
}

class PasswordItemPick {
  final String user;
  final String pass;
  const PasswordItemPick(this.user, this.pass);
}

// ============================================================================ menu contextuel d'onglet
List<MapEntry<String, VoidCallback>> tabMenuEntries(BuildContext context, WidgetRef ref, TabState t) {
  final nb = ref.read(browserProvider.notifier);
  final st = ref.read(browserProvider);
  return [
    MapEntry(t.pinned ? 'Désépingler l\'onglet' : 'Épingler l\'onglet', () => nb.togglePin(t.id)),
    MapEntry(t.muted ? 'Réactiver le son' : 'Couper le son', () => nb.toggleMute(t.id)),
    MapEntry('Dupliquer', () => nb.duplicateTab(t.id)),
    if (!Platform.isWindows) MapEntry(t.splitWith != null ? 'Quitter l\'écran partagé' : 'Écran partagé', () async {
      await nb.selectTab(t.id);
      await nb.toggleSplit();
    }),
    if (t.groupId == null) MapEntry('Nouveau groupe…', () async {
      final name = await promptText(context, 'Nom du groupe', hint: 'Ex. Recherche');
      if (name != null && name.trim().isNotEmpty) nb.createGroup(name.trim(), kGroupColors[st.groups.length % kGroupColors.length], [t.id]);
    }),
    for (final g in st.groups.where((g) => g.id != t.groupId)) MapEntry('${tr('Ajouter au groupe')} « ${g.name} »', () => nb.addToGroup(t.id, g.id)),
    if (t.groupId != null) MapEntry('Retirer du groupe', () => nb.removeFromGroup(t.id)),
    if (!t.showHome && !t.sleeping && t.id != st.activeId) MapEntry('Mettre en veille', () => nb.sleepTab(t.id)),
    MapEntry('Fermer les autres onglets', () => nb.closeOthers(t.id)),
    MapEntry('Rouvrir l\'onglet fermé', () => nb.reopenClosedTab()),
    MapEntry('Fermer l\'onglet', () => nb.closeTab(t.id)),
  ];
}

Future<void> showTabMenu(BuildContext context, WidgetRef ref, TabState t, {Offset? position}) async {
  final entries = tabMenuEntries(context, ref, t);
  if (isDesktopPlatform && position != null) {
    final r = await showMenu<int>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx + 1, position.dy + 1),
      items: [for (var i = 0; i < entries.length; i++) PopupMenuItem<int>(value: i, child: Text(entries[i].key))],
    );
    if (r != null) entries[r].value();
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in entries)
            ListTile(
              dense: true,
              title: Text(e.key),
              onTap: () {
                Navigator.pop(ctx);
                e.value();
              },
            ),
        ]),
      ),
    ),
  );
}
