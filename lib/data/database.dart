import 'dart:ffi';
import 'dart:typed_data';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart' as sqlite3_open;
import 'cipher.dart';
import 'pyramid_vault.dart';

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

  AppDatabase(super.e, this.databaseFile, this.sealedDatabaseFile, this.profileId);

  Future<void> closeAndSeal() async {
    await close();
    await PyramidVault.sealFile(
      clearFile: databaseFile,
      sealedFile: sealedDatabaseFile,
      purpose: 'drift-database-$profileId',
    );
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

  static Future<AppDatabase> open(Uint8List key, {String profile = 'default'}) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, profile == 'default' ? 'pyramid.db' : 'pyramid_$profile.db'));
    final sealedFile = File('${file.path}.pvlt');
    await PyramidVault.restoreFile(
      sealedFile: sealedFile,
      clearFile: file,
      purpose: 'drift-database-$profile',
    );
    final hex = KeyVault.hex(key);
    final executor = NativeDatabase.createInBackground(
      file,
      isolateSetup: () async {
        if (Platform.isAndroid) {
          await applyWorkaroundToOpenSqlCipherOnOldAndroidVersions();
          sqlite3_open.open.overrideFor(sqlite3_open.OperatingSystem.android, openCipherOnAndroid);
        }
        if (Platform.isWindows) {
          sqlite3_open.open.overrideFor(sqlite3_open.OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
        }
      },
      setup: (rawDb) {
        if (Platform.isAndroid || Platform.isIOS) {
          rawDb.execute("PRAGMA key = \"x'$hex'\";");
          rawDb.execute('PRAGMA cipher_memory_security = ON;');
        }
        rawDb.execute('PRAGMA journal_mode = DELETE;');
        rawDb.execute('PRAGMA secure_delete = ON;');
        rawDb.execute('PRAGMA temp_store = MEMORY;');
      },
    );
    return AppDatabase(executor, file, sealedFile, profile);
  }
}
