import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/data/vault_envelope.dart';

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

}
