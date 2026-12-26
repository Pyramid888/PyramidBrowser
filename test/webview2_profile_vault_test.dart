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
}
