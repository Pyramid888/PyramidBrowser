import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/data/cipher.dart';

void main() {
  test('FieldCipher round-trips UTF-8 data with authenticated encryption', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final cipher = FieldCipher.create(key);
    const secret = 'historique privé – https://example.invalid/path?q=secret';

    final encrypted = cipher.encrypt(secret);

    expect(encrypted, startsWith('v2:'));
    expect(encrypted, isNot(contains(secret)));
    expect(cipher.decrypt(encrypted), secret);
    cipher.dispose();
    key.fillRange(0, key.length, 0);
  });

  test('FieldCipher uses a fresh nonce for the same plaintext', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    final cipher = FieldCipher.create(key);

    final first = cipher.encrypt('same value');
    final second = cipher.encrypt('same value');

    expect(first, isNot(second));
    cipher.dispose();
    key.fillRange(0, key.length, 0);
  });

  test('FieldCipher rejects tampered authentication tags', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i * 7));
    final cipher = FieldCipher.create(key);
    final encrypted = cipher.encrypt('do not leak');
    final bytes = base64Decode(encrypted.substring(3));
    bytes[bytes.length - 1] ^= 0x01;
    final tampered = 'v1:' + base64Encode(bytes);

    expect(() => cipher.decrypt(tampered), throwsFormatException);
    cipher.dispose();
    key.fillRange(0, key.length, 0);
    bytes.fillRange(0, bytes.length, 0);
  });

  test('FieldCipher refuses all operations after lock', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i));
    final cipher = FieldCipher.create(key);
    cipher.dispose();

    expect(() => cipher.encrypt('x'), throwsStateError);
    expect(() => cipher.decrypt('v1:YWJj'), throwsStateError);
    key.fillRange(0, key.length, 0);
  });

  test('reads legacy v1 fields while writing with a domain-separated v2 key', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    final cipher = FieldCipher.create(key);
    const secret = 'existing v1 password row';
    final ivBytes = Uint8List.fromList(List<int>.generate(12, (i) => i + 17));
    final legacyEncrypter = enc.Encrypter(
      enc.AES(enc.Key(key), mode: enc.AESMode.gcm),
    );
    final legacyEncrypted = legacyEncrypter.encryptBytes(
      utf8.encode(secret),
      iv: enc.IV(ivBytes),
    );
    final legacyStored = 'v1:' + base64Encode([...ivBytes, ...legacyEncrypted.bytes]);

    expect(cipher.decrypt(legacyStored), secret);
    expect(cipher.encrypt(secret), startsWith('v2:'));

    cipher.dispose();
    key.fillRange(0, key.length, 0);
  });

  test('uses different derived field keys for independent vault roots', () {
    final firstRoot = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final secondRoot = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    final first = FieldCipher.create(firstRoot);
    final second = FieldCipher.create(secondRoot);

    final firstValue = first.encrypt('same secret');
    expect(second.decrypt(firstValue), isNot('same secret'));
    expect(() => second.decrypt(firstValue), throwsFormatException);

    first.dispose();
    second.dispose();
    firstRoot.fillRange(0, firstRoot.length, 0);
    secondRoot.fillRange(0, secondRoot.length, 0);
  });

}
