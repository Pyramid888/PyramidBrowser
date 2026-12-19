import 'package:drift/drift.dart' hide Column;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import '../core/utils.dart';
import 'cipher.dart';
import 'database.dart';
import 'models.dart';

class BookmarkRepository {
  final AppDatabase db;
  final FieldCipher cipher;
  BookmarkRepository(this.db, this.cipher);

  BookmarkItem _map(BookmarkRow r) => BookmarkItem(
        id: r.id,
        parentId: r.parentId,
        isFolder: r.isFolder,
        title: cipher.decrypt(r.title),
        url: cipher.decrypt(r.url),
        position: r.position,
      );

  Future<List<BookmarkItem>> children(int? parentId) async {
    final q = db.select(db.bookmarkRows)
      ..where((t) => parentId == null ? t.parentId.isNull() : t.parentId.equals(parentId))
      ..orderBy([(t) => OrderingTerm.asc(t.position), (t) => OrderingTerm.asc(t.id)]);
    return (await q.get()).map(_map).toList();
  }

  Future<List<BookmarkItem>> all() async => (await db.select(db.bookmarkRows).get()).map(_map).toList();

  Future<List<BookmarkItem>> folders() async =>
      (await all()).where((b) => b.isFolder).toList();

  Future<BookmarkItem?> findByUrl(String url) async {
    for (final b in await all()) {
      if (!b.isFolder && b.url == url) return b;
    }
    return null;
  }

  Future<int> add({required String title, required String url, int? parentId}) async {
    final pos = (await children(parentId)).length;
    return db.into(db.bookmarkRows).insert(BookmarkRowsCompanion.insert(
          title: cipher.encrypt(title.isEmpty ? url : title),
          url: Value(cipher.encrypt(url)),
          parentId: Value(parentId),
          position: Value(pos),
        ));
  }

  Future<int> addFolder(String title, {int? parentId}) async {
    final pos = (await children(parentId)).length;
    return db.into(db.bookmarkRows).insert(BookmarkRowsCompanion.insert(
          title: cipher.encrypt(title),
          isFolder: const Value(true),
          parentId: Value(parentId),
          position: Value(pos),
        ));
  }

  Future<void> update(int id, {String? title, String? url, int? parentId, bool moveToRoot = false}) async {
    await (db.update(db.bookmarkRows)..where((t) => t.id.equals(id))).write(BookmarkRowsCompanion(
      title: title == null ? const Value.absent() : Value(cipher.encrypt(title)),
      url: url == null ? const Value.absent() : Value(cipher.encrypt(url)),
      parentId: moveToRoot ? const Value(null) : (parentId == null ? const Value.absent() : Value(parentId)),
    ));
  }

  Future<void> delete(int id) async {
    for (final c in await children(id)) {
      await delete(c.id);
    }
    await (db.delete(db.bookmarkRows)..where((t) => t.id.equals(id))).go();
  }

  Future<bool> toggle(String title, String url) async {
    final existing = await findByUrl(url);
    if (existing != null) {
      await delete(existing.id);
      return false;
    }
    await add(title: title, url: url);
    return true;
  }

  Future<void> clear() => db.delete(db.bookmarkRows).go();

  /// Export au format Netscape Bookmark File (Chrome / Firefox / Edge).
  Future<String> exportHtml() async {
    final all = await this.all();
    String esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
    final b = StringBuffer()
      ..writeln('<!DOCTYPE NETSCAPE-Bookmark-file-1>')
      ..writeln('<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">')
      ..writeln('<TITLE>Bookmarks</TITLE>')
      ..writeln('<H1>Bookmarks</H1>')
      ..writeln('<DL><p>');
    void walk(int? parent, int depth) {
      final pad = '    ' * depth;
      final items = all.where((x) => x.parentId == parent).toList()
        ..sort((a, c) => a.position.compareTo(c.position));
      for (final it in items) {
        if (it.isFolder) {
          b.writeln('$pad<DT><H3>${esc(it.title)}</H3>');
          b.writeln('$pad<DL><p>');
          walk(it.id, depth + 1);
          b.writeln('$pad</DL><p>');
        } else {
          b.writeln('$pad<DT><A HREF="${esc(it.url)}">${esc(it.title)}</A>');
        }
      }
    }

    walk(null, 1);
    b.writeln('</DL><p>');
    return b.toString();
  }

  /// Import d'un fichier HTML de favoris standard. Retourne le nombre d'éléments importés.
  Future<int> importHtml(String content) async {
    final doc = html_parser.parse(content);
    int depthOf(dom.Element e) {
      var d = 0;
      dom.Element? cur = e.parent;
      while (cur != null) {
        if (cur.localName == 'dl') d++;
        cur = cur.parent;
      }
      return d;
    }

    final folderAtDepth = <int, int?>{1: null};
    var count = 0;
    for (final el in doc.querySelectorAll('h3, a')) {
      final d = depthOf(el);
      final parent = folderAtDepth[d];
      if (el.localName == 'h3') {
        final id = await addFolder(el.text.trim().isEmpty ? 'Dossier' : el.text.trim(), parentId: parent);
        folderAtDepth[d + 1] = id;
        count++;
      } else {
        final href = el.attributes['href'] ?? '';
        if (href.startsWith('http') || href.startsWith('ftp')) {
          await add(title: el.text.trim(), url: href, parentId: parent);
          count++;
        }
      }
    }
    return count;
  }
}

class HistoryRepository {
  final AppDatabase db;
  final FieldCipher cipher;
  HistoryRepository(this.db, this.cipher);

  HistoryItem _map(HistoryRow r) =>
      HistoryItem(id: r.id, url: cipher.decrypt(r.url), title: cipher.decrypt(r.title), visitedAt: r.visitedAt);

  Future<void> add(String url, String title) async {
    await db.into(db.historyRows).insert(HistoryRowsCompanion.insert(
          url: cipher.encrypt(url),
          title: Value(cipher.encrypt(title)),
          visitedAt: DateTime.now(),
        ));
  }

  Future<void> updateTitle(String url, String title) async {
    if (title.isEmpty) return;
    final rows = await (db.select(db.historyRows)
          ..orderBy([(t) => OrderingTerm.desc(t.visitedAt)])
          ..limit(5))
        .get();
    for (final r in rows) {
      if (cipher.decrypt(r.url) == url) {
        await (db.update(db.historyRows)..where((t) => t.id.equals(r.id)))
            .write(HistoryRowsCompanion(title: Value(cipher.encrypt(title))));
        return;
      }
    }
  }

  Future<List<HistoryItem>> search(String query, {int limit = 2000}) async {
    final rows = await (db.select(db.historyRows)
          ..orderBy([(t) => OrderingTerm.desc(t.visitedAt)])
          ..limit(limit))
        .get();
    final items = rows.map(_map).toList();
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return items;
    return items.where((h) => h.url.toLowerCase().contains(q) || h.title.toLowerCase().contains(q)).toList();
  }

  Future<Map<String, List<HistoryItem>>> grouped(String query) async {
    final out = <String, List<HistoryItem>>{};
    for (final h in await search(query)) {
      out.putIfAbsent(dayLabel(h.visitedAt), () => []).add(h);
    }
    return out;
  }

  Future<void> delete(int id) => (db.delete(db.historyRows)..where((t) => t.id.equals(id))).go();
  Future<void> clear() => db.delete(db.historyRows).go();
}

class DownloadRepository {
  final AppDatabase db;
  final FieldCipher cipher;
  DownloadRepository(this.db, this.cipher);

  DownloadItem _map(DownloadRow r) => DownloadItem(
        id: r.id,
        url: cipher.decrypt(r.url),
        fileName: cipher.decrypt(r.fileName),
        savePath: cipher.decrypt(r.savePath),
        totalBytes: r.totalBytes,
        receivedBytes: r.receivedBytes,
        status: DownloadStatus.values[r.status.clamp(0, DownloadStatus.values.length - 1)],
        createdAt: r.createdAt,
      );

  Future<List<DownloadItem>> all() async {
    final rows = await (db.select(db.downloadRows)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();
    return rows.map(_map).toList();
  }

  Future<int> insert(String url, String fileName, String savePath) => db.into(db.downloadRows).insert(
        DownloadRowsCompanion.insert(url: cipher.encrypt(url), fileName: cipher.encrypt(fileName), savePath: cipher.encrypt(savePath), createdAt: DateTime.now()),
      );

  Future<void> save(DownloadItem d) =>
      (db.update(db.downloadRows)..where((t) => t.id.equals(d.id))).write(DownloadRowsCompanion(
        fileName: Value(cipher.encrypt(d.fileName)),
        savePath: Value(cipher.encrypt(d.savePath)),
        totalBytes: Value(d.totalBytes),
        receivedBytes: Value(d.receivedBytes),
        status: Value(d.status.index),
      ));

  Future<void> delete(int id) => (db.delete(db.downloadRows)..where((t) => t.id.equals(id))).go();
  Future<void> clear() => db.delete(db.downloadRows).go();
}

class StatsRepository {
  final AppDatabase db;
  StatsRepository(this.db);

  String _key(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> add(int n) async {
    if (n <= 0) return;
    final k = _key(DateTime.now());
    await db.customStatement(
      'INSERT INTO block_stat_rows (day, count) VALUES (?, ?) ON CONFLICT(day) DO UPDATE SET count = count + excluded.count',
      [k, n],
    );
  }

  Future<BlockStats> load() async {
    final rows = await db.select(db.blockStatRows).get();
    final map = {for (final r in rows) r.day: r.count};
    final now = DateTime.now();
    final week = <int>[];
    for (var i = 6; i >= 0; i--) {
      week.add(map[_key(now.subtract(Duration(days: i)))] ?? 0);
    }
    return BlockStats(today: week.last, total: rows.fold<int>(0, (a, r) => a + r.count), week: week);
  }

  Future<void> clear() => db.delete(db.blockStatRows).go();
}
