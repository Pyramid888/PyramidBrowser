import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import 'cipher.dart';
import 'vault_envelope.dart';

class StrasseVaultException implements Exception {
  final String message;
  const StrasseVaultException(this.message);

  @override
  String toString() => message;
}

/// Coffre maître local. La clé de données reste chiffrée au repos par une clé
/// dérivée de la phrase secrète de l'utilisateur avec Argon2id.
class StrasseVault {
  static const int _formatVersion = 2;
  static const int _memoryKiB = 64 * 1024;
  static const int _iterations = 3;
  static const int _parallelism = 1;
  static const int _keyLength = 32;

  static final Random _random = Random.secure();
  static const MethodChannel _platformChannel = MethodChannel('strasse/engine');
  static Uint8List? _masterKey;
  static File? _vaultFile;
  static int _lockEpoch = 0;
  static Future<void> _operationTail = Future<void>.value();

  static Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = Completer<T>();
    _operationTail = _operationTail.then((_) async {
      try {
        result.complete(await operation());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  static bool get isUnlocked => _masterKey != null;
  static bool get isConfigured => _vaultFile != null && _vaultFile!.existsSync();

  static Future<void> protectPath(String path) async {
    if (!Platform.isIOS) return;
    final protected = await _platformChannel.invokeMethod<bool>(
      'protectPath',
      {'path': path},
    );
    if (protected != true) {
      throw const StrasseVaultException('La protection des fichiers iOS n’a pas pu être appliquée.');
    }
  }

  /// Supprime le nom temporaire. Dart ne peut pas garantir l'effacement physique
  /// des blocs sur SSD, systèmes journalisés, snapshots ou sauvegardes.
  static Future<void> eraseTemporaryFile(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }

  static Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    await protectPath(support.path);
    final file = File(p.join(support.path, 'strasse-vault.pvlt'));
    final legacyFile = File(p.join(support.path, 'pyramid-vault.pvlt'));
    if (!await file.exists() && await legacyFile.exists()) {
      await legacyFile.rename(file.path);
      await protectPath(file.path);
    }
    _vaultFile = file;
    return file;
  }

  static Future<bool> _isReadableVaultDocument(File file) async {
    if (!await file.exists()) return false;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != 'PyramidVault' ||
          (decoded['version'] != 1 && decoded['version'] != _formatVersion) ||
          decoded['kdf'] != 'Argon2id') {
        return false;
      }
      final memory = decoded['memoryKiB'];
      final iterations = decoded['iterations'];
      final parallelism = decoded['parallelism'];
      if (memory is! int ||
          iterations is! int ||
          parallelism is! int ||
          memory < 8 * parallelism ||
          memory > 1024 * 1024 ||
          iterations < 1 ||
          iterations > 10 ||
          parallelism < 1 ||
          parallelism > 16) {
        return false;
      }
      final salt = base64Decode(decoded['salt'] as String);
      final nonce = base64Decode(decoded['nonce'] as String);
      final ciphertext = base64Decode(decoded['ciphertext'] as String);
      final mac = base64Decode(decoded['mac'] as String);
      return salt.length == 16 &&
          nonce.length == 12 &&
          ciphertext.length == _keyLength &&
          mac.length == 16;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _recoverVaultFileState(File file) async {
    final backup = File(file.path + '.bak');
    final temporary = File(file.path + '.tmp');

    if (await backup.exists()) {
      final mainIsReadable = await _isReadableVaultDocument(file);
      if (!mainIsReadable) {
        final backupIsReadable = await _isReadableVaultDocument(backup);
        if (!backupIsReadable) {
          throw const StrasseVaultException(
            'Le coffre principal et sa sauvegarde sont illisibles. Les fichiers de récupération ont été conservés.',
          );
        }
        if (await file.exists()) await file.delete();
        await backup.rename(file.path);
      }
    } else if (!await file.exists() && await temporary.exists()) {
      // A temporary document is never promoted without its completed rename.
      await temporary.delete();
    }

    if (await temporary.exists()) await temporary.delete();
  }

  static Future<bool> hasExistingVault() async {
    final file = await _file();
    await _recoverVaultFileState(file);
    return file.exists();
  }

  static Uint8List _randomBytes(int count) =>
      Uint8List.fromList(List<int>.generate(count, (_) => _random.nextInt(256)));

  static Future<Map<String, Object>> _wrapMasterKeyDocument(
    Uint8List masterKey,
    String passphrase,
    Uint8List deviceSecret,
  ) =>
      VaultEnvelopeCodec(memoryKiB: _memoryKiB, iterations: _iterations, parallelism: _parallelism).wrapMasterKey(
        masterKey,
        passphrase,
        deviceSecret: deviceSecret,
      );

  static Future<void> _writeVaultDocument(
    File file,
    Map<String, Object> document, {
    required String passphrase,
    required Uint8List deviceSecret,
    required List<int> masterKey,
  }) async {
    final temporary = File(file.path + '.tmp');
    final backup = File(file.path + '.bak');

    try {
      if (await temporary.exists()) await temporary.delete();
      await temporary.create(recursive: true);
      await protectPath(temporary.path);
      await temporary.writeAsString(jsonEncode(document), flush: true);

      final dynamic decoded = jsonDecode(await temporary.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != VaultEnvelopeCodec.formatName ||
          decoded['version'] != _formatVersion) {
        throw const StrasseVaultException('Écriture du coffre incomplète.');
      }

      final verified = await VaultEnvelopeCodec(
        memoryKiB: _memoryKiB,
        iterations: _iterations,
        parallelism: _parallelism,
      ).unwrapMasterKey(
        decoded,
        passphrase,
        deviceSecret: deviceSecret,
      );
      try {
        if (!_constantTimeEquals(verified.masterKey, masterKey)) {
          throw const StrasseVaultException(
            'La vérification cryptographique du nouveau coffre a échoué.',
          );
        }
      } finally {
        verified.masterKey.fillRange(0, verified.masterKey.length, 0);
      }

      if (await backup.exists()) await backup.delete();
      if (await file.exists()) await file.rename(backup.path);

      try {
        await temporary.rename(file.path);
        await protectPath(file.path);
      } catch (_) {
        if (await file.exists()) await file.delete();
        if (await backup.exists()) await backup.rename(file.path);
        rethrow;
      }

      try {
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        // The authenticated primary file is already committed. Keep the backup
        // for the next successful unlock if cleanup cannot be completed.
      }
    } catch (_) {
      if (await temporary.exists()) {
        try {
          await temporary.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  static Future<bool> canUseBiometrics() async {
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isWindows) {
      return false;
    }
    try {
      final auth = LocalAuthentication();
      if (Platform.isWindows) return await auth.isDeviceSupported();
      if (Platform.isAndroid) {
        final apiLevel = await _platformChannel.invokeMethod<int>('androidApiLevel');
        if (apiLevel == null || apiLevel < 28) return false;
      }
      if (!await auth.canCheckBiometrics) return false;
      return (await auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> biometricUnlockEnabled() =>
      KeyVault.biometricUnlockEnabled();

  static Future<void> setBiometricUnlockEnabled(bool enabled) async {
    if (!enabled) {
      // Disable the flag first so a stale key can never be used after a failed delete.
      await KeyVault.setBiometricUnlockEnabled(false);
      await KeyVault.deleteVaultQuickUnlockKey();
      return;
    }

    if (!await canUseBiometrics()) {
      throw const StrasseVaultException('Aucune authentification biométrique ou Windows Hello disponible.');
    }
    if (!isUnlocked) {
      throw const StrasseVaultException('Déverrouillez StrasseVault avant d’activer le déverrouillage biométrique.');
    }

    final key = requireMasterKey();
    try {
      await KeyVault.storeVaultQuickUnlockKey(key);
      await KeyVault.setBiometricUnlockEnabled(true);
    } catch (_) {
      await KeyVault.setBiometricUnlockEnabled(false);
      await KeyVault.deleteVaultQuickUnlockKey();
      rethrow;
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static Future<void> _authenticateForUnlock() async {
    final auth = LocalAuthentication();
    try {
      final authenticated = await auth.authenticate(
        localizedReason: 'Vérifiez votre identité pour déverrouiller StrasseVault.',
        options: AuthenticationOptions(
          biometricOnly: !Platform.isWindows,
          useErrorDialogs: false,
        ),
      );
      if (!authenticated) {
        throw const StrasseVaultException('Authentification refusée.');
      }
    } catch (error) {
      if (error is StrasseVaultException) rethrow;
      throw const StrasseVaultException('Authentification biométrique indisponible ou annulée.');
    }
  }

  static Future<void> create(String passphrase) =>
      _serialize(() => _create(passphrase));

  static Future<void> _create(String passphrase) async {
    final generation = _lockEpoch;
    _validatePassphrase(passphrase);
    final file = await _file();
    await _recoverVaultFileState(file);
    if (await file.exists()) {
      throw const StrasseVaultException('Un coffre StrasseVault existe déjà. Déverrouillez-le plutôt que de le remplacer.');
    }

    // La clé maître du coffre est indépendante de la clé quotidienne du navigateur.
    final masterKey = _randomBytes(_keyLength);
    final deviceSecret = await KeyVault.readOrCreateVaultDeviceSecret();
    try {
      final document = await _wrapMasterKeyDocument(
        masterKey,
        passphrase,
        deviceSecret,
      );
      await _writeVaultDocument(
        file,
        document,
        passphrase: passphrase,
        deviceSecret: deviceSecret,
        masterKey: masterKey,
      );

      // La copie historique n'est supprimée qu'après la validation du nouveau
      // document. Le secret de périphérique reste dans le coffre natif.
      if (_lockEpoch != generation) {
        throw const StrasseVaultException('La création de StrasseVault a été interrompue par un verrouillage.');
      }
      _masterKey = Uint8List.fromList(masterKey);
    } catch (_) {
      if (await File(file.path + '.tmp').exists()) {
        await File(file.path + '.tmp').delete();
      }
      rethrow;
    } finally {
      masterKey.fillRange(0, masterKey.length, 0);
      deviceSecret.fillRange(0, deviceSecret.length, 0);
    }
  }

  static Future<void> unlock(
    String passphrase, {
    bool? requireBiometrics,
  }) =>
      _serialize(() => _unlock(passphrase, requireBiometrics: requireBiometrics));

  static Future<void> _unlock(
    String passphrase, {
    bool? requireBiometrics,
  }) async {
    await lock();
    final generation = _lockEpoch;
    if (passphrase.isEmpty) {
      throw const StrasseVaultException('Saisissez la phrase secrète du coffre.');
    }

    final useBiometrics = requireBiometrics ?? await biometricUnlockEnabled();
    if (useBiometrics && Platform.isWindows) {
      await _authenticateForUnlock();
    }

    final file = await _file();
    // Récupération transactionnelle d'une rotation ou migration interrompue.
    await _recoverVaultFileState(file);
    if (!await file.exists()) {
      throw const StrasseVaultException('Le coffre StrasseVault n’a pas encore été créé.');
    }

    Uint8List? deviceSecret;
    List<int>? clear;
    try {
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Document StrasseVault invalide.');
      }

      final version = decoded['version'];
      if (version != 1 && version != _formatVersion) {
        throw const FormatException('Version StrasseVault non prise en charge.');
      }
      if (version == 2) {
        deviceSecret = await KeyVault.readVaultDeviceSecret();
        if (deviceSecret == null && useBiometrics) {
          // Compatibilité avec les coffres créés avant la séparation des clés
          // biométriques et de la clé de déchiffrement par phrase secrète.
          deviceSecret = await KeyVault.readVaultDeviceSecret(useBiometrics: true);
        }
        if (deviceSecret == null) {
          throw const StrasseVaultException(
            'Le secret local protégé par le système est absent. Le coffre ne peut pas être déverrouillé sur cette installation.',
          );
        }
      }

      final opened = await VaultEnvelopeCodec(memoryKiB: _memoryKiB, iterations: _iterations, parallelism: _parallelism).unwrapMasterKey(
        decoded,
        passphrase,
        deviceSecret: deviceSecret,
      );
      clear = opened.masterKey;
      if (_lockEpoch != generation) {
        throw const StrasseVaultException('Le déverrouillage a été interrompu par un verrouillage.');
      }
      final openedVersion = opened.version;
      if (clear.length != _keyLength) {
        throw const FormatException('Clé du coffre invalide.');
      }

      if (openedVersion == 1) {
        deviceSecret = await KeyVault.readOrCreateVaultDeviceSecret(useBiometrics: useBiometrics);
        final migratedMasterKey = Uint8List.fromList(clear);
        try {
          final migratedDocument = await _wrapMasterKeyDocument(
            migratedMasterKey,
            passphrase,
            deviceSecret,
          );
          await _writeVaultDocument(
            file,
            migratedDocument,
            passphrase: passphrase,
            deviceSecret: deviceSecret,
            masterKey: migratedMasterKey,
          );
        } finally {
          migratedMasterKey.fillRange(0, migratedMasterKey.length, 0);
        }
      }

      if (_lockEpoch != generation) {
        throw const StrasseVaultException('Le déverrouillage a été interrompu par un verrouillage.');
      }
      final backup = File(file.path + '.bak');
      try {
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        // A failed cleanup must not invalidate an authenticated unlock.
      }
      if (_lockEpoch != generation) {
        throw const StrasseVaultException('Le déverrouillage a été interrompu par un verrouillage.');
      }
      _masterKey = Uint8List.fromList(clear);
    } on StrasseVaultException {
      await lock();
      rethrow;
    } catch (_) {
      await lock();
      throw const StrasseVaultException('Phrase secrète incorrecte, stockage système indisponible ou coffre endommagé.');
    } finally {
      deviceSecret?.fillRange(0, deviceSecret.length, 0);
      clear?.fillRange(0, clear.length, 0);
    }
  }

  static Future<void> unlockWithBiometrics() =>
      _serialize(_unlockWithBiometrics);

  static Future<void> _unlockWithBiometrics() async {
    await lock();
    final generation = _lockEpoch;
    Uint8List? key;
    try {
      if (!await biometricUnlockEnabled()) {
        throw const StrasseVaultException('Le déverrouillage biométrique n’est pas activé.');
      }
      if (Platform.isWindows) {
        await _authenticateForUnlock();
      }
      key = await KeyVault.readVaultQuickUnlockKey(
        biometric: !Platform.isWindows,
      );
      if (key == null) {
        throw const StrasseVaultException('Aucune clé biométrique StrasseVault n’est enregistrée sur cet appareil.');
      }
      if (_lockEpoch != generation) {
        throw const StrasseVaultException('Le déverrouillage biométrique a été interrompu par un verrouillage.');
      }
      _masterKey = Uint8List.fromList(key);
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  static Uint8List requireMasterKey() {
    final key = _masterKey;
    if (key == null) {
      throw const StrasseVaultException('StrasseVault est verrouillé. Déverrouillez le coffre pour continuer.');
    }
    return Uint8List.fromList(key);
  }

  static bool isEncryptedSecret(String value) => value.startsWith('pvs1:');

  static String encryptSecret(String purpose, String plaintext) {
    if (plaintext.isEmpty) return plaintext;
    if (isEncryptedSecret(plaintext)) return plaintext;
    final master = requireMasterKey();
    final digest = crypto_hash.Hmac(crypto_hash.sha256, master)
        .convert(utf8.encode('PyramidVault/secret/v1/$purpose'));
    master.fillRange(0, master.length, 0);
    final key = enc.Key(Uint8List.fromList(digest.bytes));
    final nonce = enc.IV(_randomBytes(12));
    final encrypted = enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm))
        .encrypt(plaintext, iv: nonce);
    return 'pvs1:${base64Encode([...nonce.bytes, ...encrypted.bytes])}';
  }

  static String decryptSecret(String purpose, String stored) {
    if (stored.isEmpty || !isEncryptedSecret(stored)) return stored;
    try {
      final master = requireMasterKey();
      final digest = crypto_hash.Hmac(crypto_hash.sha256, master)
          .convert(utf8.encode('PyramidVault/secret/v1/$purpose'));
      master.fillRange(0, master.length, 0);
      final raw = base64Decode(stored.substring(5));
      if (raw.length < 28) throw const FormatException('Secret StrasseVault tronqué.');
      final key = enc.Key(Uint8List.fromList(digest.bytes));
      final nonce = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final encrypted = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm))
          .decrypt(encrypted, iv: nonce);
    } catch (_) {
      throw const StrasseVaultException('Secret illisible ou données corrompues dans StrasseVault.');
    }
  }

  static String decryptSecretWithKey(
    Uint8List masterKey,
    String purpose,
    String stored,
  ) {
    if (stored.isEmpty || !isEncryptedSecret(stored)) return stored;
    if (masterKey.length != _keyLength) {
      throw const StrasseVaultException('La clé historique du secret est invalide.');
    }
    List<int>? raw;
    Uint8List? masterCopy;
    try {
      masterCopy = Uint8List.fromList(masterKey);
      final digest = crypto_hash.Hmac(crypto_hash.sha256, masterCopy)
          .convert(utf8.encode('PyramidVault/secret/v1/$purpose'));
      raw = base64Decode(stored.substring(5));
      if (raw.length < 28) throw const FormatException('Secret historique tronqué.');
      final key = enc.Key(Uint8List.fromList(digest.bytes));
      final nonce = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final encrypted = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm))
          .decrypt(encrypted, iv: nonce);
    } catch (_) {
      throw const StrasseVaultException('Secret historique illisible ou corrompu.');
    } finally {
      masterCopy?.fillRange(0, masterCopy.length, 0);
      raw?.fillRange(0, raw.length, 0);
    }
  }

  static Future<void> changePassphrase(String currentPassphrase, String newPassphrase) =>
      _serialize(() => _changePassphrase(currentPassphrase, newPassphrase));

  static Future<void> _changePassphrase(String currentPassphrase, String newPassphrase) async {
    _validatePassphrase(newPassphrase);
    if (currentPassphrase.isEmpty) {
      throw const StrasseVaultException('Saisissez la phrase secrète actuelle.');
    }
    if (!isUnlocked) {
      throw const StrasseVaultException('Déverrouillez StrasseVault avant de modifier sa phrase secrète.');
    }

    final generation = _lockEpoch;
    final file = await _file();
    await _recoverVaultFileState(file);
    if (!await file.exists()) {
      throw const StrasseVaultException('Le coffre StrasseVault n’a pas encore été créé.');
    }

    final currentKey = requireMasterKey();
    Uint8List? deviceSecret;
    Uint8List? verifiedKey;
    try {
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Document StrasseVault invalide.');
      }
      final version = decoded['version'];
      if (version != 1 && version != _formatVersion) {
        throw const FormatException('Version StrasseVault non prise en charge.');
      }

      if (version == 2) {
        deviceSecret = await KeyVault.readVaultDeviceSecret();
        if (deviceSecret == null) {
          throw const StrasseVaultException('Le secret système du coffre est absent.');
        }
      }

      // Validate the supplied current phrase against the stored envelope even
      // when the vault is already unlocked. The active in-memory key alone is
      // not proof that the phrase entered in this change request is correct.
      final opened = await VaultEnvelopeCodec(
        memoryKiB: _memoryKiB,
        iterations: _iterations,
        parallelism: _parallelism,
      ).unwrapMasterKey(
        decoded,
        currentPassphrase,
        deviceSecret: deviceSecret,
      );
      verifiedKey = opened.masterKey;
      if (!_constantTimeEquals(verifiedKey, currentKey)) {
        throw const StrasseVaultException('La phrase secrète actuelle est incorrecte.');
      }

      if (opened.version == 1) {
        deviceSecret = await KeyVault.readOrCreateVaultDeviceSecret();
      }

      if (_lockEpoch != generation) {
        throw const StrasseVaultException('Le changement de phrase secrète a été interrompu par un verrouillage.');
      }

      final document = await _wrapMasterKeyDocument(
        currentKey,
        newPassphrase,
        deviceSecret!,
      );
      if (_lockEpoch != generation) {
        throw const StrasseVaultException('Le changement de phrase secrète a été interrompu par un verrouillage.');
      }
      await _writeVaultDocument(
        file,
        document,
        passphrase: newPassphrase,
        deviceSecret: deviceSecret!,
        masterKey: currentKey,
      );
    } finally {
      currentKey.fillRange(0, currentKey.length, 0);
      deviceSecret?.fillRange(0, deviceSecret.length, 0);
      verifiedKey?.fillRange(0, verifiedKey.length, 0);
    }
  }

  static bool _constantTimeEquals(List<int> first, List<int> second) {
    if (first.length != second.length) return false;
    var difference = 0;
    for (var index = 0; index < first.length; index++) {
      difference |= first[index] ^ second[index];
    }
    return difference == 0;
  }

  static void cancelPendingUnlock() {
    _lockEpoch++;
  }

  static Future<void> waitForPendingOperations() => _operationTail;

  static Future<void> lock() async {
    _lockEpoch++;
    final key = _masterKey;
    if (key != null) key.fillRange(0, key.length, 0);
    _masterKey = null;
  }


  static List<int> _u32(int value) => [
        (value >> 24) & 0xff,
        (value >> 16) & 0xff,
        (value >> 8) & 0xff,
        value & 0xff,
      ];

  static List<int> _u64(int value) => [
        for (var shift = 56; shift >= 0; shift -= 8) (value >> shift) & 0xff,
      ];

  static int _readU32(List<int> bytes) =>
      (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];

  static int _readU64(List<int> bytes) {
    var value = 0;
    for (final byte in bytes) {
      value = (value << 8) | byte;
    }
    return value;
  }

  static Future<List<int>> _readExact(RandomAccessFile file, int length) async {
    final result = <int>[];
    while (result.length < length) {
      final part = await file.read(length - result.length);
      if (part.isEmpty) throw const FormatException('Fichier StrasseVault tronqué.');
      result.addAll(part);
    }
    return result;
  }

  static Future<enc.Encrypter> _fileEncrypter(
    Uint8List rootKey,
    List<int> salt,
    String purpose,
  ) async {
    final input = <int>[
      ...utf8.encode('PyramidVault/file/v1/'),
      ...utf8.encode(purpose),
      0,
      ...salt,
    ];
    final derived = crypto_hash.Hmac(crypto_hash.sha256, rootKey).convert(input).bytes;
    return enc.Encrypter(
      enc.AES(enc.Key(Uint8List.fromList(derived)), mode: enc.AESMode.gcm),
    );
  }

  /// Déchiffre un fichier scellé uniquement après déverrouillage de StrasseVault.
  /// Chaque bloc AES-GCM possède un nonce aléatoire et un compteur authentifié.
  static Future<void> restoreFile({
    required File sealedFile,
    required File clearFile,
    required String purpose,
    Uint8List? rootKeyOverride,
  }) async {
    final sealedBackup = File(sealedFile.path + '.bak');
    final temporary = File(clearFile.path + '.restore.tmp');

    if (!await sealedFile.exists() && await sealedBackup.exists()) {
      await sealedBackup.rename(sealedFile.path);
    }

    if (await temporary.exists()) {
      await eraseTemporaryFile(temporary);
    }

    if (await clearFile.exists()) {
      await sealFile(
        clearFile: clearFile,
        sealedFile: sealedFile,
        purpose: purpose,
        rootKeyOverride: rootKeyOverride,
      );
    }
    if (!await sealedFile.exists()) return;

    final rootKey = rootKeyOverride == null
        ? requireMasterKey()
        : Uint8List.fromList(rootKeyOverride);
    RandomAccessFile? input;
    RandomAccessFile? output;
    var outputClosed = false;
    var inputClosed = false;

    try {
      input = await sealedFile.open();
      output = await temporary.open(mode: FileMode.write);
      await protectPath(temporary.path);

      final magic = await _readExact(input!, 7);
      if (ascii.decode(magic) != 'PVFILE1') {
        throw const FormatException('Format de fichier StrasseVault invalide.');
      }
      final salt = await _readExact(input!, 16);
      final encrypter = await _fileEncrypter(rootKey, salt, purpose);
      var expectedIndex = 0;
      var finished = false;

      while (!finished) {
        final lengthBytes = await _readExact(input!, 4);
        final length = _readU32(lengthBytes);
        final iv = await _readExact(input!, 12);
        final encryptedLength = length == 0xffffffff ? 12 + 16 : 8 + length + 16;
        if (encryptedLength < 28 || encryptedLength > 8 + 1024 * 1024 + 16) {
          throw const FormatException('Taille de bloc StrasseVault invalide.');
        }
        final encryptedBytes = await _readExact(input!, encryptedLength);
        final clear = encrypter.decryptBytes(
          enc.Encrypted(Uint8List.fromList(encryptedBytes)),
          iv: enc.IV(Uint8List.fromList(iv)),
        );

        try {
          if (clear.length < 8 || _readU64(clear.sublist(0, 8)) != expectedIndex) {
            throw const FormatException('Ordre ou intégrité des blocs StrasseVault invalide.');
          }

          if (length == 0xffffffff) {
            if (clear.length != 12 || ascii.decode(clear.sublist(8)) != 'END1') {
              throw const FormatException('Fin du fichier StrasseVault invalide.');
            }
            finished = true;
          } else {
            if (clear.length != length + 8) {
              throw const FormatException('Longueur de bloc StrasseVault invalide.');
            }
            await output!.writeFrom(clear, 8);
            expectedIndex++;
          }
        } finally {
          clear.fillRange(0, clear.length, 0);
        }
      }

      if ((await input!.read(1)).isNotEmpty) {
        throw const FormatException('Données inattendues après le fichier StrasseVault.');
      }
      await output!.flush();
      await output!.close();
      outputClosed = true;
      await input!.close();
      inputClosed = true;

      if (await clearFile.exists()) await clearFile.delete();
      await temporary.rename(clearFile.path);
      await protectPath(clearFile.path);
      if (await sealedBackup.exists()) await sealedBackup.delete();
    } catch (_) {
      if (output != null && !outputClosed) {
        try {
          await output.close();
          outputClosed = true;
        } catch (_) {}
      }
      if (input != null && !inputClosed) {
        try {
          await input.close();
          inputClosed = true;
        } catch (_) {}
      }
      if (await temporary.exists()) {
        try {
          await eraseTemporaryFile(temporary);
        } catch (_) {}
      }

      if (await sealedBackup.exists()) {
        if (await sealedFile.exists()) await sealedFile.delete();
        await sealedBackup.rename(sealedFile.path);
        await restoreFile(
          sealedFile: sealedFile,
          clearFile: clearFile,
          purpose: purpose,
          rootKeyOverride: rootKeyOverride,
        );
        return;
      }

      if (await clearFile.exists()) {
        try {
          await sealFile(
            clearFile: clearFile,
            sealedFile: sealedFile,
            purpose: purpose,
            rootKeyOverride: rootKeyOverride,
          );
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (output != null && !outputClosed) {
        try {
          await output.close();
        } catch (_) {}
      }
      if (input != null && !inputClosed) {
        try {
          await input.close();
        } catch (_) {}
      }
      rootKey.fillRange(0, rootKey.length, 0);
    }
  }

  /// Scelle un fichier local par blocs authentifiés puis supprime son nom clair.
  /// La suppression logique ne garantit pas l'effacement physique des blocs SSD,
  /// snapshots système ou sauvegardes déjà créées.
  static Future<void> sealFile({
    required File clearFile,
    required File sealedFile,
    required String purpose,
    Uint8List? rootKeyOverride,
  }) async {
    if (!await clearFile.exists()) return;

    final rootKey = rootKeyOverride == null
        ? requireMasterKey()
        : Uint8List.fromList(rootKeyOverride);
    final temporary = File(sealedFile.path + '.tmp');
    final backup = File(sealedFile.path + '.bak');
    RandomAccessFile? input;
    RandomAccessFile? output;
    var outputClosed = false;
    var inputClosed = false;
    var temporaryTouched = false;

    try {
      final salt = _randomBytes(16);
      final encrypter = await _fileEncrypter(rootKey, salt, purpose);
      input = await clearFile.open();
      temporaryTouched = true;
      output = await temporary.open(mode: FileMode.write);
      await protectPath(temporary.path);

      await output!.writeFrom(ascii.encode('PVFILE1'));
      await output!.writeFrom(salt);
      var index = 0;
      while (true) {
        final chunk = await input!.read(1024 * 1024);
        if (chunk.isEmpty) break;
        try {
          final clear = Uint8List.fromList([..._u64(index), ...chunk]);
          try {
            final iv = _randomBytes(12);
            final encrypted = encrypter.encryptBytes(clear, iv: enc.IV(iv));
            await output!.writeFrom(_u32(chunk.length));
            await output!.writeFrom(iv);
            await output!.writeFrom(encrypted.bytes);
          } finally {
            clear.fillRange(0, clear.length, 0);
          }
        } finally {
          chunk.fillRange(0, chunk.length, 0);
        }
        index++;
      }

      final endMarker = Uint8List.fromList([..._u64(index), ...ascii.encode('END1')]);
      try {
        final endIv = _randomBytes(12);
        final encryptedEnd = encrypter.encryptBytes(endMarker, iv: enc.IV(endIv));
        await output!.writeFrom(_u32(0xffffffff));
        await output!.writeFrom(endIv);
        await output!.writeFrom(encryptedEnd.bytes);
      } finally {
        endMarker.fillRange(0, endMarker.length, 0);
      }

      await output!.flush();
      await output!.close();
      outputClosed = true;
      await input!.close();
      inputClosed = true;

      if (await backup.exists()) await backup.delete();
      if (await sealedFile.exists()) await sealedFile.rename(backup.path);
      try {
        await temporary.rename(sealedFile.path);
        await clearFile.delete();
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        if (!await sealedFile.exists() && await backup.exists()) {
          await backup.rename(sealedFile.path);
        }
        rethrow;
      }
    } catch (_) {
      if (output != null && !outputClosed) {
        try {
          await output.close();
          outputClosed = true;
        } catch (_) {}
      }
      if (input != null && !inputClosed) {
        try {
          await input.close();
          inputClosed = true;
        } catch (_) {}
      }
      if (temporaryTouched && await temporary.exists()) {
        try {
          await eraseTemporaryFile(temporary);
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (output != null && !outputClosed) {
        try {
          await output.close();
        } catch (_) {}
      }
      if (input != null && !inputClosed) {
        try {
          await input.close();
        } catch (_) {}
      }
      rootKey.fillRange(0, rootKey.length, 0);
    }
  }

  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12) {
      throw const StrasseVaultException('La phrase secrète doit contenir au moins 12 caractères.');
    }
    if (passphrase.length > 1024) {
      throw const StrasseVaultException('La phrase secrète est trop longue.');
    }
  }
}
