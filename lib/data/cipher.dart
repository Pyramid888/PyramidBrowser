import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class KeyVault {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  // This store gates the device share at the cryptographic storage layer.
  // Android uses a Keystore AES key requiring user authentication; iOS asks
  // Keychain/Secure Enclave to enforce user presence for every key operation.
  static final FlutterSecureStorage _biometricStorage = FlutterSecureStorage(
    aOptions: AndroidOptions.biometric(
      enforceBiometrics: true,
      biometricType: AndroidBiometricType.strongBiometricOnly,
      biometricPromptTitle: 'Déverrouiller PyramidVault',
      biometricPromptSubtitle: 'Confirmez votre identité pour accéder aux données locales.',
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      accessControlFlags: const [AccessControlFlag.userPresence],
      useSecureEnclave: true,
    ),
  );
  static const _keyName = 'pyramid_db_key_v1';
  static const _browserKeyName = 'strasse_browser_device_key_v1';
  static const _vaultQuickUnlockKeyName = 'strasse_vault_quick_unlock_v1';
  static const _splitMigrationKeyName = 'strasse_data_split_migration_v1';

  static const _vaultDeviceSecretName = 'pyramid_vault_device_secret_v2';
  static const _biometricUnlockName = 'pyramid_vault_biometric_unlock_v1';

  static bool get _hasBiometricSecureStore =>
      Platform.isAndroid || Platform.isIOS;

  static Future<String?> _readDeviceSecretValue({required bool useBiometricStore}) {
    if (useBiometricStore && _hasBiometricSecureStore) {
      return _biometricStorage.read(key: _vaultDeviceSecretName);
    }
    return _storage.read(key: _vaultDeviceSecretName);
  }

  static Future<void> _writeDeviceSecretValue(
    String value, {
    required bool useBiometricStore,
  }) async {
    if (useBiometricStore && _hasBiometricSecureStore) {
      await _biometricStorage.write(key: _vaultDeviceSecretName, value: value);
      return;
    }
    await _storage.write(key: _vaultDeviceSecretName, value: value);
  }

  static Future<Uint8List?> readVaultDeviceSecret({
    bool useBiometrics = false,
  }) async {
    final stored = await _readDeviceSecretValue(useBiometricStore: useBiometrics);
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

  static Future<Uint8List> readOrCreateVaultDeviceSecret({
    bool useBiometrics = false,
  }) async {
    final existing = await readVaultDeviceSecret(useBiometrics: useBiometrics);
    if (existing != null) return existing;

    // Migration from the unprotected Keychain/Keystore slot to the native
    // authentication-bound slot. The old copy is removed only after a read-back.
    final legacy = useBiometrics && _hasBiometricSecureStore
        ? await readVaultDeviceSecret(useBiometrics: false)
        : null;
    final bytes = legacy ??
        Uint8List.fromList(
          List<int>.generate(32, (_) => Random.secure().nextInt(256)),
        );
    try {
      final encoded = base64Encode(bytes);
      await _writeDeviceSecretValue(encoded, useBiometricStore: useBiometrics);
      final verified = await readVaultDeviceSecret(useBiometrics: useBiometrics);
      if (verified == null || verified.length != 32) {
        verified?.fillRange(0, verified.length, 0);
        throw StateError('Le secret PyramidVault n’a pas pu être vérifié dans le stockage sécurisé.');
      }
      verified.fillRange(0, verified.length, 0);
      if (legacy != null) {
        await _storage.delete(key: _vaultDeviceSecretName);
      }
      return Uint8List.fromList(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static Future<bool> biometricUnlockEnabled() async =>
      (await _storage.read(key: _biometricUnlockName)) == 'true';

  static Future<void> setBiometricUnlockEnabled(bool enabled) async {
    final current = await biometricUnlockEnabled();
    if (current == enabled) return;

    if (_hasBiometricSecureStore) {
      if (enabled) {
        final deviceSecret = await readOrCreateVaultDeviceSecret(useBiometrics: true);
        deviceSecret.fillRange(0, deviceSecret.length, 0);
      } else {
        final deviceSecret = await readVaultDeviceSecret(useBiometrics: true);
        if (deviceSecret == null) {
          throw StateError('Le secret biométrique du coffre est absent.');
        }
        try {
          await _storage.write(
            key: _vaultDeviceSecretName,
            value: base64Encode(deviceSecret),
          );
          final verified = await readVaultDeviceSecret(useBiometrics: false);
          if (verified == null || verified.length != 32) {
            verified?.fillRange(0, verified.length, 0);
            throw StateError('Impossible de migrer le secret vers le stockage sécurisé standard.');
          }
          verified.fillRange(0, verified.length, 0);
          await _biometricStorage.delete(key: _vaultDeviceSecretName);
        } finally {
          deviceSecret.fillRange(0, deviceSecret.length, 0);
        }
      }
    }

    await _storage.write(key: _biometricUnlockName, value: enabled ? 'true' : 'false');
  }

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


  static Future<Uint8List> readOrCreateBrowserMasterKey() async {
    final stored = await _storage.read(key: _browserKeyName);
    if (stored != null) {
      final bytes = base64Decode(stored);
      if (bytes.length != 32) {
        bytes.fillRange(0, bytes.length, 0);
        throw StateError('La clé locale de StrasseBrowser est corrompue.');
      }
      final result = Uint8List.fromList(bytes);
      bytes.fillRange(0, bytes.length, 0);
      return result;
    }

    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => Random.secure().nextInt(256)),
    );
    try {
      await _storage.write(key: _browserKeyName, value: base64Encode(bytes));
      final storedAgain = await _storage.read(key: _browserKeyName);
      if (storedAgain == null) {
        throw StateError('La clé locale de StrasseBrowser n’a pas pu être enregistrée.');
      }
      final verify = base64Decode(storedAgain);
      final valid = verify.length == 32 && _constantTimeEquals(bytes, verify);
      verify.fillRange(0, verify.length, 0);
      if (!valid) {
        throw StateError('La clé locale de StrasseBrowser n’a pas pu être vérifiée.');
      }
      return Uint8List.fromList(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static Future<Uint8List?> readLegacyMasterKey() async {
    final hex = await _storage.read(key: _keyName);
    if (hex == null) return null;
    if (hex.length != 64 || !RegExp(r'^[0-9a-fA-F]{64}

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
).hasMatch(hex)) {
      throw StateError('La clé historique de la base est corrompue. Elle n’a pas été remplacée.');
    }
    final result = Uint8List(32);
    for (var index = 0; index < 32; index++) {
      result[index] = int.parse(hex.substring(index * 2, index * 2 + 2), radix: 16);
    }
    return result;
  }

  static Future<void> storeVaultQuickUnlockKey(Uint8List key) async {
    if (key.length != 32) {
      throw const FormatException('La clé de déverrouillage rapide StrasseVault doit contenir 32 octets.');
    }
    final encoded = base64Encode(key);
    if (_hasBiometricSecureStore) {
      await _biometricStorage.write(key: _vaultQuickUnlockKeyName, value: encoded);
      final check = await _biometricStorage.read(key: _vaultQuickUnlockKeyName);
      if (check == null || check != encoded) {
        throw StateError('La clé biométrique StrasseVault n’a pas pu être vérifiée.');
      }
      return;
    }
    await _storage.write(key: _vaultQuickUnlockKeyName, value: encoded);
  }

  static Future<Uint8List?> readVaultQuickUnlockKey({bool biometric = true}) async {
    final stored = biometric && _hasBiometricSecureStore
        ? await _biometricStorage.read(key: _vaultQuickUnlockKeyName)
        : await _storage.read(key: _vaultQuickUnlockKeyName);
    if (stored == null) return null;
    final bytes = base64Decode(stored);
    if (bytes.length != 32) {
      bytes.fillRange(0, bytes.length, 0);
      throw StateError('La clé de déverrouillage rapide StrasseVault est corrompue.');
    }
    final result = Uint8List.fromList(bytes);
    bytes.fillRange(0, bytes.length, 0);
    return result;
  }

  static Future<void> deleteVaultQuickUnlockKey() async {
    await _storage.delete(key: _vaultQuickUnlockKeyName);
    if (_hasBiometricSecureStore) {
      await _biometricStorage.delete(key: _vaultQuickUnlockKeyName);
    }
  }

  static Future<bool> dataSplitMigrationComplete() async =>
      await _storage.read(key: _splitMigrationKeyName) == 'true';

  static Future<void> markDataSplitMigrationComplete() =>
      _storage.write(key: _splitMigrationKeyName, value: 'true');

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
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
