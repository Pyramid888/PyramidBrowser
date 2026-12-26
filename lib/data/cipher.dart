import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class KeyVault {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  static final FlutterSecureStorage _biometricStorage = FlutterSecureStorage(
    aOptions: AndroidOptions.biometric(
      enforceBiometrics: true,
      biometricType: AndroidBiometricType.strongBiometricOnly,
      biometricPromptTitle: 'Déverrouiller StrasseVault',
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

  static Future<String?> _readDeviceSecretValue({
    required bool useBiometricStore,
  }) {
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
    final stored = await _readDeviceSecretValue(
      useBiometricStore: useBiometrics,
    );
    if (stored == null) return null;

    List<int>? bytes;
    try {
      bytes = base64Decode(stored);
      if (bytes.length != 32) {
        bytes.fillRange(0, bytes.length, 0);
        throw const FormatException('Secret de périphérique StrasseVault invalide.');
      }
      final result = Uint8List.fromList(bytes);
      bytes.fillRange(0, bytes.length, 0);
      return result;
    } catch (_) {
      bytes?.fillRange(0, bytes.length, 0);
      throw StateError('Le secret protégé par le système est illisible ou corrompu.');
    }
  }

  static Future<Uint8List> readOrCreateVaultDeviceSecret({
    bool useBiometrics = false,
  }) async {
    final existing = await readVaultDeviceSecret(useBiometrics: useBiometrics);
    if (existing != null) return existing;

    final legacy = useBiometrics && _hasBiometricSecureStore
        ? await readVaultDeviceSecret(useBiometrics: false)
        : null;
    final bytes = legacy ??
        Uint8List.fromList(
          List<int>.generate(32, (_) => Random.secure().nextInt(256)),
        );
    try {
      final encoded = base64Encode(bytes);
      await _writeDeviceSecretValue(
        encoded,
        useBiometricStore: useBiometrics,
      );
      final verified = await readVaultDeviceSecret(
        useBiometrics: useBiometrics,
      );
      if (verified == null || verified.length != 32) {
        verified?.fillRange(0, verified.length, 0);
        throw StateError('Le secret StrasseVault n’a pas pu être vérifié dans le stockage sécurisé.');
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

  static Future<void> setBiometricUnlockEnabled(bool enabled) =>
      _storage.write(
        key: _biometricUnlockName,
        value: enabled ? 'true' : 'false',
      );

  static Future<Uint8List> readLegacyOrCreateMasterKey() async {
    var hex = await _storage.read(key: _keyName);
    if (hex == null) {
      final random = Random.secure();
      final bytes = List<int>.generate(32, (_) => random.nextInt(256));
      hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
      await _storage.write(key: _keyName, value: hex);
    } else if (hex.length != 64 ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw StateError('La clé historique de la base est corrompue. Elle n’a pas été remplacée.');
    }

    final output = Uint8List(32);
    for (var index = 0; index < 32; index++) {
      output[index] = int.parse(
        hex.substring(index * 2, index * 2 + 2),
        radix: 16,
      );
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
      await _storage.write(
        key: _browserKeyName,
        value: base64Encode(bytes),
      );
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
    if (hex.length != 64 ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw StateError('La clé historique de la base est corrompue. Elle n’a pas été remplacée.');
    }

    final result = Uint8List(32);
    for (var index = 0; index < 32; index++) {
      result[index] = int.parse(
        hex.substring(index * 2, index * 2 + 2),
        radix: 16,
      );
    }
    return result;
  }

  static Future<void> storeVaultQuickUnlockKey(Uint8List key) async {
    if (key.length != 32) {
      throw const FormatException('La clé de déverrouillage rapide StrasseVault doit contenir 32 octets.');
    }
    final encoded = base64Encode(key);
    if (_hasBiometricSecureStore) {
      await _biometricStorage.write(
        key: _vaultQuickUnlockKeyName,
        value: encoded,
      );
      final check = await _biometricStorage.read(
        key: _vaultQuickUnlockKeyName,
      );
      if (check == null || check != encoded) {
        throw StateError('La clé biométrique StrasseVault n’a pas pu être vérifiée.');
      }
      return;
    }
    await _storage.write(key: _vaultQuickUnlockKeyName, value: encoded);
    final check = await _storage.read(key: _vaultQuickUnlockKeyName);
    if (check != encoded) {
      throw StateError('La clé Windows Hello StrasseVault n’a pas pu être vérifiée.');
    }
  }

  static Future<Uint8List?> readVaultQuickUnlockKey({
    bool biometric = true,
  }) async {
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

  static bool isBrowserEncryptedSecret(String value) => value.startsWith('sds1:');

  static Future<String> encryptBrowserSecret(String purpose, String plaintext) async {
    if (plaintext.isEmpty) return plaintext;
    if (isBrowserEncryptedSecret(plaintext)) return plaintext;
    final key = await readOrCreateBrowserMasterKey();
    final cipher = FieldCipher.create(key);
    key.fillRange(0, key.length, 0);
    try {
      final payload = jsonEncode(<String, String>{
        'purpose': purpose,
        'value': plaintext,
      });
      return 'sds1:${cipher.encrypt(payload)}';
    } finally {
      cipher.dispose();
    }
  }

  static Future<String> decryptBrowserSecret(String purpose, String stored) async {
    if (stored.isEmpty || !isBrowserEncryptedSecret(stored)) return stored;
    final key = await readOrCreateBrowserMasterKey();
    final cipher = FieldCipher.create(key);
    key.fillRange(0, key.length, 0);
    try {
      final decoded = jsonDecode(cipher.decrypt(stored.substring(5)));
      if (decoded is! Map<String, dynamic> ||
          decoded['purpose'] != purpose ||
          decoded['value'] is! String) {
        throw const FormatException('Le secret local StrasseBrowser ne correspond pas à son usage.');
      }
      return decoded['value'] as String;
    } catch (_) {
      throw const FormatException('Le secret local StrasseBrowser est illisible ou altéré.');
    } finally {
      cipher.dispose();
    }
  }

  static Future<void> eraseLegacyMasterKey() =>
      _storage.delete(key: _keyName);

  static String hex(Uint8List key) =>
      key.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

class FieldCipher {
  bool enabled;
  enc.Encrypter? _encrypter;
  enc.Encrypter? _legacyEncrypter;
  Uint8List? _keyBytes;
  Uint8List? _legacyKeyBytes;
  static final Random _random = Random.secure();

  FieldCipher._(
    this.enabled,
    this._encrypter,
    this._legacyEncrypter,
    this._keyBytes,
    this._legacyKeyBytes,
  );

  factory FieldCipher.create(Uint8List key) {
    if (key.length != 32) {
      throw const FormatException('Une clé de chiffrement doit contenir 32 octets.');
    }

    final legacyKey = Uint8List.fromList(key);
    final derivedKey = Uint8List.fromList(
      crypto_hash.Hmac(crypto_hash.sha256, legacyKey)
          .convert(utf8.encode('StrasseBrowser/FieldCipher/v2'))
          .bytes,
    );
    final currentEncrypter = enc.Encrypter(
      enc.AES(enc.Key(derivedKey), mode: enc.AESMode.gcm),
    );
    final legacyEncrypter = enc.Encrypter(
      enc.AES(enc.Key(legacyKey), mode: enc.AESMode.gcm),
    );

    return FieldCipher._(
      true,
      currentEncrypter,
      legacyEncrypter,
      derivedKey,
      legacyKey,
    );
  }

  void dispose() {
    enabled = false;
    final key = _keyBytes;
    if (key != null) key.fillRange(0, key.length, 0);
    final legacyKey = _legacyKeyBytes;
    if (legacyKey != null) legacyKey.fillRange(0, legacyKey.length, 0);
    _keyBytes = null;
    _legacyKeyBytes = null;
    _encrypter = null;
    _legacyEncrypter = null;
  }

  String encrypt(String plaintext) {
    if (!enabled || _encrypter == null) {
      throw StateError('StrasseVault est verrouillé.');
    }
    if (plaintext.isEmpty) return plaintext;
    final iv = enc.IV(Uint8List.fromList(
      List<int>.generate(12, (_) => _random.nextInt(256)),
    ));
    final encrypted = _encrypter!.encryptBytes(utf8.encode(plaintext), iv: iv);
    return 'v2:' + base64Encode([...iv.bytes, ...encrypted.bytes]);
  }

  String decrypt(String stored) {
    if (!enabled || _encrypter == null) {
      throw StateError('StrasseVault est verrouillé.');
    }
    if (stored.isEmpty) return stored;

    final enc.Encrypter? selected;
    if (stored.startsWith('v2:')) {
      selected = _encrypter;
    } else if (stored.startsWith('v1:')) {
      selected = _legacyEncrypter;
    } else {
      // Les valeurs sans enveloppe sont des données de versions antérieures.
      return stored;
    }

    List<int>? raw;
    try {
      raw = base64Decode(stored.substring(3));
      if (raw.length < 28) {
        throw const FormatException('Données chiffrées tronquées.');
      }
      final iv = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final payload = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return utf8.decode(selected!.decryptBytes(payload, iv: iv));
    } catch (_) {
      throw const FormatException('Données chiffrées invalides ou altérées.');
    } finally {
      raw?.fillRange(0, raw.length, 0);
    }
  }
}
