import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:cryptography/cryptography.dart' as cryptography;

class UnwrappedVaultEnvelope {
  final int version;
  final Uint8List masterKey;

  const UnwrappedVaultEnvelope({
    required this.version,
    required this.masterKey,
  });
}

class VaultEnvelopeCodec {
  static const String legacyAssociatedData = 'PyramidBrowser/PyramidVault/root-key/v1';
  static const String associatedData = 'PyramidBrowser/PyramidVault/root-key/v2';
  static const String formatName = 'PyramidVault';
  static const int keyLength = 32;

  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final Random _random = Random.secure();

  VaultEnvelopeCodec({
    this.memoryKiB = 64 * 1024,
    this.iterations = 3,
    this.parallelism = 1,
  }) {
    if (memoryKiB < 8 * parallelism || iterations < 1 || parallelism < 1) {
      throw ArgumentError('Paramètres Argon2id invalides.');
    }
  }

  Uint8List _randomBytes(int count) =>
      Uint8List.fromList(List<int>.generate(count, (_) => _random.nextInt(256)));

  Future<Uint8List> _deriveWrappingKey(
    String passphrase,
    List<int> salt, {
    int? memoryKiBOverride,
    int? iterationsOverride,
    int? parallelismOverride,
  }) {
    final saltCopy = Uint8List.fromList(salt);
    final memory = memoryKiBOverride ?? memoryKiB;
    final rounds = iterationsOverride ?? iterations;
    final lanes = parallelismOverride ?? parallelism;
    return Isolate.run<Uint8List>(() async {
      try {
        final algorithm = cryptography.Argon2id(
          memory: memory,
          parallelism: lanes,
          iterations: rounds,
          hashLength: keyLength,
        );
        final key = await algorithm.deriveKeyFromPassword(
          password: passphrase,
          nonce: saltCopy,
        );
        return Uint8List.fromList(await key.extractBytes());
      } finally {
        saltCopy.fillRange(0, saltCopy.length, 0);
      }
    });
  }

  Uint8List _combineWrappingKey(Uint8List passphraseKey, Uint8List deviceSecret) {
    if (deviceSecret.length != keyLength) {
      throw const FormatException('Le secret système StrasseVault est invalide.');
    }
    final message = <int>[
      ...utf8.encode('PyramidVault/device-wrap/v2'),
      0,
      ...deviceSecret,
    ];
    return Uint8List.fromList(
      crypto_hash.Hmac(crypto_hash.sha256, passphraseKey).convert(message).bytes,
    );
  }

  Future<Map<String, Object>> wrapMasterKey(
    Uint8List masterKey,
    String passphrase, {
    required Uint8List? deviceSecret,
    int version = 2,
  }) async {
    if (masterKey.length != keyLength) {
      throw const FormatException('La clé maître StrasseVault doit contenir 32 octets.');
    }
    if (version != 1 && version != 2) {
      throw const FormatException('Version StrasseVault non prise en charge.');
    }
    if (version == 2 && (deviceSecret == null || deviceSecret.length != keyLength)) {
      throw const FormatException('Le secret système StrasseVault est absent ou invalide.');
    }

    final salt = _randomBytes(16);
    final nonce = _randomBytes(12);
    final passphraseKey = await _deriveWrappingKey(passphrase, salt);
    Uint8List? wrappingKey;
    try {
      wrappingKey = version == 1
          ? Uint8List.fromList(passphraseKey)
          : _combineWrappingKey(passphraseKey, deviceSecret!);
      final box = await cryptography.AesGcm.with256bits().encrypt(
        masterKey,
        secretKey: cryptography.SecretKey(wrappingKey),
        nonce: nonce,
        aad: utf8.encode(version == 1 ? legacyAssociatedData : associatedData),
      );
      return <String, Object>{
        'format': formatName,
        'version': version,
        'kdf': 'Argon2id',
        'memoryKiB': memoryKiB,
        'iterations': iterations,
        'parallelism': parallelism,
        'keyWrap': version == 1 ? 'Argon2id' : 'Argon2id+OS-keychain-HMAC-SHA256',
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      };
    } finally {
      passphraseKey.fillRange(0, passphraseKey.length, 0);
      wrappingKey?.fillRange(0, wrappingKey.length, 0);
      salt.fillRange(0, salt.length, 0);
      nonce.fillRange(0, nonce.length, 0);
    }
  }

  Future<UnwrappedVaultEnvelope> unwrapMasterKey(
    Map<String, dynamic> document,
    String passphrase, {
    required Uint8List? deviceSecret,
  }) async {
    if (document['format'] != formatName || document['kdf'] != 'Argon2id') {
      throw const FormatException('Format StrasseVault non pris en charge.');
    }

    final memory = document['memoryKiB'];
    final rounds = document['iterations'];
    final lanes = document['parallelism'];
    if (memory is! int ||
        rounds is! int ||
        lanes is! int ||
        memory < 8 * lanes ||
        memory > 1024 * 1024 ||
        rounds < 1 ||
        rounds > 10 ||
        lanes < 1 ||
        lanes > 16) {
      throw const FormatException('Paramètres Argon2id StrasseVault invalides.');
    }

    final version = document['version'];
    if (version != 1 && version != 2) {
      throw const FormatException('Version StrasseVault non prise en charge.');
    }
    final salt = base64Decode(document['salt'] as String);
    final nonce = base64Decode(document['nonce'] as String);
    final ciphertext = base64Decode(document['ciphertext'] as String);
    final mac = base64Decode(document['mac'] as String);
    if (salt.length != 16 || nonce.length != 12 || mac.length != 16 || ciphertext.length != keyLength) {
      throw const FormatException('En-tête StrasseVault invalide.');
    }
    if (version == 2 && (deviceSecret == null || deviceSecret.length != keyLength)) {
      throw const FormatException('Le secret système StrasseVault est absent ou invalide.');
    }

    final passphraseKey = await _deriveWrappingKey(
      passphrase,
      salt,
      memoryKiBOverride: memory,
      iterationsOverride: rounds,
      parallelismOverride: lanes,
    );
    Uint8List? wrappingKey;
    List<int>? clear;
    try {
      wrappingKey = version == 1
          ? Uint8List.fromList(passphraseKey)
          : _combineWrappingKey(passphraseKey, deviceSecret!);
      final box = cryptography.SecretBox(
        ciphertext,
        nonce: nonce,
        mac: cryptography.Mac(mac),
      );
      clear = await cryptography.AesGcm.with256bits().decrypt(
        box,
        secretKey: cryptography.SecretKey(wrappingKey),
        aad: utf8.encode(version == 1 ? legacyAssociatedData : associatedData),
      );
      if (clear.length != keyLength) {
        throw const FormatException('La clé maître déchiffrée est invalide.');
      }
      return UnwrappedVaultEnvelope(
        version: version as int,
        masterKey: Uint8List.fromList(clear),
      );
    } finally {
      passphraseKey.fillRange(0, passphraseKey.length, 0);
      wrappingKey?.fillRange(0, wrappingKey.length, 0);
      clear?.fillRange(0, clear.length, 0);
      salt.fillRange(0, salt.length, 0);
      nonce.fillRange(0, nonce.length, 0);
      ciphertext.fillRange(0, ciphertext.length, 0);
      mac.fillRange(0, mac.length, 0);
    }
  }
}
