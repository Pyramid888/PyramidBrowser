import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/data/strasse_vault.dart';

void main() {
  test('restores the authenticated backup when the newest sealed file is truncated', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-recovery-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final clear = File('${root.path}/database.db');
    final sealed = File('${root.path}/database.db.pvlt');
    final backup = File('${sealed.path}.bak');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 7 + 11));
    const original = 'authenticated previous database contents';

    await clear.writeAsString(original);
    await StrasseVault.sealFile(
      clearFile: clear,
      sealedFile: sealed,
      purpose: 'recovery-test',
      rootKeyOverride: key,
    );

    await backup.writeAsBytes(await sealed.readAsBytes());
    await sealed.writeAsBytes(<int>[0x50, 0x56, 0x46, 0x49, 0x4c, 0x45]);

    await StrasseVault.restoreFile(
      sealedFile: sealed,
      clearFile: clear,
      purpose: 'recovery-test',
      rootKeyOverride: key,
    );

    expect(await clear.readAsString(), original);
    expect(await backup.exists(), isFalse);
    expect(await File('${clear.path}.restore.tmp').exists(), isFalse);
    key.fillRange(0, key.length, 0);
  });

  test('keeps the previous sealed file until the new file restores successfully', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-backup-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final clear = File('${root.path}/profile.db');
    final sealed = File('${root.path}/profile.db.pvlt');
    final backup = File('${sealed.path}.bak');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));

    await clear.writeAsString('profile data');
    await StrasseVault.sealFile(
      clearFile: clear,
      sealedFile: sealed,
      purpose: 'profile-recovery-test',
      rootKeyOverride: key,
    );
    await backup.writeAsBytes(await sealed.readAsBytes());

    await StrasseVault.restoreFile(
      sealedFile: sealed,
      clearFile: clear,
      purpose: 'profile-recovery-test',
      rootKeyOverride: key,
    );

    expect(await clear.readAsString(), 'profile data');
    expect(await backup.exists(), isFalse);
    key.fillRange(0, key.length, 0);
  });

  test('closes source files and preserves the clear input when sealing cannot create its temporary file', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-seal-failure-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final clear = File('${root.path}/important.db');
    final sealed = File('${root.path}/missing/sealed.db.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    await clear.writeAsString('keep this data');

    await expectLater(
      StrasseVault.sealFile(
        clearFile: clear,
        sealedFile: sealed,
        purpose: 'seal-open-failure',
        rootKeyOverride: key,
      ),
      throwsA(isA<FileSystemException>()),
    );

    expect(await clear.readAsString(), 'keep this data');
    expect(await File('${sealed.path}.tmp').exists(), isFalse);
    key.fillRange(0, key.length, 0);
  });

  test('keeps the sealed source readable when restore cannot create its temporary output', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-restore-failure-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final original = File('${root.path}/source.db');
    final sealed = File('${root.path}/source.db.pvlt');
    final failedClear = File('${root.path}/missing/restore.db');
    final clear = File('${root.path}/restored.db');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 5 + 3));
    await original.writeAsString('restore after a failed destination open');

    await StrasseVault.sealFile(
      clearFile: original,
      sealedFile: sealed,
      purpose: 'restore-open-failure',
      rootKeyOverride: key,
    );

    await expectLater(
      StrasseVault.restoreFile(
        sealedFile: sealed,
        clearFile: failedClear,
        purpose: 'restore-open-failure',
        rootKeyOverride: key,
      ),
      throwsA(isA<FileSystemException>()),
    );

    expect(await sealed.exists(), isTrue);
    expect(await failedClear.exists(), isFalse);
    await StrasseVault.restoreFile(
      sealedFile: sealed,
      clearFile: clear,
      purpose: 'restore-open-failure',
      rootKeyOverride: key,
    );
    expect(await clear.readAsString(), 'restore after a failed destination open');
    key.fillRange(0, key.length, 0);
  });

}
