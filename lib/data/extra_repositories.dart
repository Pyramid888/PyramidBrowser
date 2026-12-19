import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'cipher.dart';
import 'database.dart';

class PasswordItem {
  final int id;
  final String site;
  final String username;
  final String password;
  final DateTime updatedAt;
  const PasswordItem(this.id, this.site, this.username, this.password, this.updatedAt);
}

class PasswordRepository {
  final AppDatabase db;
  final FieldCipher c;
  PasswordRepository(this.db, this.c);

  PasswordItem _m(PasswordRow r) => PasswordItem(r.id, c.decrypt(r.site), c.decrypt(r.username), c.decrypt(r.password), r.updatedAt);

  Future<List<PasswordItem>> all() async {
    final rows = await (db.select(db.passwordRows)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final l = rows.map(_m).toList();
    l.sort((a, b) => a.site.compareTo(b.site));
    return l;
  }

  Future<List<PasswordItem>> forSite(String origin) async => (await all()).where((p) => p.site == origin).toList();

  Future<void> save(String site, String username, String password) async {
    for (final p in await all()) {
      if (p.site == site && p.username == username) {
        await (db.update(db.passwordRows)..where((t) => t.id.equals(p.id))).write(PasswordRowsCompanion(
          password: Value(c.encrypt(password)),
          updatedAt: Value(DateTime.now()),
        ));
        return;
      }
    }
    await db.into(db.passwordRows).insert(PasswordRowsCompanion.insert(
          site: c.encrypt(site),
          username: c.encrypt(username),
          password: c.encrypt(password),
          updatedAt: DateTime.now(),
        ));
  }

  Future<void> delete(int id) => (db.delete(db.passwordRows)..where((t) => t.id.equals(id))).go();
  Future<void> clear() => db.delete(db.passwordRows).go();
}

class AutofillItem {
  final int id;
  final String kind;
  final String label;
  final Map<String, String> data;
  const AutofillItem(this.id, this.kind, this.label, this.data);
}

class AutofillRepository {
  final AppDatabase db;
  final FieldCipher c;
  AutofillRepository(this.db, this.c);

  AutofillItem _m(AutofillRow r) {
    Map<String, String> d = {};
    try {
      d = Map<String, String>.from(jsonDecode(c.decrypt(r.data)) as Map);
    } catch (_) {}
    return AutofillItem(r.id, r.kind, c.decrypt(r.label), d);
  }

  Future<List<AutofillItem>> all([String? kind]) async {
    final rows = await db.select(db.autofillRows).get();
    return rows.map(_m).where((a) => kind == null || a.kind == kind).toList();
  }

  Future<void> save(String kind, String label, Map<String, String> data, {int? id}) async {
    final enc = AutofillRowsCompanion(kind: Value(kind), label: Value(c.encrypt(label)), data: Value(c.encrypt(jsonEncode(data))));
    if (id == null) {
      await db.into(db.autofillRows).insert(enc);
    } else {
      await (db.update(db.autofillRows)..where((t) => t.id.equals(id))).write(enc);
    }
  }

  Future<void> delete(int id) => (db.delete(db.autofillRows)..where((t) => t.id.equals(id))).go();
}

class CollectionItem {
  final int id;
  final int collectionId;
  final String kind;
  final String title;
  final String content;
  final DateTime createdAt;
  const CollectionItem(this.id, this.collectionId, this.kind, this.title, this.content, this.createdAt);
}

class CollectionInfo {
  final int id;
  final String name;
  final int color;
  final int count;
  const CollectionInfo(this.id, this.name, this.color, this.count);
}

class CollectionRepository {
  final AppDatabase db;
  final FieldCipher c;
  CollectionRepository(this.db, this.c);

  Future<List<CollectionInfo>> collections() async {
    final rows = await (db.select(db.collectionRows)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();
    final items = await db.select(db.collectionItemRows).get();
    return [for (final r in rows) CollectionInfo(r.id, c.decrypt(r.name), r.color, items.where((i) => i.collectionId == r.id).length)];
  }

  Future<int> create(String name, {int color = 0xFF6B3FE0}) =>
      db.into(db.collectionRows).insert(CollectionRowsCompanion.insert(name: c.encrypt(name), color: Value(color), createdAt: DateTime.now()));

  Future<void> rename(int id, String name) =>
      (db.update(db.collectionRows)..where((t) => t.id.equals(id))).write(CollectionRowsCompanion(name: Value(c.encrypt(name))));

  Future<void> deleteCollection(int id) async {
    await (db.delete(db.collectionItemRows)..where((t) => t.collectionId.equals(id))).go();
    await (db.delete(db.collectionRows)..where((t) => t.id.equals(id))).go();
  }

  Future<List<CollectionItem>> items(int collectionId) async {
    final rows = await (db.select(db.collectionItemRows)
          ..where((t) => t.collectionId.equals(collectionId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    return rows.map((r) => CollectionItem(r.id, r.collectionId, r.kind, c.decrypt(r.title), c.decrypt(r.content), r.createdAt)).toList();
  }

  Future<void> addItem(int collectionId, String kind, String title, String content) =>
      db.into(db.collectionItemRows).insert(CollectionItemRowsCompanion.insert(
            collectionId: collectionId,
            kind: kind,
            title: Value(c.encrypt(title)),
            content: c.encrypt(content),
            createdAt: DateTime.now(),
          ));

  Future<void> deleteItem(int id) => (db.delete(db.collectionItemRows)..where((t) => t.id.equals(id))).go();
}

class NoteItem {
  final int id;
  final String title;
  final String body;
  final DateTime updatedAt;
  const NoteItem(this.id, this.title, this.body, this.updatedAt);
}

class NoteRepository {
  final AppDatabase db;
  final FieldCipher c;
  NoteRepository(this.db, this.c);

  Future<List<NoteItem>> all() async {
    final rows = await (db.select(db.noteRows)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).get();
    return rows.map((r) => NoteItem(r.id, c.decrypt(r.title), c.decrypt(r.body), r.updatedAt)).toList();
  }

  Future<int> save({int? id, required String title, required String body}) async {
    final comp = NoteRowsCompanion(title: Value(c.encrypt(title)), body: Value(c.encrypt(body)), updatedAt: Value(DateTime.now()));
    if (id == null) return db.into(db.noteRows).insert(comp);
    await (db.update(db.noteRows)..where((t) => t.id.equals(id))).write(comp);
    return id;
  }

  Future<void> delete(int id) => (db.delete(db.noteRows)..where((t) => t.id.equals(id))).go();
}

class WebAppItem {
  final int id;
  final String name;
  final String url;
  const WebAppItem(this.id, this.name, this.url);
}

class WebAppRepository {
  final AppDatabase db;
  final FieldCipher c;
  WebAppRepository(this.db, this.c);

  Future<List<WebAppItem>> all() async => (await db.select(db.webAppRows).get())
      .map((r) => WebAppItem(r.id, c.decrypt(r.name), c.decrypt(r.url)))
      .toList();

  Future<void> add(String name, String url) async {
    for (final a in await all()) {
      if (a.url == url) return;
    }
    await db.into(db.webAppRows).insert(WebAppRowsCompanion.insert(name: c.encrypt(name), url: c.encrypt(url), createdAt: DateTime.now()));
  }

  Future<void> delete(int id) => (db.delete(db.webAppRows)..where((t) => t.id.equals(id))).go();
}

class SitePermission {
  final String host;
  final String type;
  final String value;
  const SitePermission(this.host, this.type, this.value);
}

class PermissionRepository {
  final AppDatabase db;
  final FieldCipher c;
  PermissionRepository(this.db, this.c);

  Future<List<SitePermission>> all() async =>
      (await db.select(db.sitePermRows).get())
          .map((r) => SitePermission(c.decrypt(r.host), c.decrypt(r.type), c.decrypt(r.value)))
          .toList()
        ..sort((a, b) => a.host.compareTo(b.host));

  Future<void> set(String host, String type, String value) async {
    final rows = await db.select(db.sitePermRows).get();
    for (final row in rows) {
      if (c.decrypt(row.host) == host && c.decrypt(row.type) == type) {
        await (db.delete(db.sitePermRows)
              ..where((t) => t.host.equals(row.host) & t.type.equals(row.type)))
            .go();
      }
    }
    if (value != 'ask') {
      await db.into(db.sitePermRows).insert(SitePermRowsCompanion.insert(
            host: c.encrypt(host),
            type: c.encrypt(type),
            value: c.encrypt(value),
          ));
    }
  }

  Future<void> clearHost(String host) async {
    final rows = await db.select(db.sitePermRows).get();
    for (final row in rows) {
      if (c.decrypt(row.host) == host) {
        await (db.delete(db.sitePermRows)..where((t) => t.host.equals(row.host))).go();
      }
    }
  }
  Future<void> clearAll() => db.delete(db.sitePermRows).go();
}
