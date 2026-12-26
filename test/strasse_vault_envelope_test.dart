import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/data/vault_envelope.dart';
import 'package:strasse_browser/data/vault_envelope_file_store.dart';

void main() {
  final codec = VaultEnvelopeCodec(memoryKiB: 4096, iterations: 1, parallelism: 1);
  final masterKey = Uint8List.fromList(List<int>.generate(32, (i) => i * 7 + 3));
  final deviceSecret = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));

  test('v2 envelope unlocks repeatedly without changing the wrapped key', () async {
    const phrase = 'correct horse battery staple';
    final document = await codec.wrapMasterKey(
      masterKey,
      phrase,
      deviceSecret: deviceSecret,
    );
    expect(document['format'], 'PyramidVault');
    expect(document['version'], 2);

    for (var attempt = 0; attempt < 3; attempt++) {
      final opened = await codec.unwrapMasterKey(
        Map<String, dynamic>.from(document),
        phrase,
        deviceSecret: deviceSecret,
      );
      expect(opened.version, 2);
      expect(opened.masterKey, masterKey);
      opened.masterKey.fillRange(0, opened.masterKey.length, 0);
    }

    expect(document['ciphertext'], isNot(base64Encode(masterKey)));
  });

  test('wrong phrase is rejected and a later correct unlock still works', () async {
    const phrase = 'correct horse battery staple';
    final document = await codec.wrapMasterKey(
      masterKey,
      phrase,
      deviceSecret: deviceSecret,
    );

    final originalDocument = jsonEncode(document);
    for (final incorrectPhrase in [
      'incorrect horse battery staple',
      'correct horse battery staplé',
    ]) {
      await expectLater(
        codec.unwrapMasterKey(
          Map<String, dynamic>.from(document),
          incorrectPhrase,
          deviceSecret: deviceSecret,
        ),
        throwsA(anything),
      );
      expect(jsonEncode(document), originalDocument);
    }

    final opened = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(document),
      phrase,
      deviceSecret: deviceSecret,
    );
    expect(opened.masterKey, masterKey);
    opened.masterKey.fillRange(0, opened.masterKey.length, 0);
    expect(document['version'], 2);
  });

  test('v1 envelopes remain readable and can be rewrapped as v2', () async {
    const phrase = 'legacy phrase kept for migration';
    final legacy = await codec.wrapMasterKey(
      masterKey,
      phrase,
      deviceSecret: null,
      version: 1,
    );
    final opened = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(legacy),
      phrase,
      deviceSecret: null,
    );
    expect(opened.version, 1);
    expect(opened.masterKey, masterKey);

    final migrated = await codec.wrapMasterKey(
      opened.masterKey,
      phrase,
      deviceSecret: deviceSecret,
    );
    expect(migrated['version'], 2);
    final check = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(migrated),
      phrase,
      deviceSecret: deviceSecret,
    );
    expect(check.masterKey, masterKey);
    opened.masterKey.fillRange(0, opened.masterKey.length, 0);
    check.masterKey.fillRange(0, check.masterKey.length, 0);
  });


  test('stored Argon2id parameters remain usable across codec defaults', () async {
    const phrase = 'compatible phrase across parameter revisions';
    final olderCodec = VaultEnvelopeCodec(
      memoryKiB: 8192,
      iterations: 2,
      parallelism: 1,
    );
    final document = await olderCodec.wrapMasterKey(
      masterKey,
      phrase,
      deviceSecret: deviceSecret,
    );

    final currentCodec = VaultEnvelopeCodec(
      memoryKiB: 4096,
      iterations: 1,
      parallelism: 1,
    );
    final opened = await currentCodec.unwrapMasterKey(
      Map<String, dynamic>.from(document),
      phrase,
      deviceSecret: deviceSecret,
    );
    expect(opened.masterKey, masterKey);
    opened.masterKey.fillRange(0, opened.masterKey.length, 0);
  });

  test('malformed base64 and invalid envelope sizes are rejected', () async {
    final document = await codec.wrapMasterKey(
      masterKey,
      'correct horse battery staple',
      deviceSecret: deviceSecret,
    );
    final broken = Map<String, dynamic>.from(document)..['nonce'] = 'not-base64!';
    await expectLater(
      codec.unwrapMasterKey(broken, 'correct horse battery staple', deviceSecret: deviceSecret),
      throwsA(anything),
    );

    final short = Map<String, dynamic>.from(document)..['mac'] = base64Encode(<int>[1, 2, 3]);
    await expectLater(
      codec.unwrapMasterKey(short, 'correct horse battery staple', deviceSecret: deviceSecret),
      throwsA(anything),
    );
  });

  test('passphrase rotation preserves the root key and invalidates the previous phrase', () async {
    const currentPhrase = 'old phrase for a vault rotation test';
    const nextPhrase = 'new phrase for a vault rotation test';
    final initial = await codec.wrapMasterKey(
      masterKey,
      currentPhrase,
      deviceSecret: deviceSecret,
    );

    final opened = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(initial),
      currentPhrase,
      deviceSecret: deviceSecret,
    );
    final rotated = await codec.wrapMasterKey(
      opened.masterKey,
      nextPhrase,
      deviceSecret: deviceSecret,
    );

    await expectLater(
      codec.unwrapMasterKey(
        Map<String, dynamic>.from(rotated),
        currentPhrase,
        deviceSecret: deviceSecret,
      ),
      throwsA(anything),
    );

    final check = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(rotated),
      nextPhrase,
      deviceSecret: deviceSecret,
    );
    expect(check.masterKey, masterKey);

    opened.masterKey.fillRange(0, opened.masterKey.length, 0);
    check.masterKey.fillRange(0, check.masterKey.length, 0);
  });

  
  test('Unicode passphrases remain stable across concurrent Isolate derivations', () async {
    const phrase = 'Pāsswörd sécurisé 🔐 café';
    final document = await codec.wrapMasterKey(
      masterKey,
      phrase,
      deviceSecret: deviceSecret,
    );
    final snapshot = jsonEncode(document);
    final opened = await Future.wait(
      List<Future<UnwrappedVaultEnvelope>>.generate(
        3,
        (_) => codec.unwrapMasterKey(
          Map<String, dynamic>.from(document),
          phrase,
          deviceSecret: deviceSecret,
        ),
      ),
    );

    for (final result in opened) {
      expect(result.masterKey, masterKey);
      expect(result.version, 2);
      result.masterKey.fillRange(0, result.masterKey.length, 0);
    }
    expect(jsonEncode(document), snapshot);
  });

  test('keeps the previous envelope until a later authenticated unlock', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-envelope-store-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final file = File('${root.path}/strasse-vault.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 7 + 3));
    final device = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    const previousPhrase = 'previous envelope phrase';
    const nextPhrase = 'rotated envelope phrase';

    final previous = await codec.wrapMasterKey(
      key,
      previousPhrase,
      deviceSecret: device,
    );
    final previousBytes = jsonEncode(previous);
    await file.writeAsString(previousBytes);

    final next = await codec.wrapMasterKey(
      key,
      nextPhrase,
      deviceSecret: device,
    );
    final store = VaultEnvelopeFileStore(
      file: file,
      codec: codec,
      protectPath: (_) async {},
    );

    await store.writeAndVerify(
      next,
      passphrase: nextPhrase,
      deviceSecret: device,
      masterKey: key,
    );

    expect(await file.exists(), isTrue);
    expect(await store.backupFile.exists(), isTrue);
    expect(await store.backupFile.readAsString(), previousBytes);
    expect(await store.verifiedFile.exists(), isTrue);
    expect(await store.verifiedFile.readAsString(), await file.readAsString());
    expect(jsonDecode(await file.readAsString())['version'], 2);

    final current = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map),
      nextPhrase,
      deviceSecret: device,
    );
    expect(current.masterKey, key);
    current.masterKey.fillRange(0, current.masterKey.length, 0);

    await store.acknowledgeSuccessfulUnlock();
    expect(await store.backupFile.exists(), isFalse);
    expect(await store.verifiedFile.exists(), isFalse);

    key.fillRange(0, key.length, 0);
    device.fillRange(0, device.length, 0);
  });

  test('does not replace the primary envelope when verification fails', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-envelope-failure-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final file = File('${root.path}/strasse-vault.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final wrongKey = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    final device = Uint8List.fromList(List<int>.generate(32, (i) => i * 3 + 9));
    const phrase = 'stable original vault phrase';

    final original = await codec.wrapMasterKey(
      key,
      phrase,
      deviceSecret: device,
    );
    final originalBytes = jsonEncode(original);
    await file.writeAsString(originalBytes);

    final invalidReplacement = await codec.wrapMasterKey(
      wrongKey,
      phrase,
      deviceSecret: device,
    );
    final store = VaultEnvelopeFileStore(
      file: file,
      codec: codec,
      protectPath: (_) async {},
    );

    await expectLater(
      store.writeAndVerify(
        invalidReplacement,
        passphrase: phrase,
        deviceSecret: device,
        masterKey: key,
      ),
      throwsA(anything),
    );

    expect(await file.readAsString(), originalBytes);
    expect(await store.backupFile.exists(), isFalse);
    expect(await store.verifiedFile.exists(), isFalse);
    expect(await store.temporaryFile.exists(), isFalse);

    key.fillRange(0, key.length, 0);
    wrongKey.fillRange(0, wrongKey.length, 0);
    device.fillRange(0, device.length, 0);
  });

  test('restores a readable previous envelope after a truncated replacement', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-envelope-restore-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final file = File('${root.path}/strasse-vault.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => 31 - i));
    final device = Uint8List.fromList(List<int>.generate(32, (i) => i + 17));
    final previous = await codec.wrapMasterKey(
      key,
      'recoverable vault phrase',
      deviceSecret: device,
    );
    final previousBytes = jsonEncode(previous);
    await file.writeAsString('{"interrupted":');

    final store = VaultEnvelopeFileStore(
      file: file,
      codec: codec,
      protectPath: (_) async {},
    );
    await store.backupFile.writeAsString(previousBytes);
    await store.recover();

    expect(await file.readAsString(), previousBytes);
    expect(await store.backupFile.exists(), isFalse);

    key.fillRange(0, key.length, 0);
    device.fillRange(0, device.length, 0);
  });

  test('repairs a readable but unauthenticated primary from its verified copy', () async {
    final root = await Directory.systemTemp.createTemp('strasse-vault-envelope-auth-recovery-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final file = File('${root.path}/strasse-vault.pvlt');
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 7 + 11));
    final device = Uint8List.fromList(List<int>.generate(32, (i) => 200 - i));
    const oldPhrase = 'previous vault passphrase';
    const newPhrase = 'new vault passphrase after rotation';

    final previous = await codec.wrapMasterKey(key, oldPhrase, deviceSecret: device);
    await file.writeAsString(jsonEncode(previous));

    final next = await codec.wrapMasterKey(key, newPhrase, deviceSecret: device);
    final store = VaultEnvelopeFileStore(
      file: file,
      codec: codec,
      protectPath: (_) async {},
    );
    await store.writeAndVerify(
      next,
      passphrase: newPhrase,
      deviceSecret: device,
      masterKey: key,
    );

    final primary = Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map);
    final damagedCiphertext = base64Decode(primary['ciphertext'] as String);
    damagedCiphertext[0] ^= 0x80;
    primary['ciphertext'] = base64Encode(damagedCiphertext);
    await file.writeAsString(jsonEncode(primary));

    expect(jsonDecode(await store.verifiedFile.readAsString())['version'], 2);
    await store.recover();
    expect(await file.readAsString(), await store.verifiedFile.readAsString());

    final recovered = await codec.unwrapMasterKey(
      Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map),
      newPhrase,
      deviceSecret: device,
    );
    expect(recovered.masterKey, key);
    recovered.masterKey.fillRange(0, recovered.masterKey.length, 0);

    await expectLater(
      codec.unwrapMasterKey(
        Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map),
        oldPhrase,
        deviceSecret: device,
      ),
      throwsA(anything),
    );

    await store.acknowledgeSuccessfulUnlock();
    expect(await store.backupFile.exists(), isFalse);
    expect(await store.verifiedFile.exists(), isFalse);
    key.fillRange(0, key.length, 0);
    device.fillRange(0, device.length, 0);
  });

}
