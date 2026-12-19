import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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
  static Uint8List? _masterKey;
  static File? _vaultFile;

  static bool get isUnlocked => _masterKey != null;
  static bool get isConfigured => _vaultFile != null && _vaultFile!.existsSync();

  static Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final file = File(p.join(support.path, 'pyramid-vault.pvlt'));
    _vaultFile = file;
    return file;
  }

  static Future<bool> hasExistingVault() async => (await _file()).exists();

  static Uint8List _randomBytes(int count) =>
      Uint8List.fromList(List<int>.generate(count, (_) => _random.nextInt(256)));

  static Future<Uint8List> _deriveWrappingKey(String passphrase, Uint8List salt) async {
    final algorithm = crypto.Argon2id(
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
    final algorithm = crypto.AesGcm.with256bits();
    final box = await algorithm.encrypt(
      legacyKey,
      secretKey: crypto.SecretKey(wrappingKey),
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
      await temporary.writeAsString(jsonEncode(document), flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);

      // La copie de migration n'est supprimée qu'après écriture vérifiée du coffre.
      await KeyVault.eraseLegacyMasterKey();
      _masterKey = Uint8List.fromList(legacyKey);
    } catch (error) {
      if (await temporary.exists()) await temporary.delete();
      if (await file.exists()) await file.delete();
      legacyKey.fillRange(0, legacyKey.length, 0);
      rethrow;
    }
  }

  static Future<void> unlock(String passphrase) async {
    if (passphrase.isEmpty) {
      throw const PyramidVaultException('Saisissez la phrase secrète du coffre.');
    }
    final file = await _file();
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
      final box = crypto.SecretBox(
        ciphertext,
        nonce: nonce,
        mac: crypto.Mac(mac),
      );
      final clear = await crypto.AesGcm.with256bits().decrypt(
        box,
        secretKey: crypto.SecretKey(wrappingKey),
        aad: utf8.encode(_associatedData),
      );
      wrappingKey.fillRange(0, wrappingKey.length, 0);
      if (clear.length != _keyLength) {
        clear.fillRange(0, clear.length, 0);
        throw const FormatException('Clé du coffre invalide.');
      }

      lock();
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

  static Future<void> changePassphrase(String currentPassphrase, String newPassphrase) async {
    _validatePassphrase(newPassphrase);
    if (!isUnlocked) await unlock(currentPassphrase);
    final file = await _file();
    final currentKey = requireMasterKey();
    final salt = _randomBytes(16);
    final nonce = _randomBytes(12);
    final wrappingKey = await _deriveWrappingKey(newPassphrase, salt);
    final box = await crypto.AesGcm.with256bits().encrypt(
      currentKey,
      secretKey: crypto.SecretKey(wrappingKey),
      nonce: nonce,
      aad: utf8.encode(_associatedData),
    );
    wrappingKey.fillRange(0, wrappingKey.length, 0);
    currentKey.fillRange(0, currentKey.length, 0);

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
    await temporary.writeAsString(jsonEncode(document), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  static Future<void> lock() async {
    final key = _masterKey;
    if (key != null) key.fillRange(0, key.length, 0);
    _masterKey = null;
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
