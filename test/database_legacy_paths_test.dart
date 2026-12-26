import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/data/database.dart';

void main() {
  test('recognizes legacy database files and recovery sidecars', () {
    for (final name in [
      'pyramid.db',
      'pyramid.db.pvlt',
      'pyramid.db.pvlt.bak',
      'pyramid.db.plaintext-migration',
      'pyramid.db.sqlcipher-new',
      'pyramid.db-wal',
      'pyramid.db-shm',
      'pyramid_work.db',
      'pyramid_work.db.pvlt',
      'pyramid_work.db.pvlt.tmp',
      'pyramid_work.db-wal',
      'pyramid_profile-123.db.plaintext-migration',
    ]) {
      expect(AppDatabase.isLegacyDatabaseFileName(name), isTrue, reason: name);
    }
  });

  test('does not classify current Standard or Vault database names as legacy', () {
    for (final name in [
      'strasse-browser-default.db',
      'strasse-vault-default.db',
      'strasse-vault-default.db.pvlt',
      'strasse-browser-profile.db',
      'profile.db',
      'browser.db',
    ]) {
      expect(AppDatabase.isLegacyDatabaseFileName(name), isFalse, reason: name);
    }
  });
}
