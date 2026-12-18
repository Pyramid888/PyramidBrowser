import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Gère la clé maître (stockée dans flutter_secure_storage) et le chiffrement
/// AES-256-GCM des champs sensibles. Sur Android/iOS la base est entièrement
/// chiffrée par SQLCipher, donc [fieldEncryption] est faux ; sous Windows
/// (winsqlite3, sans SQLCipher) chaque champ sensible est chiffré individuellement.
class KeyVault {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static const _keyName = 'pyramid_db_key_v1';

  static Future<Uint8List> masterKey() async {
    var hex = await _storage.read(key: _keyName);
    if (hex == null || hex.length != 64) {
      final r = Random.secure();
      final bytes = List<int>.generate(32, (_) => r.nextInt(256));
      hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await _storage.write(key: _keyName, value: hex);
    }
    final out = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String hex(Uint8List k) => k.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class FieldCipher {
  final bool enabled;
  final enc.Encrypter? _enc;
  static final _rand = Random.secure();

  FieldCipher._(this.enabled, this._enc);

  factory FieldCipher.create(Uint8List key) {
    final on = Platform.isWindows;
    if (!on) return FieldCipher._(false, null);
    return FieldCipher._(true, enc.Encrypter(enc.AES(enc.Key(key), mode: enc.AESMode.gcm)));
  }

  String encrypt(String plain) {
    if (!enabled || plain.isEmpty) return plain;
    final iv = enc.IV(Uint8List.fromList(List<int>.generate(12, (_) => _rand.nextInt(256))));
    final e = _enc!.encryptBytes(utf8.encode(plain), iv: iv);
    return 'v1:${base64Encode([...iv.bytes, ...e.bytes])}';
  }

  String decrypt(String stored) {
    if (!enabled || !stored.startsWith('v1:')) return stored;
    try {
      final raw = base64Decode(stored.substring(3));
      final iv = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final data = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return utf8.decode(_enc!.decryptBytes(data, iv: iv));
    } catch (_) {
      return '';
    }
  }
}
