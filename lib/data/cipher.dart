import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class KeyVault {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );
  static const _keyName = 'pyramid_db_key_v1';

  static const _vaultDeviceSecretName = 'pyramid_vault_device_secret_v2';
  static const _biometricUnlockName = 'pyramid_vault_biometric_unlock_v1';

  static Future<Uint8List?> readVaultDeviceSecret() async {
    final stored = await _storage.read(key: _vaultDeviceSecretName);
    if (stored == null) return null;
    List<int>? bytes;
    try {
      bytes = base64Decode(stored);
      if (bytes.length != 32) {
        bytes.fillRange(0, bytes.length, 0);
        throw const FormatException('Secret de périphérique PyramidVault invalide.');
      }
      final result = Uint8List.fromList(bytes);
      bytes.fillRange(0, bytes.length, 0);
      return result;
    } catch (_) {
      throw StateError('Le secret protégé par le système est illisible ou corrompu.');
    }
  }

  static Future<Uint8List> readOrCreateVaultDeviceSecret() async {
    final existing = await readVaultDeviceSecret();
    if (existing != null) return existing;

    final random = Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    final encoded = base64Encode(bytes);
    await _storage.write(key: _vaultDeviceSecretName, value: encoded);
    final verified = await readVaultDeviceSecret();
    if (verified == null || verified.length != 32) {
      bytes.fillRange(0, bytes.length, 0);
      throw StateError('Le secret PyramidVault n’a pas pu être vérifié dans le stockage sécurisé.');
    }
    bytes.fillRange(0, bytes.length, 0);
    return verified;
  }

  static Future<bool> biometricUnlockEnabled() async =>
      (await _storage.read(key: _biometricUnlockName)) == 'true';

  static Future<void> setBiometricUnlockEnabled(bool enabled) =>
      _storage.write(key: _biometricUnlockName, value: enabled ? 'true' : 'false');

  static Future<Uint8List> readLegacyOrCreateMasterKey() async {
    var hex = await _storage.read(key: _keyName);
    if (hex == null) {
      final random = Random.secure();
      final bytes = List<int>.generate(32, (_) => random.nextInt(256));
      hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
      await _storage.write(key: _keyName, value: hex);
    } else if (hex.length != 64 || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw StateError('La clé historique de la base est corrompue. Elle n’a pas été remplacée.');
    }

    final output = Uint8List(32);
    for (var index = 0; index < 32; index++) {
      output[index] = int.parse(hex.substring(index * 2, index * 2 + 2), radix: 16);
    }
    return output;
  }

  static Future<void> eraseLegacyMasterKey() => _storage.delete(key: _keyName);

  static String hex(Uint8List key) =>
      key.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

class FieldCipher {
  bool enabled;
  enc.Encrypter? _encrypter;
  static final Random _random = Random.secure();

  FieldCipher._(this.enabled, this._encrypter);

  factory FieldCipher.create(Uint8List key) {
    final keyCopy = Uint8List.fromList(key);
    final encrypter = enc.Encrypter(
      enc.AES(enc.Key(keyCopy), mode: enc.AESMode.gcm),
    );
    return FieldCipher._(true, encrypter);
  }

  void dispose() {
    enabled = false;
    _encrypter = null;
  }

  String encrypt(String plaintext) {
    if (!enabled || _encrypter == null) {
      throw StateError('PyramidVault est verrouillé.');
    }
    if (plaintext.isEmpty) return plaintext;
    final iv = enc.IV(Uint8List.fromList(
      List<int>.generate(12, (_) => _random.nextInt(256)),
    ));
    final encrypted = _encrypter!.encryptBytes(utf8.encode(plaintext), iv: iv);
    return 'v1:' + base64Encode([...iv.bytes, ...encrypted.bytes]);
  }

  String decrypt(String stored) {
    if (!enabled || _encrypter == null) {
      throw StateError('PyramidVault est verrouillé.');
    }
    if (!stored.startsWith('v1:')) return stored;
    try {
      final raw = base64Decode(stored.substring(3));
      if (raw.length < 28) throw const FormatException('Données chiffrées tronquées.');
      final iv = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final payload = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return utf8.decode(_encrypter!.decryptBytes(payload, iv: iv));
    } catch (_) {
      throw const FormatException('Données chiffrées invalides ou altérées.');
    }
  }
}
