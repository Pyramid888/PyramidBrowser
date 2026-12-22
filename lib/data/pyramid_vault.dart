import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:cryptography/cryptography.dart' as cryptography;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';

import 'cipher.dart';

class PyramidVaultException implements Exception {
  final String message;
  const PyramidVaultException(this.message);

  @override
  String toString() => message;
}

/// Coffre maître local. La clé de données reste chiffrée au repos par une clé
/// dérivée de la phrase secrète de l'utilisateur avec Argon2id.
class PyramidVault {
  static const int _formatVersion = 1;
  static const int _memoryKiB = 64 * 1024;
  static const int _iterations = 3;
  static const int _parallelism = 1;
  static const int _keyLength = 32;
  static const String _associatedData = 'PyramidBrowser/PyramidVault/root-key/v1';

  static final Random _random = Random.secure();
  static const MethodChannel _platformChannel = MethodChannel('pyramid/engine');
  static Uint8List? _masterKey;
  static File? _vaultFile;

  static bool get isUnlocked => _masterKey != null;
  static bool get isConfigured => _vaultFile != null && _vaultFile!.existsSync();

  static Future<void> protectPath(String path) async {
    if (!Platform.isIOS) return;
    final protected = await _platformChannel.invokeMethod<bool>(
      'protectPath',
      {'path': path},
    );
    if (protected != true) {
      throw const PyramidVaultException('La protection des fichiers iOS n’a pas pu être appliquée.');
    }
  }

  /// Effacement logique best-effort des fichiers temporaires pouvant contenir du clair.
  /// Les SSD, snapshots et systèmes de fichiers journalisés ne garantissent pas
  /// l'effacement physique des anciens blocs.
  static Future<void> eraseTemporaryFile(File file) async {
    if (!await file.exists()) return;

    RandomAccessFile? handle;
    try {
      handle = await file.open(mode: FileMode.writeOnly);
      final length = await handle.length();
      final zeros = Uint8List(64 * 1024);
      await handle.setPosition(0);
      var remaining = length;
      while (remaining > 0) {
        final count = remaining < zeros.length ? remaining : zeros.length;
        await handle.writeFrom(zeros, 0, count);
        remaining -= count;
      }
      await handle.flush();
      await handle.truncate(0);
    } finally {
      if (handle != null) {
        await handle.close();
      }
    }

    if (await file.exists()) {
      await file.delete();
    }
  }

  static Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    await protectPath(support.path);
    final file = File(p.join(support.path, 'pyramid-vault.pvlt'));
    _vaultFile = file;
    return file;
  }

  static Future<bool> hasExistingVault() async => (await _file()).exists();

  static Uint8List _randomBytes(int count) =>
      Uint8List.fromList(List<int>.generate(count, (_) => _random.nextInt(256)));

  static Future<Uint8List> _deriveWrappingKey(String passphrase, Uint8List salt) async {
    final algorithm = cryptography.Argon2id(
      memory: _memoryKiB,
      parallelism: _parallelism,
      iterations: _iterations,
      hashLength: _keyLength,
    );
    final key = await algorithm.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  static Future<void> create(String passphrase) async {
    _validatePassphrase(passphrase);
    final file = await _file();
    if (await file.exists()) {
      throw const PyramidVaultException('Un coffre PyramidVault existe déjà. Déverrouillez-le plutôt que de le remplacer.');
    }

    // Conserve la clé des anciennes versions pour ne pas rendre leurs bases illisibles.
    final legacyKey = await KeyVault.readLegacyOrCreateMasterKey();
    final salt = _randomBytes(16);
    final nonce = _randomBytes(12);
    final wrappingKey = await _deriveWrappingKey(passphrase, salt);
    final algorithm = cryptography.AesGcm.with256bits();
    final box = await algorithm.encrypt(
      legacyKey,
      secretKey: cryptography.SecretKey(wrappingKey),
      nonce: nonce,
      aad: utf8.encode(_associatedData),
    );
    wrappingKey.fillRange(0, wrappingKey.length, 0);

    final document = <String, Object>{
      'format': 'PyramidVault',
      'version': _formatVersion,
      'kdf': 'Argon2id',
      'memoryKiB': _memoryKiB,
      'iterations': _iterations,
      'parallelism': _parallelism,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };

    final temporary = File('${file.path}.tmp');
    try {
      await temporary.create(recursive: true);
      await protectPath(temporary.path);
      await temporary.writeAsString(jsonEncode(document), flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);

      // La copie de migration n'est supprimée qu'après écriture vérifiée du coffre.
      await KeyVault.eraseLegacyMasterKey();
      _masterKey = Uint8List.fromList(legacyKey);
      legacyKey.fillRange(0, legacyKey.length, 0);
    } catch (error) {
      if (await temporary.exists()) await temporary.delete();
      if (await file.exists()) await file.delete();
      legacyKey.fillRange(0, legacyKey.length, 0);
      rethrow;
    }
  }

  static Future<void> unlock(String passphrase) async {
    await lock();
    if (passphrase.isEmpty) {
      throw const PyramidVaultException('Saisissez la phrase secrète du coffre.');
    }
    final file = await _file();
    final backup = File(file.path + '.bak');
    final temporary = File(file.path + '.tmp');

    // Récupération transactionnelle si l'application s'est arrêtée pendant
    // le changement de phrase secrète.
    if (!await file.exists() && await backup.exists()) {
      await backup.rename(file.path);
    } else if (await file.exists() && await backup.exists()) {
      await backup.delete();
    }
    if (await temporary.exists()) {
      await temporary.delete();
    }
    if (!await file.exists()) {
      throw const PyramidVaultException('Le coffre PyramidVault n’a pas encore été créé.');
    }

    try {
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != 'PyramidVault' ||
          decoded['version'] != _formatVersion ||
          decoded['kdf'] != 'Argon2id' ||
          decoded['memoryKiB'] != _memoryKiB ||
          decoded['iterations'] != _iterations ||
          decoded['parallelism'] != _parallelism) {
        throw const FormatException('Format PyramidVault non pris en charge.');
      }

      final salt = base64Decode(decoded['salt'] as String);
      final nonce = base64Decode(decoded['nonce'] as String);
      final ciphertext = base64Decode(decoded['ciphertext'] as String);
      final mac = base64Decode(decoded['mac'] as String);
      if (salt.length != 16 || nonce.length != 12 || mac.length != 16 || ciphertext.length != _keyLength) {
        throw const FormatException('En-tête PyramidVault invalide.');
      }

      final wrappingKey = await _deriveWrappingKey(passphrase, Uint8List.fromList(salt));
      late List<int> clear;
      try {
        final box = cryptography.SecretBox(
          ciphertext,
          nonce: nonce,
          mac: cryptography.Mac(mac),
        );
        clear = await cryptography.AesGcm.with256bits().decrypt(
          box,
          secretKey: cryptography.SecretKey(wrappingKey),
          aad: utf8.encode(_associatedData),
        );
      } finally {
        wrappingKey.fillRange(0, wrappingKey.length, 0);
      }
      if (clear.length != _keyLength) {
        clear.fillRange(0, clear.length, 0);
        throw const FormatException('Clé du coffre invalide.');
      }

      _masterKey = Uint8List.fromList(clear);
      clear.fillRange(0, clear.length, 0);
    } on PyramidVaultException {
      rethrow;
    } catch (_) {
      throw const PyramidVaultException('Phrase secrète incorrecte ou coffre endommagé.');
    }
  }

  static Uint8List requireMasterKey() {
    final key = _masterKey;
    if (key == null) {
      throw const PyramidVaultException('PyramidVault est verrouillé. Déverrouillez le coffre pour continuer.');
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
      if (raw.length < 28) throw const FormatException('Secret PyramidVault tronqué.');
      final key = enc.Key(Uint8List.fromList(digest.bytes));
      final nonce = enc.IV(Uint8List.fromList(raw.sublist(0, 12)));
      final encrypted = enc.Encrypted(Uint8List.fromList(raw.sublist(12)));
      return enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm))
          .decrypt(encrypted, iv: nonce);
    } catch (_) {
      throw const PyramidVaultException('Secret illisible ou données corrompues dans PyramidVault.');
    }
  }

  static Future<void> changePassphrase(String currentPassphrase, String newPassphrase) async {
    _validatePassphrase(newPassphrase);
    if (!isUnlocked) await unlock(currentPassphrase);

    final file = await _file();
    final backup = File(file.path + '.bak');
    final temporary = File(file.path + '.tmp');
    final currentKey = requireMasterKey();
    Uint8List? wrappingKey;

    try {
      final salt = _randomBytes(16);
      final nonce = _randomBytes(12);
      wrappingKey = await _deriveWrappingKey(newPassphrase, salt);
      final box = await cryptography.AesGcm.with256bits().encrypt(
        currentKey,
        secretKey: cryptography.SecretKey(wrappingKey),
        nonce: nonce,
        aad: utf8.encode(_associatedData),
      );

      final document = <String, Object>{
        'format': 'PyramidVault',
        'version': _formatVersion,
        'kdf': 'Argon2id',
        'memoryKiB': _memoryKiB,
        'iterations': _iterations,
        'parallelism': _parallelism,
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      };

      if (await temporary.exists()) await temporary.delete();
      await temporary.create(recursive: true);
      await protectPath(temporary.path);
      await temporary.writeAsString(jsonEncode(document), flush: true);

      if (await backup.exists()) await backup.delete();
      if (await file.exists()) await file.rename(backup.path);

      try {
        await temporary.rename(file.path);
        await protectPath(file.path);
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        if (!await file.exists() && await backup.exists()) {
          await backup.rename(file.path);
        }
        rethrow;
      }
    } finally {
      wrappingKey?.fillRange(0, wrappingKey.length, 0);
      currentKey.fillRange(0, currentKey.length, 0);
    }
  }

  static Future<void> lock() async {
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
      if (part.isEmpty) throw const FormatException('Fichier PyramidVault tronqué.');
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

  /// Déchiffre un fichier scellé uniquement après déverrouillage de PyramidVault.
  /// Chaque bloc AES-GCM possède un nonce aléatoire et un compteur authentifié.
  static Future<void> restoreFile({
    required File sealedFile,
    required File clearFile,
    required String purpose,
  }) async {
    final sealedBackup = File(sealedFile.path + '.bak');
    final temporary = File(clearFile.path + '.restore.tmp');

    if (!await sealedFile.exists() && await sealedBackup.exists()) {
      await sealedBackup.rename(sealedFile.path);
    } else if (await sealedFile.exists() && await sealedBackup.exists()) {
      await sealedBackup.delete();
    }

    // Une restauration interrompue ne doit jamais laisser un bloc partiellement
    // déchiffré être réutilisé au prochain démarrage.
    if (await temporary.exists()) {
      await eraseTemporaryFile(temporary);
    }

    // Même un profil créé avant l'activation du coffre doit être scellé.
    // Si les deux versions existent, la version claire est la dernière écriture
    // possible après un arrêt brutal et remplace donc l'ancien coffre.
    if (await clearFile.exists()) {
      await sealFile(clearFile: clearFile, sealedFile: sealedFile, purpose: purpose);
    }
    if (!await sealedFile.exists()) return;

    final rootKey = requireMasterKey();
    final input = await sealedFile.open();
    final output = await temporary.open(mode: FileMode.write);
    var outputClosed = false;
    try {
      await protectPath(temporary.path);
      final magic = await _readExact(input, 7);
      if (ascii.decode(magic) != 'PVFILE1') {
        throw const FormatException('Format de fichier PyramidVault invalide.');
      }
      final salt = await _readExact(input, 16);
      final encrypter = await _fileEncrypter(rootKey, salt, purpose);
      var expectedIndex = 0;
      var finished = false;

      while (!finished) {
        final lengthBytes = await _readExact(input, 4);
        final length = _readU32(lengthBytes);
        final iv = await _readExact(input, 12);
        final encryptedLength = length == 0xffffffff ? 12 + 16 : 8 + length + 16;
        if (encryptedLength < 28 || encryptedLength > 8 + 1024 * 1024 + 16) {
          throw const FormatException('Taille de bloc PyramidVault invalide.');
        }
        final encryptedBytes = await _readExact(input, encryptedLength);
        final clear = encrypter.decryptBytes(
          enc.Encrypted(Uint8List.fromList(encryptedBytes)),
          iv: enc.IV(Uint8List.fromList(iv)),
        );
        if (clear.length < 8 || _readU64(clear.sublist(0, 8)) != expectedIndex) {
          clear.fillRange(0, clear.length, 0);
          throw const FormatException('Ordre ou intégrité des blocs PyramidVault invalide.');
        }

        if (length == 0xffffffff) {
          if (clear.length != 12 || ascii.decode(clear.sublist(8)) != 'END1') {
            clear.fillRange(0, clear.length, 0);
            throw const FormatException('Fin du fichier PyramidVault invalide.');
          }
          finished = true;
        } else {
          if (clear.length != length + 8) {
            clear.fillRange(0, clear.length, 0);
            throw const FormatException('Longueur de bloc PyramidVault invalide.');
          }
          await output.writeFrom(clear, 8);
          expectedIndex++;
        }
        clear.fillRange(0, clear.length, 0);
      }

      if ((await input.read(1)).isNotEmpty) {
        throw const FormatException('Données inattendues après le fichier PyramidVault.');
      }
      await output.flush();
      await output.close();
      outputClosed = true;
      if (await clearFile.exists()) await clearFile.delete();
      await temporary.rename(clearFile.path);
      await protectPath(clearFile.path);
    } catch (_) {
      if (!outputClosed) await output.close();
      if (await temporary.exists()) {
        await eraseTemporaryFile(temporary);
      }
      // Si la protection de fichier iOS échoue après renommage, on remet
      // immédiatement le contenu sous chiffrement avant de remonter l'erreur.
      if (await clearFile.exists()) {
        try {
          await sealFile(clearFile: clearFile, sealedFile: sealedFile, purpose: purpose);
        } catch (_) {}
      }
      rethrow;
    } finally {
      await input.close();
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
  }) async {
    if (!await clearFile.exists()) return;
    final rootKey = requireMasterKey();
    final salt = _randomBytes(16);
    final encrypter = await _fileEncrypter(rootKey, salt, purpose);
    final input = await clearFile.open();
    final temporary = File(sealedFile.path + '.tmp');
    final backup = File(sealedFile.path + '.bak');
    final output = await temporary.open(mode: FileMode.write);
    var outputClosed = false;
    try {
      await protectPath(temporary.path);
      await output.writeFrom(ascii.encode('PVFILE1'));
      await output.writeFrom(salt);
      var index = 0;
      while (true) {
        final chunk = await input.read(1024 * 1024);
        if (chunk.isEmpty) break;
        final clear = Uint8List.fromList([..._u64(index), ...chunk]);
        final iv = _randomBytes(12);
        final encrypted = encrypter.encryptBytes(clear, iv: enc.IV(iv));
        await output.writeFrom(_u32(chunk.length));
        await output.writeFrom(iv);
        await output.writeFrom(encrypted.bytes);
        clear.fillRange(0, clear.length, 0);
        index++;
      }

      final endMarker = Uint8List.fromList([..._u64(index), ...ascii.encode('END1')]);
      final endIv = _randomBytes(12);
      final encryptedEnd = encrypter.encryptBytes(endMarker, iv: enc.IV(endIv));
      await output.writeFrom(_u32(0xffffffff));
      await output.writeFrom(endIv);
      await output.writeFrom(encryptedEnd.bytes);
      endMarker.fillRange(0, endMarker.length, 0);
      await output.flush();
      await output.close();
      outputClosed = true;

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
      if (!outputClosed) await output.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    } finally {
      await input.close();
      rootKey.fillRange(0, rootKey.length, 0);
    }
  }


  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12) {
      throw const PyramidVaultException('La phrase secrète doit contenir au moins 12 caractères.');
    }
    if (passphrase.length > 1024) {
      throw const PyramidVaultException('La phrase secrète est trop longue.');
    }
  }
}
