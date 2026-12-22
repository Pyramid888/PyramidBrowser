import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Gère la clé maître (stockée dans flutter_secure_storage) et le chiffrement
/// AES-256-GCM des champs sensibles. La base mobile utilise en plus SQLCipher ;
/// sous Windows, les champs sensibles sont chiffrés individuellement.
class KeyVault {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static const _keyName = 'pyramid_db_key_v1';

  static Future<Uint8List> readLegacyOrCreateMasterKey() async {
    var hex = await _storage.read(key: _keyName);
    if (hex == null) {
      final r = Random.secure();
      final bytes = List<int>.generate(32, (_) => r.nextInt(256));
      hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await _storage.write(key: _keyName, value: hex);
    } else if (hex.length != 64 || !RegExp(r'^[0-9a-fA-F]{64}
    final out = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Future<void> eraseLegacyMasterKey() => _storage.delete(key: _keyName);

  static String hex(Uint8List k) => k.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class FieldCipher {
  bool enabled;
  enc.Encrypter? _enc;
  static final _rand = Random.secure();

  FieldCipher._(this.enabled, this._enc);

  factory FieldCipher.create(Uint8List key) {
    return FieldCipher._(true, enc.Encrypter(enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.gcm)));
  }

  void dispose() {
    enabled = false;
    _enc = null;
  }

  String encrypt(String plain) {
    if (!enabled || _enc == null) throw StateError('PyramidVault est verrouillé.');
    if (plain.isEmpty) return plain;
    final iv = enc.IV(Uint8List.fromList(List<int>.generate(12, (_) => _rand.nextInt(256))));
    final e = _enc!.encryptBytes(utf8.encode(plain), iv: iv);
    return 'v1:${base64Encode([...iv.bytes, ...e.bytes])}';
  }

  String decrypt(String stored) {
    if (!enabled || _enc == null) throw StateError('PyramidVault est verrouillé.');
    if (!stored.startsWith('v1:')) return stored;
    try {
      final raw = base64Decode(stored.substring(3));
      final iv = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final data = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return utf8.decode(_enc!.decryptBytes(data, iv: iv));
    } catch (_) {
      throw const FormatException('Données chiffrées invalides ou altérées.');
    }
  }
}
).hasMatch(hex)) {
      throw StateError('La clé historique de la base est corrompue. Elle n’a pas été remplacée.');
    }
    final out = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Future<void> eraseLegacyMasterKey() => _storage.delete(key: _keyName);

  static String hex(Uint8List k) => k.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class FieldCipher {
  bool enabled;
  enc.Encrypter? _enc;
  static final _rand = Random.secure();

  FieldCipher._(this.enabled, this._enc);

  factory FieldCipher.create(Uint8List key) {
    return FieldCipher._(true, enc.Encrypter(enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.gcm)));
  }

  void dispose() {
    enabled = false;
    _enc = null;
  }

  String encrypt(String plain) {
    if (!enabled || _enc == null) throw StateError('PyramidVault est verrouillé.');
    if (plain.isEmpty) return plain;
    final iv = enc.IV(Uint8List.fromList(List<int>.generate(12, (_) => _rand.nextInt(256))));
    final e = _enc!.encryptBytes(utf8.encode(plain), iv: iv);
    return 'v1:${base64Encode([...iv.bytes, ...e.bytes])}';
  }

  String decrypt(String stored) {
    if (!enabled || _enc == null) throw StateError('PyramidVault est verrouillé.');
    if (!stored.startsWith('v1:')) return stored;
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
