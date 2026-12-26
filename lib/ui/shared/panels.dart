import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/utils.dart';
import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../state/services.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import 'common.dart';
import '../../services/i18n.dart';

typedef OpenUrl = void Function(String url);

// =============================================================================== FAVORIS
class BookmarksPanel extends ConsumerStatefulWidget {
  final OpenUrl onOpen;
  final bool secure;
  const BookmarksPanel({super.key, required this.onOpen, this.secure = false});
  @override
  ConsumerState<BookmarksPanel> createState() => _BookmarksPanelState();
}

class _BookmarksPanelState extends ConsumerState<BookmarksPanel> {
  final List<BookmarkItem> _path = [];

  int? get _current => _path.isEmpty ? null : _path.last.id;
  BookmarkRepository get _repository => widget.secure
      ? ref.read(servicesProvider).secretBookmarks
      : ref.read(bookmarkRepoProvider);

  void _refreshBookmarks() {
    if (widget.secure) {
      ref.invalidate(vaultBookmarksProvider);
    } else {
      ref.invalidate(bookmarksProvider);
      ref.invalidate(allBookmarksProvider);
    }
  }


  Future<void> _export() async {
    final html = await _repository.exportHtml();
    final bytes = utf8.encode(html);
    final mobile = Platform.isAndroid || Platform.isIOS;
    final out = await FilePicker.platform.saveFile(
      dialogTitle: 'Exporter les favoris',
      fileName: 'favoris_pyramid.html',
      bytes: mobile ? bytes : null,
      type: FileType.custom,
      allowedExtensions: ['html'],
    );
    if (out != null && !mobile) await File(out).writeAsBytes(bytes);
    if (out != null || mobile) toast(ref, 'Favoris exportés');
  }

  Future<void> _import() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['html', 'htm'], withData: true);
    if (r == null) return;
    final f = r.files.single;
    final data = f.bytes ?? await File(f.path!).readAsBytes();
    final n = await _repository.importHtml(utf8.decode(data, allowMalformed: true));
    _refreshBookmarks();
    toast(ref, '$n éléments importés');
  }

  Future<void> _newFolder() async {
    final name = await promptText(context, 'Nouveau dossier', hint: 'Nom du dossier');
    if (name == null || name.trim().isEmpty) return;
    await _repository.addFolder(name.trim(), parentId: _current);
    _refreshBookmarks();
    _refreshBookmarks();
  }

  Future<void> _rename(BookmarkItem b) async {
    final name = await promptText(context, 'Renommer', initial: b.title);
    if (name == null || name.trim().isEmpty) return;
    await _repository.update(b.id, title: name.trim());
    _refreshBookmarks();
  }

  Future<void> _delete(BookmarkItem b) async {
    if (b.isFolder && !await confirmDialog(context, 'Supprimer le dossier', 'Le dossier et son contenu seront supprimés.', action: 'Supprimer')) return;
    await _repository.delete(b.id);
    _refreshBookmarks();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.secure
        ? ref.watch(vaultBookmarksProvider(_current))
        : ref.watch(bookmarksProvider(_current));
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(children: [
          if (_path.isNotEmpty) IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => setState(_path.removeLast)),
          Expanded(
            child: Text(_path.isEmpty ? (widget.secure ? 'Favoris secrets' : 'Favoris') : _path.map((e) => e.title).join(' › '),
                style: Theme.of(context).textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          IconButton(tooltip: 'Nouveau dossier', icon: const Icon(Icons.create_new_folder_outlined), onPressed: _newFolder),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'imp' ? _import() : _export(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'imp', child: Text('Importer (HTML)…')),
              PopupMenuItem(value: 'exp', child: Text('Exporter (HTML)…')),
            ],
          ),
        ]),
      ),
      Expanded(
        child: items.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (list) => list.isEmpty
              ? const Center(child: Text('Aucun favori'))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final b = list[i];
                    return ListTile(
                      dense: true,
                      leading: b.isFolder ? const Icon(Icons.folder_rounded, color: Colors.amber) : FaviconView(url: b.url, size: 22),
                      title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: b.isFolder ? null : Text(displayUrl(b.url), maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => b.isFolder ? setState(() => _path.add(b)) : widget.onOpen(b.url),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) => v == 'ren' ? _rename(b) : _delete(b),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'ren', child: Text('Renommer')),
                          PopupMenuItem(value: 'del', child: Text('Supprimer')),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    ]);
  }
}

// =============================================================================== HISTORIQUE
class HistoryPanel extends ConsumerStatefulWidget {
  final OpenUrl onOpen;
  const HistoryPanel({super.key, required this.onOpen});
  @override
  ConsumerState<HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends ConsumerState<HistoryPanel> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(historyGroupedProvider(_q));
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
        child: Row(children: [
          Expanded(
            child: TextField(
              decoration: InputDecoration(
                hintText: "Rechercher dans l'historique",
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                filled: true,
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          IconButton(
            tooltip: "Effacer l'historique",
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () async {
              if (await confirmDialog(context, "Effacer l'historique", 'Toutes les pages visitées seront supprimées.', action: 'Effacer')) {
                await ref.read(historyRepoProvider).clear();
                ref.invalidate(historyGroupedProvider);
              }
            },
          ),
        ]),
      ),
      Expanded(
        child: data.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (groups) {
            if (groups.isEmpty) return const Center(child: Text('Historique vide'));
            final keys = groups.keys.toList();
            return ListView(children: [
              for (final k in keys) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(k, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
                ),
                for (final h in groups[k]!)
                  ListTile(
                    dense: true,
                    leading: FaviconView(url: h.url, size: 22),
                    title: Text(h.title.isEmpty ? displayUrl(h.url) : h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(displayUrl(h.url), maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => widget.onOpen(h.url),
                    trailing: IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () async {
                        await ref.read(historyRepoProvider).delete(h.id);
                        ref.invalidate(historyGroupedProvider);
                      },
                    ),
                  ),
              ],
            ]);
          },
        ),
      ),
    ]);
  }
}

// =============================================================================== TÉLÉCHARGEMENTS
class DownloadsPanel extends ConsumerWidget {
  final bool secure;
  const DownloadsPanel({super.key, this.secure = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (secure && !ref.watch(secretUnlockedProvider)) {
      return const Center(child: Text('StrasseVault est verrouillé.'));
    }
    final list = secure ? ref.watch(vaultDownloadsProvider) : ref.watch(downloadsProvider);
    final n = secure
        ? ref.read(vaultDownloadsProvider.notifier)
        : ref.read(downloadsProvider.notifier);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
        child: Row(children: [
          Expanded(child: Text(secure ? 'Téléchargements scellés' : 'Téléchargements', style: Theme.of(context).textTheme.titleMedium)),
          TextButton(onPressed: n.clearFinished, child: const Text('Vider la liste')),
        ]),
      ),
      Expanded(
        child: list.isEmpty
            ? const Center(child: Text('Aucun téléchargement'))
            : ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final d = list[i];
                  final done = d.status == DownloadStatus.completed;
                  final sub = switch (d.status) {
                    DownloadStatus.completed => formatBytes(d.totalBytes),
                    DownloadStatus.running =>
                      '${formatBytes(d.receivedBytes)} / ${d.totalBytes > 0 ? formatBytes(d.totalBytes) : '?'} · ${formatSpeed(d.speed)} · ${formatEta(d.eta)}',
                    DownloadStatus.paused => 'En pause · ${formatBytes(d.receivedBytes)}',
                    DownloadStatus.queued => "En file d'attente…",
                    DownloadStatus.failed => 'Échec : ${d.error ?? 'erreur'}',
                    DownloadStatus.canceled => 'Annulé',
                  };
                  return ListTile(
                    leading: Icon(done ? Icons.insert_drive_file_rounded : Icons.downloading_rounded, color: Theme.of(context).colorScheme.primary),
                    title: Text(d.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (d.status == DownloadStatus.running || d.status == DownloadStatus.paused)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: LinearProgressIndicator(value: d.totalBytes > 0 ? d.progress : null),
                        ),
                      Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ]),
                    onTap: done ? () => n.open(d.id) : null,
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (d.status == DownloadStatus.running)
                        IconButton(icon: const Icon(Icons.pause_rounded), tooltip: 'Pause', onPressed: () => n.pause(d.id)),
                      if (d.status == DownloadStatus.paused || d.status == DownloadStatus.failed || d.status == DownloadStatus.canceled)
                        IconButton(icon: const Icon(Icons.play_arrow_rounded), tooltip: 'Reprendre', onPressed: () => n.resume(d.id)),
                      if (d.isActive || d.status == DownloadStatus.paused)
                        IconButton(icon: const Icon(Icons.stop_rounded), tooltip: 'Annuler', onPressed: () => n.cancel(d.id)),
                      if (done) IconButton(icon: const Icon(Icons.open_in_new_rounded), tooltip: 'Ouvrir', onPressed: () => n.open(d.id)),
                      if (!d.isActive)
                        IconButton(icon: const Icon(Icons.delete_outline_rounded), tooltip: 'Supprimer', onPressed: () => n.remove(d.id, deleteFile: done)),
                    ]),
                  );
                },
              ),
      ),
    ]);
  }
}

// =============================================================================== EXTENSIONS
class ExtensionsPanel extends ConsumerWidget {
  const ExtensionsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(engineProvider).extensions;
    final list = ref.watch(extensionsProvider);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
        child: Row(children: [
          Expanded(child: Text('Extensions', style: Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh_rounded), onPressed: () => ref.invalidate(extensionsProvider)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(spacing: 8, runSpacing: 4, children: [
          FilledButton.tonalIcon(
            icon: const Icon(Icons.upload_file_rounded),
            label: Text(api.supportsXpi ? 'Fichier .xpi' : (Platform.isWindows ? 'Archive ZIP Manifest V3' : 'Fichier .json / .js / .zip')),
            onPressed: () => pickAndInstallExtension(context, ref),
          ),
          if (Platform.isWindows)
            FilledButton.tonalIcon(
              icon: const Icon(Icons.folder_open_rounded),
              label: const Text('Dossier Manifest V3'),
              onPressed: () => pickAndInstallWebView2Directory(context, ref),
            ),
          if (api.supportsXpi || Platform.isIOS)
            FilledButton.tonalIcon(
              icon: const Icon(Icons.link_rounded),
              label: const Text('Depuis une URL'),
              onPressed: () => installExtensionFromUrlDialog(context, ref),
            ),
          if (api.supportsXpi)
            OutlinedButton.icon(
              icon: const Icon(Icons.extension_rounded),
              label: const Text('Catalogue Firefox'),
              onPressed: () {
                ref.read(browserProvider.notifier).openTab(url: 'https://addons.mozilla.org/fr/firefox/extensions/');
                Navigator.of(context).maybePop();
              },
            ),
        ]),
      ),
      if (Platform.isAndroid)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text('GeckoView prend en charge les WebExtensions Firefox au format XPI signé, avec gestion native de leurs autorisations.'),
        ),
      if (Platform.isIOS)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text('WKWebView accepte les scripts utilisateurs, les règles de blocage JSON et les archives ZIP contenant uniquement des content_scripts statiques. Les services d’arrière-plan, permissions d’extension, fenêtres contextuelles et API Firefox/Chromium ne sont pas pris en charge.'),
        ),
      if (Platform.isWindows)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text('WebView2 accepte les extensions Chromium Manifest V3 depuis un dossier ou une archive ZIP. Les fichiers CRX et XPI ne sont pas acceptés. Les fenêtres contextuelles et les boutons d’extension ne disposent pas de leur barre d’outils native dans cette intégration.'),
        ),
      Expanded(
        child: list.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (exts) => exts.isEmpty
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text("Aucune extension installée.\nAjoutez uBlock Origin, Dark Reader, Privacy Badger…", textAlign: TextAlign.center)))
              : ListView.builder(
                  itemCount: exts.length,
                  itemBuilder: (_, i) {
                    final e = exts[i];
                    return ListTile(
                      leading: Stack(clipBehavior: Clip.none, children: [
                        e.icon != null
                            ? ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(e.icon!, width: 32, height: 32, errorBuilder: (_, __, ___) => _letter(context, e)))
                            : _letter(context, e),
                        if (e.badgeText.isNotEmpty)
                          Positioned(
                            right: -6,
                            top: -6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(color: Colors.redAccent, borderRadius: BorderRadius.circular(8)),
                              child: Text(e.badgeText, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                            ),
                          ),
                      ]),
                      title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(e.description.isEmpty ? e.version : '${e.version}  ${e.description}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: e.hasPopup && e.enabled ? () => openExtensionPopup(context, ref, e.id, e.name) : null,
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Switch(
                          value: e.enabled,
                          onChanged: e.kind == ExtensionKind.builtin
                              ? null
                              : (v) async {
                                  await api.setEnabled(e.id, v);
                                  ref.invalidate(extensionsProvider);
                                },
                        ),
                        if (e.removable)
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded),
                            tooltip: 'Désinstaller',
                            onPressed: () async {
                              if (await confirmDialog(context, 'Désinstaller', 'Supprimer « ${e.name} » ?', action: 'Désinstaller')) {
                                await api.uninstall(e.id);
                                ref.invalidate(extensionsProvider);
                              }
                            },
                          ),
                      ]),
                    );
                  },
                ),
        ),
      ),
    ]);
  }

  Widget _letter(BuildContext context, ExtensionInfo e) => Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withOpacity(0.2), borderRadius: BorderRadius.circular(6)),
        child: Text(e.name.isEmpty ? '?' : e.name[0].toUpperCase(), style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );
}
