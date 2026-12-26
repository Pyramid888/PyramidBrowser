import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'vault_envelope.dart';

typedef VaultPathProtector = Future<void> Function(String path);

/// Transactional storage for the small StrasseVault master-key envelope.
/// A previous primary envelope remains available until a later unlock proves
/// that the newly committed envelope can actually be opened.
class VaultEnvelopeFileStore {
  final File file;
  final VaultEnvelopeCodec codec;
  final VaultPathProtector protectPath;

  VaultEnvelopeFileStore({
    required this.file,
    required this.codec,
    required this.protectPath,
  });

  File get backupFile => File('${file.path}.bak');
  File get verifiedFile => File('${file.path}.verified');
  File get temporaryFile => File('${file.path}.tmp');
  File get verifiedTemporaryFile => File('${verifiedFile.path}.tmp');
  File get restoreTemporaryFile => File('${file.path}.restore.tmp');

  Future<bool> _isReadableDocument(File candidate) async {
    if (!await candidate.exists()) return false;
    try {
      final decoded = jsonDecode(await candidate.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != VaultEnvelopeCodec.formatName ||
          (decoded['version'] != 1 && decoded['version'] != 2) ||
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
          ciphertext.length == VaultEnvelopeCodec.keyLength &&
          mac.length == 16;
    } catch (_) {
      return false;
    }
  }

  Future<void> recover() async {
    if (await verifiedTemporaryFile.exists()) {
      await verifiedTemporaryFile.delete();
    }

    var hasVerifiedCopy = false;
    if (await verifiedFile.exists()) {
      if (!await _isReadableDocument(verifiedFile)) {
        await verifiedFile.delete();
      } else {
        hasVerifiedCopy = true;
        final verifiedBytes = await verifiedFile.readAsBytes();
        final primaryBytes = await file.exists() ? await file.readAsBytes() : null;
        if (primaryBytes == null || !_constantTimeEquals(primaryBytes, verifiedBytes)) {
          if (await restoreTemporaryFile.exists()) {
            await restoreTemporaryFile.delete();
          }
          await restoreTemporaryFile.create(recursive: true);
          await restoreTemporaryFile.writeAsBytes(verifiedBytes, flush: true);
          await protectPath(restoreTemporaryFile.path);
          if (await file.exists()) await file.delete();
          await restoreTemporaryFile.rename(file.path);
          await protectPath(file.path);
        }
      }
    }

    if (!hasVerifiedCopy && await backupFile.exists()) {
      final mainIsReadable = await _isReadableDocument(file);
      if (!mainIsReadable) {
        final backupIsReadable = await _isReadableDocument(backupFile);
        if (!backupIsReadable) {
          throw const FormatException(
            'Le coffre principal et sa sauvegarde sont illisibles. Les fichiers de récupération ont été conservés.',
          );
        }
        if (await file.exists()) await file.delete();
        await backupFile.rename(file.path);
      }
    } else if (!hasVerifiedCopy &&
        !await file.exists() &&
        await temporaryFile.exists()) {
      // A temporary document is never promoted without its completed rename.
      await temporaryFile.delete();
    }

    if (await temporaryFile.exists()) await temporaryFile.delete();
    if (await restoreTemporaryFile.exists()) {
      await restoreTemporaryFile.delete();
    }
  }

  Future<void> writeAndVerify(
    Map<String, Object> document, {
    required String passphrase,
    required Uint8List deviceSecret,
    required List<int> masterKey,
  }) async {
    try {
      if (await verifiedTemporaryFile.exists()) await verifiedTemporaryFile.delete();
      if (await verifiedFile.exists()) await verifiedFile.delete();
      if (await temporaryFile.exists()) await temporaryFile.delete();
      await temporaryFile.create(recursive: true);
      await protectPath(temporaryFile.path);
      await temporaryFile.writeAsString(jsonEncode(document), flush: true);

      final dynamic decoded = jsonDecode(await temporaryFile.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != VaultEnvelopeCodec.formatName ||
          decoded['version'] != 2) {
        throw const FormatException('Écriture du coffre incomplète.');
      }

      final verified = await codec.unwrapMasterKey(
        decoded,
        passphrase,
        deviceSecret: deviceSecret,
      );
      try {
        if (!_constantTimeEquals(verified.masterKey, masterKey)) {
          throw const FormatException(
            'La vérification cryptographique du nouveau coffre a échoué.',
          );
        }
      } finally {
        verified.masterKey.fillRange(0, verified.masterKey.length, 0);
      }

      if (await backupFile.exists()) await backupFile.delete();
      if (await file.exists()) await file.rename(backupFile.path);

      try {
        await temporaryFile.rename(file.path);
        await protectPath(file.path);

        await file.copy(verifiedTemporaryFile.path);
        await protectPath(verifiedTemporaryFile.path);
        final primaryBytes = await file.readAsBytes();
        final verifiedBytes = await verifiedTemporaryFile.readAsBytes();
        if (!_constantTimeEquals(primaryBytes, verifiedBytes)) {
          throw const FormatException(
            'La copie de récupération StrasseVault ne correspond pas au document principal.',
          );
        }
        await verifiedTemporaryFile.rename(verifiedFile.path);
        await protectPath(verifiedFile.path);
      } catch (_) {
        if (await file.exists()) await file.delete();
        if (await verifiedFile.exists()) await verifiedFile.delete();
        if (await verifiedTemporaryFile.exists()) await verifiedTemporaryFile.delete();
        if (await backupFile.exists()) await backupFile.rename(file.path);
        rethrow;
      }

      // .bak supports rollback of an interrupted replacement. .verified is an
      // exact copy of the new, authenticated document and repairs later damage
      // without accepting the previous passphrase. Both remain until unlock.
    } catch (_) {
      if (await temporaryFile.exists()) {
        try {
          await temporaryFile.delete();
        } catch (_) {}
      }
      if (await verifiedTemporaryFile.exists()) {
        try {
          await verifiedTemporaryFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> acknowledgeSuccessfulUnlock() async {
    for (final candidate in [backupFile, verifiedFile, verifiedTemporaryFile]) {
      try {
        if (await candidate.exists()) await candidate.delete();
      } catch (_) {
        // Recovery-file cleanup must not invalidate an authenticated unlock.
      }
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
}
