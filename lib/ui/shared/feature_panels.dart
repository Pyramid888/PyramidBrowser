import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/utils.dart';
import '../../data/extra_repositories.dart';
import '../../data/models.dart';
import '../../services/i18n.dart';
import '../../services/google_account.dart';
import '../../services/sync.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import '../../state/services.dart';
import 'common.dart';

Future<SyncService?> buildSync(WidgetRef ref) async {
  final s = ref.read(settingsProvider);
  return SyncService.obtain(
    server: s.str('syncUrl', ''),
    token: s.str('syncToken', ''),
    device: s.str('deviceName', SyncService.defaultDeviceName()),
    profile: ref.read(servicesProvider).profileId,
  );
}

Widget _empty(String msg) => Center(child: Padding(padding: const EdgeInsets.all(28), child: Text(msg, textAlign: TextAlign.center)));

// ================================================================== MOTS DE PASSE
class PasswordsPanel extends ConsumerStatefulWidget {
  const PasswordsPanel({super.key});
  @override
  ConsumerState<PasswordsPanel> createState() => _PasswordsPanelState();
}

class _PasswordsPanelState extends ConsumerState<PasswordsPanel> {
  String _q = '';
  final Set<int> _shown = {};

  Future<void> _add() async {
    final site = TextEditingController();
    final user = TextEditingController();
    final pass = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouvel identifiant'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: site, decoration: InputDecoration(labelText: tr('Site (https://exemple.com)'))),
          TextField(controller: user, decoration: InputDecoration(labelText: tr('Identifiant'))),
          TextField(controller: pass, obscureText: true, decoration: InputDecoration(labelText: tr('Mot de passe'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || site.text.trim().isEmpty) return;
    var origin = site.text.trim();
    if (!origin.startsWith('http')) origin = 'https://$origin';
    try {
      origin = Uri.parse(origin).origin;
    } catch (_) {}
    await ref.read(passwordRepoProvider).save(origin, user.text, pass.text);
    ref.invalidate(passwordsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(passwordsProvider);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
        child: Row(children: [
          Expanded(
            child: TextField(
              decoration: InputDecoration(hintText: tr('Rechercher'), prefixIcon: const Icon(Icons.search_rounded), isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none), filled: true),
              onChanged: (v) => setState(() => _q = v.toLowerCase()),
            ),
          ),
          IconButton(icon: const Icon(Icons.add_rounded), onPressed: _add),
        ]),
      ),
      Expanded(
        child: list.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (items) {
            final f = items.where((p) => p.site.toLowerCase().contains(_q) || p.username.toLowerCase().contains(_q)).toList();
            if (f.isEmpty) return _empty('Aucun identifiant enregistré. Ils sont chiffrés sur cet appareil.');
            return ListView.builder(
              itemCount: f.length,
              itemBuilder: (_, i) {
                final p = f[i];
                final shown = _shown.contains(p.id);
                return ListTile(
                  leading: FaviconView(url: p.site, size: 24),
                  title: Text(displayUrl(p.site), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(shown ? '${p.username}  ·  ${p.password}' : '${p.username}  ·  ••••••••', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: Icon(shown ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20), onPressed: () => setState(() => shown ? _shown.remove(p.id) : _shown.add(p.id))),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 20),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: p.password));
                        toast(ref, 'Mot de passe copié');
                        Future<void>.delayed(const Duration(seconds: 45), () => Clipboard.setData(const ClipboardData(text: '')));
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      onPressed: () async {
                        await ref.read(passwordRepoProvider).delete(p.id);
                        ref.invalidate(passwordsProvider);
                      },
                    ),
                  ]),
                );
              },
            );
          },
        ),
      ),
    ]);
  }
}

// ================================================================== REMPLISSAGE AUTO (adresses, cartes)
class AutofillPanel extends ConsumerWidget {
  const AutofillPanel({super.key});

  static const _addressFields = {
    'name': 'Nom complet', 'email': 'E-mail', 'tel': 'Téléphone', 'street': 'Adresse', 'zip': 'Code postal', 'city': 'Ville', 'country': 'Pays', 'org': 'Société'
  };
  static const _cardFields = {'ccName': 'Titulaire', 'ccNumber': 'Numéro de carte', 'ccExp': 'Expiration (MM/AA)', 'ccCsc': 'Cryptogramme'};

  Future<void> _edit(BuildContext context, WidgetRef ref, String kind, {AutofillItem? item}) async {
    final fields = kind == 'address' ? _addressFields : _cardFields;
    final ctrls = {for (final k in fields.keys) k: TextEditingController(text: item?.data[k] ?? '')};
    final label = TextEditingController(text: item?.label ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(kind == 'address' ? 'Adresse' : 'Carte bancaire'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: label, decoration: InputDecoration(labelText: tr('Nom de l\'entrée'))),
              for (final e in fields.entries) TextField(controller: ctrls[e.key], obscureText: e.key == 'ccCsc', decoration: InputDecoration(labelText: tr(e.value))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(autofillRepoProvider).save(kind, label.text.isEmpty ? (kind == 'address' ? 'Adresse' : 'Carte') : label.text, {for (final e in ctrls.entries) e.key: e.value.text}, id: item?.id);
    ref.invalidate(autofillProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(autofillProvider);
    return list.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (items) => ListView(children: [
        for (final kind in ['address', 'card']) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
            child: Row(children: [
              Expanded(child: Text(kind == 'address' ? 'Adresses' : 'Cartes bancaires', style: Theme.of(context).textTheme.titleSmall)),
              IconButton(icon: const Icon(Icons.add_rounded), onPressed: () => _edit(context, ref, kind)),
            ]),
          ),
          for (final a in items.where((x) => x.kind == kind))
            ListTile(
              leading: Icon(kind == 'address' ? Icons.home_outlined : Icons.credit_card_rounded),
              title: Text(a.label),
              subtitle: Text(kind == 'address' ? (a.data['street'] ?? '') : '•••• ${(a.data['ccNumber'] ?? '').padLeft(4).substring((a.data['ccNumber'] ?? '').length < 4 ? 0 : (a.data['ccNumber'] ?? '').length - 4)}'),
              onTap: () => _edit(context, ref, kind, item: a),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  await ref.read(autofillRepoProvider).delete(a.id);
                  ref.invalidate(autofillProvider);
                },
              ),
            ),
        ],
      ]),
    );
  }
}

// ================================================================== COLLECTIONS
class CollectionsPanel extends ConsumerStatefulWidget {
  final void Function(String url) onOpen;
  const CollectionsPanel({super.key, required this.onOpen});
  @override
  ConsumerState<CollectionsPanel> createState() => _CollectionsPanelState();
}

class _CollectionsPanelState extends ConsumerState<CollectionsPanel> {
  CollectionInfo? _open;

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(collectionRepoProvider);
    if (_open != null) {
      final items = ref.watch(collectionItemsProvider(_open!.id));
      return Column(children: [
        ListTile(
          leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => setState(() => _open = null)),
          title: Text(_open!.name, style: Theme.of(context).textTheme.titleMedium),
        ),
        Expanded(
          child: items.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('$e')),
            data: (list) => list.isEmpty
                ? _empty('Collection vide. Ajoutez des pages, des extraits ou des images depuis le menu.')
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final it = list[i];
                      return ListTile(
                        leading: Icon(it.kind == 'link' ? Icons.link_rounded : (it.kind == 'image' ? Icons.image_outlined : Icons.notes_rounded)),
                        title: Text(it.title.isEmpty ? it.content : it.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: it.kind == 'text' ? null : Text(displayUrl(it.content), maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: it.kind == 'text'
                            ? () {
                                Clipboard.setData(ClipboardData(text: it.content));
                                toast(ref, 'Texte copié');
                              }
                            : () => widget.onOpen(it.content),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () async {
                            await repo.deleteItem(it.id);
                            ref.invalidate(collectionItemsProvider(_open!.id));
                            ref.invalidate(collectionsProvider);
                          },
                        ),
                      );
                    },
                  ),
          ),
        ),
      ]);
    }
    final cols = ref.watch(collectionsProvider);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
        child: Row(children: [
          Expanded(child: Text('Collections', style: Theme.of(context).textTheme.titleMedium)),
          IconButton(
            icon: const Icon(Icons.add_rounded),
            onPressed: () async {
              final n = await promptText(context, 'Nouvelle collection', hint: 'Nom du projet');
              if (n == null || n.trim().isEmpty) return;
              await repo.create(n.trim(), color: kGroupColors[DateTime.now().millisecond % kGroupColors.length]);
              ref.invalidate(collectionsProvider);
            },
          ),
        ]),
      ),
      Expanded(
        child: cols.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (list) => list.isEmpty
              ? _empty('Aucune collection. Créez un tableau par projet pour y ranger liens, extraits de texte et images.')
              : ListView(children: [
                  for (final c in list)
                    ListTile(
                      leading: CircleAvatar(backgroundColor: Color(c.color), radius: 14, child: Text(c.name.isEmpty ? '?' : c.name[0].toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 13))),
                      title: Text(c.name),
                      subtitle: Text('${c.count}'),
                      onTap: () => setState(() => _open = c),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          if (v == 'ren') {
                            final n = await promptText(context, 'Renommer', initial: c.name);
                            if (n != null && n.trim().isNotEmpty) await repo.rename(c.id, n.trim());
                          } else {
                            await repo.deleteCollection(c.id);
                          }
                          ref.invalidate(collectionsProvider);
                        },
                        itemBuilder: (_) => const [PopupMenuItem(value: 'ren', child: Text('Renommer')), PopupMenuItem(value: 'del', child: Text('Supprimer'))],
                      ),
                    ),
                ]),
        ),
      ),
    ]);
  }
}

/// Choisit (ou crée) une collection puis y ajoute un élément.
Future<void> addToCollectionFlow(BuildContext context, WidgetRef ref, String kind, String title, String content) async {
  final repo = ref.read(collectionRepoProvider);
  var cols = await repo.collections();
  if (!context.mounted) return;
  int? chosen;
  if (cols.isEmpty) {
    final n = await promptText(context, 'Nouvelle collection', hint: 'Nom du projet');
    if (n == null || n.trim().isEmpty) return;
    chosen = await repo.create(n.trim());
  } else {
    chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Ajouter à une collection'), children: [
        for (final c in cols) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, c.id), child: Text(c.name)),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, -1), child: const Text('+ Nouvelle collection')),
      ]),
    );
    if (chosen == null) return;
    if (chosen == -1) {
      if (!context.mounted) return;
      final n = await promptText(context, 'Nouvelle collection', hint: 'Nom du projet');
      if (n == null || n.trim().isEmpty) return;
      chosen = await repo.create(n.trim());
    }
  }
  await repo.addItem(chosen, kind, title, content);
  ref.invalidate(collectionsProvider);
  toast(ref, 'Ajouté à la collection');
}

// ================================================================== NOTES
class NotesPanel extends ConsumerWidget {
  const NotesPanel({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, {NoteItem? note}) async {
    final t = TextEditingController(text: note?.title ?? '');
    final b = TextEditingController(text: note?.body ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Note'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: t, decoration: InputDecoration(labelText: tr('Titre'))),
            TextField(controller: b, maxLines: 8, decoration: InputDecoration(labelText: tr('Contenu'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(noteRepoProvider).save(id: note?.id, title: t.text, body: b.text);
    ref.invalidate(notesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(notesProvider);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
        child: Row(children: [
          Expanded(child: Text('Notes rapides', style: Theme.of(context).textTheme.titleMedium)),
          IconButton(icon: const Icon(Icons.add_rounded), onPressed: () => _edit(context, ref)),
        ]),
      ),
      Expanded(
        child: list.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (notes) => notes.isEmpty
              ? _empty('Aucune note.')
              : ListView.builder(
                  itemCount: notes.length,
                  itemBuilder: (_, i) => ListTile(
                    title: Text(notes[i].title.isEmpty ? notes[i].body : notes[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(notes[i].body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => _edit(context, ref, note: notes[i]),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        await ref.read(noteRepoProvider).delete(notes[i].id);
                        ref.invalidate(notesProvider);
                      },
                    ),
                  ),
                ),
        ),
      ),
    ]);
  }
}

// ================================================================== APPLICATIONS WEB (PWA)
class WebAppsPanel extends ConsumerWidget {
  const WebAppsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(webAppsProvider);
    return list.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (apps) => apps.isEmpty
          ? _empty('Aucune application web. Utilisez « Installer comme application » dans le menu pour transformer un site en fenêtre autonome.')
          : ListView(children: [
              for (final a in apps)
                ListTile(
                  leading: FaviconView(url: a.url, size: 30),
                  title: Text(a.name),
                  subtitle: Text(displayUrl(a.url)),
                  onTap: () {
                    ref.read(browserProvider.notifier).openTab(url: a.url, appMode: true);
                    Navigator.of(context).maybePop();
                  },
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Créer un raccourci',
                      icon: const Icon(Icons.add_to_home_screen_rounded),
                      onPressed: () async {
                        final ok = await ref.read(engineProvider).pinShortcut(a.name, a.url);
                        toast(ref, ok ? 'Raccourci créé' : 'Raccourci non pris en charge ici');
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        await ref.read(webAppRepoProvider).delete(a.id);
                        ref.invalidate(webAppsProvider);
                      },
                    ),
                  ]),
                ),
            ]),
    );
  }
}

// ================================================================== AUTORISATIONS PAR SITE
class PermissionsPanel extends ConsumerWidget {
  const PermissionsPanel({super.key});

  static const types = {
    'camera': 'Caméra', 'microphone': 'Microphone', 'geolocation': 'Position', 'notifications': 'Notifications', 'popups': 'Pop-ups'
  };

  Future<void> _set(WidgetRef ref, String host, String type, String value) async {
    await ref.read(permRepoProvider).set(host, type, value);
    await ref.read(engineProvider).setSitePermission(host, type, value);
    ref.invalidate(permissionsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(permissionsProvider);
    final tab = ref.watch(browserProvider).active;
    final host = tab == null || tab.showHome ? '' : hostOf(tab.url);
    final s = ref.watch(settingsProvider);
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text('Cookies (tous les sites)', style: Theme.of(context).textTheme.titleSmall),
      ),
      ListTile(
        title: const Text('Politique des cookies'),
        trailing: DropdownButton<int>(
          value: s.i('cookiePolicy', 0),
          underline: const SizedBox.shrink(),
          items: [
            DropdownMenuItem(value: 0, child: Text(tr('Standard (isolation)'))),
            DropdownMenuItem(value: 1, child: Text(tr('Bloquer les tiers'))),
            DropdownMenuItem(value: 2, child: Text(tr('Tout bloquer'))),
          ],
          onChanged: (v) => ref.read(settingsProvider.notifier).put('cookiePolicy', v),
        ),
      ),
      if (host.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(host, style: Theme.of(context).textTheme.titleSmall)),
        list.when(
          loading: () => const SizedBox.shrink(),
          error: (_, __) => const SizedBox.shrink(),
          data: (perms) => Column(children: [
            for (final t in types.entries)
              ListTile(
                title: Text(t.value),
                trailing: DropdownButton<String>(
                  value: perms.where((p) => p.host == host && p.type == t.key).map((p) => p.value).firstOrNull ?? 'ask',
                  underline: const SizedBox.shrink(),
                  items: [
                    DropdownMenuItem(value: 'ask', child: Text(tr('Demander'))),
                    DropdownMenuItem(value: 'allow', child: Text(tr('Autoriser'))),
                    DropdownMenuItem(value: 'deny', child: Text(tr('Bloquer'))),
                  ],
                  onChanged: (v) => _set(ref, host, t.key, v ?? 'ask'),
                ),
              ),
          ]),
        ),
      ],
      Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text('Sites avec des règles', style: Theme.of(context).textTheme.titleSmall)),
      list.when(
        loading: () => const SizedBox.shrink(),
        error: (_, __) => const SizedBox.shrink(),
        data: (perms) => perms.isEmpty
            ? Padding(padding: const EdgeInsets.all(16), child: Text('Aucune règle enregistrée.'))
            : Column(children: [
                for (final p in perms)
                  ListTile(
                    dense: true,
                    title: Text(p.host),
                    subtitle: Text('${tr(types[p.type] ?? p.type)} : ${tr(p.value == 'allow' ? 'Autoriser' : 'Bloquer')}'),
                    trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => _set(ref, p.host, p.type, 'ask')),
                  ),
              ]),
      ),
    ]);
  }
}

// ================================================================== SYNCHRONISATION + DROP
class SyncPanel extends ConsumerStatefulWidget {
  const SyncPanel({super.key});
  @override
  ConsumerState<SyncPanel> createState() => _SyncPanelState();
}

class _SyncPanelState extends ConsumerState<SyncPanel> {
  late final TextEditingController _url;
  late final TextEditingController _token;
  late final TextEditingController _device;
  final TextEditingController _pass = TextEditingController();
  bool _busy = false;
  String _status = '';
  GoogleAccountSession? _googleSession;
  bool _googleBusy = false;
  String _googleStatus = '';

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _url = TextEditingController(text: s.str('syncUrl', ''));
    _token = TextEditingController(text: s.str('syncToken', ''));
    _device = TextEditingController(text: s.str('deviceName', SyncService.defaultDeviceName()));
    SyncService.savedPassphrase(ref.read(servicesProvider).profileId).then((value) {
      if (mounted && _pass.text.isEmpty && value != null) _pass.text = value;
    });
    GoogleAccountService.restore().then((session) {
      if (mounted && session != null) setState(() => _googleSession = session);
    }).catchError((Object error) {
      if (mounted) setState(() => _googleStatus = error.toString());
    });
  }

  Future<void> _connectGoogle() async {
    if (_googleBusy) return;
    setState(() {
      _googleBusy = true;
      _googleStatus = '';
    });
    try {
      final profile = ref.read(servicesProvider).profileId;
      if (_pass.text.trim().isNotEmpty) {
        await SyncService.savePassphrase(profile, _pass.text.trim());
      }
      final saved = await SyncService.savedPassphrase(profile);
      if (saved == null || saved.isEmpty) {
        throw Exception(tr('Saisissez une phrase secrète de synchronisation commune à vos appareils.'));
      }
      final session = await GoogleAccountService.signIn();
      if (!mounted) return;
      setState(() => _googleSession = session);
      await ref.read(settingsProvider.notifier).put('googleAccountEmail', session.email);
      final sync = await SyncService.obtainGoogle(
        accessToken: session.accessToken,
        device: _device.text.trim().isEmpty ? SyncService.defaultDeviceName() : _device.text.trim(),
        profile: profile,
      );
      if (sync == null) throw Exception(tr('La synchronisation Google ne peut pas être initialisée.'));
      await sync.heartbeat();
      final state = ref.read(browserProvider);
      final received = await sync.syncAll(
        bookmarks: ref.read(bookmarkRepoProvider),
        passwords: ref.read(passwordRepoProvider),
        notes: ref.read(noteRepoProvider),
        openTabs: [for (final tab in state.tabs.where((tab) => !tab.isSecret && !tab.showHome)) {'url': tab.url, 'title': tab.title}],
        onRemoteTabs: (tabs) async => ref.read(remoteTabsProvider.notifier).state = tabs,
      );
      ref.invalidate(allBookmarksProvider);
      ref.invalidate(bookmarksProvider);
      ref.invalidate(passwordsProvider);
      ref.invalidate(notesProvider);
      if (mounted) setState(() => _googleStatus = '${tr('Synchronisé avec Google Drive')} · $received ${tr('élément(s) reçu(s)')}');
    } catch (error) {
      if (mounted) setState(() => _googleStatus = error.toString());
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  Future<void> _signOutGoogle() async {
    await GoogleAccountService.signOut();
    if (mounted) {
      setState(() {
        _googleSession = null;
        _googleStatus = tr('Compte Google déconnecté.');
      });
    }
  }

  Future<void> _save() async {
    final sn = ref.read(settingsProvider.notifier);
    sn.put('syncUrl', _url.text.trim());
    sn.put('syncToken', _token.text.trim());
    sn.put('deviceName', _device.text.trim());
    if (_pass.text.isNotEmpty) await SyncService.savePassphrase(ref.read(servicesProvider).profileId, _pass.text);
    setState(() => _status = tr('Configuration enregistrée'));
  }

  Future<void> _sync() async {
    await _save();
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      final sync = await buildSync(ref);
      if (sync == null) throw Exception(tr('Renseignez le serveur et la phrase secrète.'));
      await sync.heartbeat();
      final st = ref.read(browserProvider);
      final n = await sync.syncAll(
        bookmarks: ref.read(bookmarkRepoProvider),
        passwords: ref.read(passwordRepoProvider),
        notes: ref.read(noteRepoProvider),
        openTabs: [for (final t in st.tabs.where((t) => !t.isSecret && !t.showHome)) {'url': t.url, 'title': t.title}],
        onRemoteTabs: (tabs) async => ref.read(remoteTabsProvider.notifier).state = tabs,
      );
      ref.invalidate(allBookmarksProvider);
      ref.invalidate(bookmarksProvider);
      ref.invalidate(passwordsProvider);
      ref.invalidate(notesProvider);
      setState(() => _status = '${tr('Synchronisé')} · $n ${tr('élément(s) reçu(s)')}');
    } catch (e) {
      setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final remote = ref.watch(remoteTabsProvider);
    final settings = ref.watch(settingsProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.cloud_sync_rounded, size: 26),
              const SizedBox(width: 10),
              Expanded(child: Text('Google Drive', style: Theme.of(context).textTheme.titleMedium)),
              if (_googleSession != null)
                IconButton(
                  tooltip: tr('Déconnecter Google'),
                  onPressed: _googleBusy ? null : _signOutGoogle,
                  icon: const Icon(Icons.logout_rounded),
                ),
            ]),
            const SizedBox(height: 4),
            Text(
              _googleSession?.email ?? settings.str('googleAccountEmail', tr('Aucun compte connecté')),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Le coffre est conservé dans le dossier privé de l’application Google Drive. Les données sont chiffrées avant envoi.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: InputDecoration(
                labelText: tr('Phrase secrète commune à vos appareils'),
                helperText: tr('Utilisez exactement la même phrase sur chaque appareil.'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _googleBusy ? null : _connectGoogle,
                icon: _googleBusy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.login_rounded),
                label: Text(_googleSession == null ? tr('Connecter Google et synchroniser') : tr('Synchroniser avec Google Drive')),
              ),
            ),
            if (_googleStatus.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_googleStatus, style: Theme.of(context).textTheme.bodySmall),
              ),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      Text('Serveur personnel', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      const Text('Mode de synchronisation alternatif : votre propre serveur compatible avec tools/sync_server.py.'),
      const SizedBox(height: 12),
      TextField(controller: _url, decoration: InputDecoration(labelText: tr('URL du serveur'), hintText: 'https://sync.exemple.com'), keyboardType: TextInputType.url),
      TextField(controller: _token, decoration: InputDecoration(labelText: tr('Jeton d\'accès (facultatif)'))),
      TextField(controller: _device, decoration: InputDecoration(labelText: tr('Nom de cet appareil'))),
      const SizedBox(height: 14),
      Row(children: [
        FilledButton.icon(onPressed: _busy ? null : _sync, icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync_rounded), label: const Text('Synchroniser maintenant')),
        const SizedBox(width: 10),
        OutlinedButton(onPressed: _save, child: const Text('Enregistrer')),
      ]),
      if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_status)),
      if (remote.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text('Onglets des autres appareils', style: Theme.of(context).textTheme.titleSmall),
        for (final t in remote)
          ListTile(
            dense: true,
            leading: const Icon(Icons.devices_rounded),
            title: Text(t['title']!.isEmpty ? displayUrl(t['url']!) : t['title']!, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${t['device']} · ${displayUrl(t['url']!)}', maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => ref.read(browserProvider.notifier).openTab(url: t['url']),
          ),
      ],
    ]);
  }
}

class DropPanel extends ConsumerStatefulWidget {
  const DropPanel({super.key});
  @override
  ConsumerState<DropPanel> createState() => _DropPanelState();
}

class _DropPanelState extends ConsumerState<DropPanel> {
  List<String> _devices = const [];
  String? _target;
  bool _busy = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final sync = await buildSync(ref);
    if (sync == null) {
      setState(() => _status = tr('Configurez d\'abord la synchronisation.'));
      return;
    }
    await sync.heartbeat();
    final d = await sync.devices();
    final items = await sync.receive();
    if (items.isNotEmpty) ref.read(dropInboxProvider.notifier).state = [...ref.read(dropInboxProvider), ...items];
    if (mounted) setState(() {
      _devices = d;
      _target ??= d.isEmpty ? null : d.first;
      _status = '';
    });
  }

  Future<void> _send(String kind) async {
    if (_target == null) return;
    final sync = await buildSync(ref);
    if (sync == null) return;
    setState(() => _busy = true);
    try {
      if (kind == 'link') {
        final t = ref.read(browserProvider).active;
        if (t == null || t.showHome) throw Exception(tr('Ouvrez une page d\'abord.'));
        await sync.send(_target!, 'link', t.title, t.url);
      } else if (kind == 'note') {
        final txt = await promptText(context, 'Note à envoyer');
        if (txt == null || txt.trim().isEmpty) return;
        await sync.send(_target!, 'note', txt.split('\n').first, txt);
      } else {
        final r = await FilePicker.platform.pickFiles(withData: true);
        if (r == null) return;
        final f = r.files.single;
        final bytes = f.bytes ?? await File(f.path!).readAsBytes();
        if (bytes.length > 25 * 1024 * 1024) throw Exception(tr('Fichier trop volumineux (25 Mo maximum).'));
        await sync.send(_target!, 'file', f.name, f.name, fileBytes: bytes);
      }
      setState(() => _status = tr('Envoyé'));
    } catch (e) {
      setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inbox = ref.watch(dropInboxProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(child: Text('Envoyer à un appareil', style: Theme.of(context).textTheme.titleSmall)),
        IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
      ]),
      if (_devices.isEmpty) Text('Aucun autre appareil trouvé. Synchronisez-y PyramidBrowser avec la même phrase secrète.') else ...[
        DropdownButton<String>(value: _target, isExpanded: true, items: [for (final d in _devices) DropdownMenuItem(value: d, child: Text(d))], onChanged: (v) => setState(() => _target = v)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          FilledButton.tonalIcon(onPressed: _busy ? null : () => _send('link'), icon: const Icon(Icons.link_rounded), label: const Text('Page actuelle')),
          FilledButton.tonalIcon(onPressed: _busy ? null : () => _send('note'), icon: const Icon(Icons.notes_rounded), label: const Text('Note')),
          FilledButton.tonalIcon(onPressed: _busy ? null : () => _send('file'), icon: const Icon(Icons.attach_file_rounded), label: const Text('Fichier')),
        ]),
      ],
      if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_status)),
      const SizedBox(height: 20),
      Text('Reçus', style: Theme.of(context).textTheme.titleSmall),
      if (inbox.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('Rien de reçu.')),
      for (final it in inbox)
        ListTile(
          leading: Icon(it.kind == 'link' ? Icons.link_rounded : (it.kind == 'file' ? Icons.insert_drive_file_outlined : Icons.notes_rounded)),
          title: Text(it.title.isEmpty ? it.content : it.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${tr('De')} ${it.from}'),
          onTap: () async {
            if (it.kind == 'link') {
              ref.read(browserProvider.notifier).openTab(url: it.content);
            } else if (it.kind == 'note') {
              await ref.read(noteRepoProvider).save(title: it.title, body: it.content);
              ref.invalidate(notesProvider);
              toast(ref, 'Note enregistrée');
            } else if (it.data != null) {
              final path = await ref.read(downloadsProvider.notifier).saveBytes(it.title, it.data!);
              toast(ref, '${tr('Fichier enregistré')} : $path');
            }
            ref.read(dropInboxProvider.notifier).state = ref.read(dropInboxProvider).where((x) => x != it).toList();
          },
        ),
    ]);
  }
}

// ================================================================== PROFILS
class ProfilesPanel extends ConsumerWidget {
  const ProfilesPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pm = ref.watch(profileManagerProvider);
    final active = ref.watch(servicesProvider).profileId;
    final list = pm.list();
    return ListView(children: [
      Padding(padding: const EdgeInsets.all(16), child: Text('Chaque profil a ses favoris, son historique, ses mots de passe, ses réglages et ses cookies séparés.')),
      for (final p in list)
        ListTile(
          leading: CircleAvatar(backgroundColor: Color(p.color), child: Text(p.name[0].toUpperCase(), style: const TextStyle(color: Colors.white))),
          title: Text(p.name),
          subtitle: active == p.id ? Text('Profil actif') : null,
          onTap: active == p.id
              ? null
              : () async {
                  final nb = ref.read(browserProvider.notifier);
                  for (final t in ref.read(browserProvider).tabs.toList()) {
                    await nb.closeTab(t.id);
                  }
                  await AppServices.switchProfile(p.id);
                  ref.invalidate(servicesProvider);
                  await nb.start();
                  if (context.mounted) Navigator.of(context).maybePop();
                },
          trailing: p.id == 'default' || active == p.id
              ? null
              : IconButton(
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () async {
                    await pm.remove(p.id);
                    ref.invalidate(servicesProvider);
                  },
                ),
        ),
      ListTile(
        leading: const Icon(Icons.add_rounded),
        title: const Text('Nouveau profil'),
        onTap: () async {
          final n = await promptText(context, 'Nouveau profil', hint: 'Ex. Travail');
          if (n == null || n.trim().isEmpty) return;
          await pm.add(n.trim(), kGroupColors[list.length % kGroupColors.length]);
          ref.invalidate(servicesProvider);
        },
      ),
    ]);
  }
}
