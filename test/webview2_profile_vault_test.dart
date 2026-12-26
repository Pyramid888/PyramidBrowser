import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/engine/windows/webview2_profile_vault.dart';

void main() {
  test('recovers sealed data after an interrupted profile write', () async {
    final root = await Directory.systemTemp.createTemp('strasse-profile-vault-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final profile = Directory('${root.path}/profile');
    final vaultFile = File('${root.path}/profile.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 5 + 9));
    final vault = WebView2ProfileVault(
      profileDirectory: profile,
      vaultFile: vaultFile,
      masterKey: Uint8List.fromList(key),
    );

    await profile.create(recursive: true);
    await File('${profile.path}/History').writeAsString('session-one');
    await vault.seal();
    expect(await profile.exists(), isFalse);
    expect(await vaultFile.exists(), isTrue);

    await File('${vaultFile.path}.bak').writeAsBytes(await vaultFile.readAsBytes());
    await vaultFile.writeAsBytes(utf8.encode('truncated-profile'));
    await File('${vaultFile.path}.tmp').writeAsBytes(utf8.encode('unfinished-profile'));

    await vault.restore();
    expect(await File('${profile.path}/History').readAsString(), 'session-one');
    expect(await File('${vaultFile.path}.bak').exists(), isFalse);
    expect(await File('${vaultFile.path}.tmp').exists(), isFalse);

    await File('${profile.path}/History').writeAsString('after-crash');
    await vault.restore();
    expect(await File('${profile.path}/History').readAsString(), 'after-crash');
    vault.dispose();
  });

  test('discards interrupted extraction and directory cleanup before restoring the complete profile', () async {
    final root = await Directory.systemTemp.createTemp('strasse-profile-atomic-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final profile = Directory('${root.path}/profile');
    final vaultFile = File('${root.path}/profile.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 9 + 1));
    final vault = WebView2ProfileVault(
      profileDirectory: profile,
      vaultFile: vaultFile,
      masterKey: Uint8List.fromList(key),
    );

    await profile.create(recursive: true);
    await File('${profile.path}/History').writeAsString('complete-profile');
    await vault.seal();

    final interrupted = Directory('${profile.path}.restore.tmp');
    await interrupted.create(recursive: true);
    await File('${interrupted.path}/History').writeAsString('partial-profile');
    final interruptedDelete = Directory('${profile.path}.sealed.tmp');
    await interruptedDelete.create(recursive: true);
    await File('${interruptedDelete.path}/History').writeAsString('partially-deleted-profile');

    await vault.restore();

    expect(await File('${profile.path}/History').readAsString(), 'complete-profile');
    expect(await interrupted.exists(), isFalse);
    expect(await interruptedDelete.exists(), isFalse);
    vault.dispose();
    key.fillRange(0, key.length, 0);
  });

}
