import 'dart:typed_data';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart' as sqlite3_open;
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'cipher.dart';
import 'strasse_vault.dart';

part 'database.g.dart';

@DataClassName('BookmarkRow')
class BookmarkRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get parentId => integer().nullable()();
  BoolColumn get isFolder => boolean().withDefault(const Constant(false))();
  TextColumn get title => text()();
  TextColumn get url => text().withDefault(const Constant(''))();
  IntColumn get position => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

@DataClassName('HistoryRow')
class HistoryRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get url => text()();
  TextColumn get title => text().withDefault(const Constant(''))();
  DateTimeColumn get visitedAt => dateTime()();
}

@DataClassName('DownloadRow')
class DownloadRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get url => text()();
  TextColumn get fileName => text()();
  TextColumn get savePath => text()();
  IntColumn get totalBytes => integer().withDefault(const Constant(-1))();
  IntColumn get receivedBytes => integer().withDefault(const Constant(0))();
  IntColumn get status => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('BlockStatRow')
class BlockStatRows extends Table {
  TextColumn get day => text()();
  IntColumn get count => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {day};
}

@DataClassName('PasswordRow')
class PasswordRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get site => text()();
  TextColumn get username => text()();
  TextColumn get password => text()();
  DateTimeColumn get updatedAt => dateTime()();
}

@DataClassName('AutofillRow')
class AutofillRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get kind => text()(); // address | card
  TextColumn get label => text()();
  TextColumn get data => text()();
}

@DataClassName('CollectionRow')
class CollectionRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get color => integer().withDefault(const Constant(0xFF6B3FE0))();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('CollectionItemRow')
class CollectionItemRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get collectionId => integer()();
  TextColumn get kind => text()(); // link | text | image
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get content => text()();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('NoteRow')
class NoteRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get body => text().withDefault(const Constant(''))();
  DateTimeColumn get updatedAt => dateTime()();
}

@DataClassName('WebAppRow')
class WebAppRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get url => text()();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('SitePermRow')
class SitePermRows extends Table {
  TextColumn get host => text()();
  TextColumn get type => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {host, type};
}

@DriftDatabase(tables: [
  BookmarkRows,
  HistoryRows,
  DownloadRows,
  BlockStatRows,
  PasswordRows,
  AutofillRows,
  CollectionRows,
  CollectionItemRows,
  NoteRows,
  WebAppRows,
  SitePermRows,
])
class AppDatabase extends _$AppDatabase {
  final File databaseFile;
  final File sealedDatabaseFile;
  final String profileId;
  bool _databaseClosed = false;
  final bool _sealOnClose;

  AppDatabase(super.e, this.databaseFile, this.sealedDatabaseFile, this.profileId, {bool sealOnClose = true}) : _sealOnClose = sealOnClose;

  Future<void> closeAndSeal() async {
    if (!_databaseClosed) {
      await close();
      _databaseClosed = true;
    }
    if (_sealOnClose) {
      await StrasseVault.sealFile(
        clearFile: databaseFile,
        sealedFile: sealedDatabaseFile,
        purpose: 'drift-database-$profileId',
      );
    }
  }

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(passwordRows);
            await m.createTable(autofillRows);
            await m.createTable(collectionRows);
            await m.createTable(collectionItemRows);
            await m.createTable(noteRows);
            await m.createTable(webAppRows);
            await m.createTable(sitePermRows);
          }
        },
      );


  static Future<void> _migratePlaintextDatabase(File file, Uint8List key) async {
    if (!await file.exists()) return;
    final handle = await file.open();
    final header = await handle.read(16);
    await handle.close();
    if (header.length != 16 || String.fromCharCodes(header) != 'SQLite format 3\u0000') return;

    final legacy = File('${file.path}.plaintext-migration');
    final encrypted = File('${file.path}.sqlcipher-new');
    if (await legacy.exists() || await encrypted.exists()) {
      throw StateError('Une migration SQLCipher précédente est incomplète. Les données originales sont conservées.');
    }

    final quote = (String value) => value.replaceAll("'", "''");
    final hex = KeyVault.hex(key);
    sqlite3.Database? source;
    try {
      source = sqlite3.sqlite3.open(file.path);
      final destinationPath = quote(encrypted.path);
      source.execute(
        "ATTACH DATABASE '$destinationPath' AS pyramid_encrypted KEY \"x'$hex'\";",
      );
      source.select("SELECT sqlcipher_export('pyramid_encrypted');");
      source.execute('DETACH DATABASE pyramid_encrypted;');
      source.dispose();
      source = null;

      final verify = sqlite3.sqlite3.open(encrypted.path);
      try {
        verify.execute("PRAGMA key = \"x'$hex'\";");
        if (verify.select('PRAGMA cipher_version;').isEmpty) {
          throw StateError('SQLCipher est indisponible pendant la migration.');
        }
        verify.select('SELECT count(*) FROM sqlite_master;');
      } finally {
        verify.dispose();
      }

      await file.rename(legacy.path);
      try {
        await encrypted.rename(file.path);
        await legacy.delete();
      } catch (_) {
        if (!await file.exists() && await legacy.exists()) {
          await legacy.rename(file.path);
        }
        rethrow;
      }
    } catch (_) {
      source?.dispose();
      if (await encrypted.exists()) await encrypted.delete();
      rethrow;
    }
  }


  static Future<AppDatabase> open(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, profile == 'default' ? 'pyramid.db' : 'pyramid_$profile.db'));
    await StrasseVault.protectPath(dir.path);
    final sealedFile = File('${file.path}.pvlt');
    await StrasseVault.restoreFile(
      sealedFile: sealedFile,
      clearFile: file,
      purpose: 'drift-database-$profile',
    );
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: sealedFile,
      profile: profile,
      sealOnClose: true,
    );
  }


  static bool isLegacyDatabaseFileName(String fileName) {
    final name = p.basename(fileName);
    if (name == 'pyramid.db' ||
        name.startsWith('pyramid.db.') ||
        name.startsWith('pyramid.db-')) {
      return true;
    }
    if (!name.startsWith('pyramid_')) return false;
    final extension = name.indexOf('.db');
    if (extension <= 'pyramid_'.length) return false;
    if (extension + 3 == name.length) return true;
    final suffix = name[extension + 3];
    return suffix == '.' || suffix == '-';
  }

  static Future<bool> hasAnyLegacyDatabase() async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) return false;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && isLegacyDatabaseFileName(entity.path)) {
        return true;
      }
    }
    return false;
  }

  static Future<bool> hasLegacyDatabase({String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, profile == 'default' ? 'pyramid.db' : 'pyramid_$profile.db'));
    final candidates = [
      file,
      File('${file.path}.pvlt'),
      File('${file.path}.pvlt.bak'),
      File('${file.path}.pvlt.tmp'),
      File('${file.path}.plaintext-migration'),
      File('${file.path}.sqlcipher-new'),
      File('${file.path}-wal'),
      File('${file.path}-shm'),
      File('${file.path}-journal'),
    ];
    for (final candidate in candidates) {
      if (await candidate.exists()) return true;
    }
    return false;
  }
  static Future<AppDatabase> openLegacyWithKey(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await StrasseVault.protectPath(dir.path);
    final file = File(p.join(dir.path, profile == 'default' ? 'pyramid.db' : 'pyramid_$profile.db'));
    final sealedFile = File('${file.path}.pvlt');
    await StrasseVault.restoreFile(
      sealedFile: sealedFile,
      clearFile: file,
      purpose: 'drift-database-$profile',
      rootKeyOverride: key,
    );
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: sealedFile,
      profile: 'legacy-$profile',
      sealOnClose: false,
    );
  }

  static Future<AppDatabase> openStandard(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await StrasseVault.protectPath(dir.path);
    final safeProfile = p.basename(profile.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'));
    final file = File(p.join(dir.path, 'strasse-browser-$safeProfile.db'));
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: File('${file.path}.unused'),
      profile: 'standard-$safeProfile',
      sealOnClose: false,
    );
  }

  static Future<AppDatabase> openVault(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await StrasseVault.protectPath(dir.path);
    final safeProfile = p.basename(profile.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'));
    final file = File(p.join(dir.path, 'strasse-vault-$safeProfile.db'));
    final sealedFile = File('${file.path}.pvlt');
    await StrasseVault.restoreFile(
      sealedFile: sealedFile,
      clearFile: file,
      purpose: 'drift-database-vault-$safeProfile',
    );
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: sealedFile,
      profile: 'vault-$safeProfile',
      sealOnClose: true,
    );
  }

  static Future<AppDatabase> _openDatabaseFile(
    Uint8List key, {
    required File file,
    required File sealedFile,
    required String profile,
    required bool sealOnClose,
  }) async {
    final hex = KeyVault.hex(key);
    if (Platform.isWindows) {
      await _migratePlaintextDatabase(file, key);
    }
    final executor = NativeDatabase.createInBackground(
      file,
      isolateSetup: () async {
        if (Platform.isAndroid) {
          await applyWorkaroundToOpenSqlCipherOnOldAndroidVersions();
          sqlite3_open.open.overrideFor(sqlite3_open.OperatingSystem.android, openCipherOnAndroid);
        }
      },
      setup: (rawDb) {
        if (rawDb.select('PRAGMA cipher_version;').isEmpty) {
          throw StateError('SQLCipher n’est pas chargé sur cette plateforme. La base non chiffrée est refusée.');
        }
        rawDb.execute("PRAGMA key = \"x'$hex'\";");
        rawDb.execute('PRAGMA cipher_memory_security = ON;');
        rawDb.select('SELECT count(*) FROM sqlite_master;');
        rawDb.execute('PRAGMA journal_mode = DELETE;');
        rawDb.execute('PRAGMA secure_delete = ON;');
        rawDb.execute('PRAGMA temp_store = MEMORY;');
      },
    );
    return AppDatabase(executor, file, sealedFile, profile, sealOnClose: sealOnClose);
  }
}
).hasMatch(name);
  }

  static Future<bool> hasAnyLegacyDatabase() async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) return false;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && isLegacyDatabaseFileName(entity.path)) {
        return true;
      }
    }
    return false;
  }

  static Future<bool> hasLegacyDatabase({String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, profile == 'default' ? 'pyramid.db' : 'pyramid_$profile.db'));
    final candidates = [
      file,
      File('${file.path}.pvlt'),
      File('${file.path}.pvlt.bak'),
      File('${file.path}.pvlt.tmp'),
      File('${file.path}.plaintext-migration'),
      File('${file.path}.sqlcipher-new'),
      File('${file.path}-wal'),
      File('${file.path}-shm'),
      File('${file.path}-journal'),
    ];
    for (final candidate in candidates) {
      if (await candidate.exists()) return true;
    }
    return false;
  }

  static Future<AppDatabase> openLegacyWithKey(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await StrasseVault.protectPath(dir.path);
    final file = File(p.join(dir.path, profile == 'default' ? 'pyramid.db' : 'pyramid_$profile.db'));
    final sealedFile = File('${file.path}.pvlt');
    await StrasseVault.restoreFile(
      sealedFile: sealedFile,
      clearFile: file,
      purpose: 'drift-database-$profile',
      rootKeyOverride: key,
    );
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: sealedFile,
      profile: 'legacy-$profile',
      sealOnClose: false,
    );
  }

  static Future<AppDatabase> openStandard(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await StrasseVault.protectPath(dir.path);
    final safeProfile = p.basename(profile.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'));
    final file = File(p.join(dir.path, 'strasse-browser-$safeProfile.db'));
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: File('${file.path}.unused'),
      profile: 'standard-$safeProfile',
      sealOnClose: false,
    );
  }

  static Future<AppDatabase> openVault(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await StrasseVault.protectPath(dir.path);
    final safeProfile = p.basename(profile.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'));
    final file = File(p.join(dir.path, 'strasse-vault-$safeProfile.db'));
    final sealedFile = File('${file.path}.pvlt');
    await StrasseVault.restoreFile(
      sealedFile: sealedFile,
      clearFile: file,
      purpose: 'drift-database-vault-$safeProfile',
    );
    return _openDatabaseFile(
      key,
      file: file,
      sealedFile: sealedFile,
      profile: 'vault-$safeProfile',
      sealOnClose: true,
    );
  }

  static Future<AppDatabase> _openDatabaseFile(
    Uint8List key, {
    required File file,
    required File sealedFile,
    required String profile,
    required bool sealOnClose,
  }) async {
    final hex = KeyVault.hex(key);
    if (Platform.isWindows) {
      await _migratePlaintextDatabase(file, key);
    }
    final executor = NativeDatabase.createInBackground(
      file,
      isolateSetup: () async {
        if (Platform.isAndroid) {
          await applyWorkaroundToOpenSqlCipherOnOldAndroidVersions();
          sqlite3_open.open.overrideFor(sqlite3_open.OperatingSystem.android, openCipherOnAndroid);
        }
      },
      setup: (rawDb) {
        if (rawDb.select('PRAGMA cipher_version;').isEmpty) {
          throw StateError('SQLCipher n’est pas chargé sur cette plateforme. La base non chiffrée est refusée.');
        }
        rawDb.execute("PRAGMA key = \"x'$hex'\";");
        rawDb.execute('PRAGMA cipher_memory_security = ON;');
        rawDb.select('SELECT count(*) FROM sqlite_master;');
        rawDb.execute('PRAGMA journal_mode = DELETE;');
        rawDb.execute('PRAGMA secure_delete = ON;');
        rawDb.execute('PRAGMA temp_store = MEMORY;');
      },
    );
    return AppDatabase(executor, file, sealedFile, profile, sealOnClose: sealOnClose);
  }
}
