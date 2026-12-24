import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pyramid_browser/data/cipher.dart';

void main() {
  test('FieldCipher round-trips UTF-8 data with authenticated encryption', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final cipher = FieldCipher.create(key);
    const secret = 'historique privé – https://example.invalid/path?q=secret';

    final encrypted = cipher.encrypt(secret);

    expect(encrypted, startsWith('v1:'));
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
}
