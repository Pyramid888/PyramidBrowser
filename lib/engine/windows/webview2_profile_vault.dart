import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:path/path.dart' as p;

class WebView2ProfileVault {
  final Directory profileDirectory;
  final File vaultFile;
  final Uint8List masterKey;
  final Random _random = Random.secure();

  WebView2ProfileVault({
    required this.profileDirectory,
    required this.vaultFile,
    required this.masterKey,
  });

  Uint8List get _encryptionKey {
    final digest = Hmac(sha256, masterKey)
        .convert(utf8.encode('pyramidbrowser-webview2-profile-vault-v1'));
    return Uint8List.fromList(digest.bytes);
  }

  enc.Encrypter get _encrypter => enc.Encrypter(
        enc.AES(enc.Key(_encryptionKey), mode: enc.AESMode.gcm),
      );

  void dispose() {
    masterKey.fillRange(0, masterKey.length, 0);
  }

  Future<Archive> _decodeArchiveBytes(List<int> bytes) async {
    if (bytes.length < 17 || ascii.decode(bytes.sublist(0, 5), allowInvalid: true) != 'PVLT1') {
      throw const FormatException('Le coffre de profil WebView2 est invalide.');
    }
    final iv = enc.IV(Uint8List.fromList(bytes.sublist(5, 17)));
    final encrypted = enc.Encrypted(Uint8List.fromList(bytes.sublist(17)));
    List<int>? clear;
    try {
      clear = _encrypter.decryptBytes(encrypted, iv: iv);
      return ZipDecoder().decodeBytes(clear, verify: true);
    } catch (_) {
      throw const FormatException('Le contenu chiffré du profil WebView2 est illisible ou altéré.');
    } finally {
      if (clear != null) clear.fillRange(0, clear.length, 0);
    }
  }

  Future<void> _recoverVaultFileState() async {
    final backup = File('${vaultFile.path}.bak');
    final temporary = File('${vaultFile.path}.tmp');
    if (!await vaultFile.exists() && await backup.exists()) {
      await backup.rename(vaultFile.path);
    }
    if (await temporary.exists()) await temporary.delete();
    if (await vaultFile.exists() && await backup.exists()) {
      try {
        await _decodeArchiveBytes(await vaultFile.readAsBytes());
        await backup.delete();
      } catch (_) {
        await vaultFile.delete();
        await backup.rename(vaultFile.path);
      }
    }
  }

  Future<void> restore() async {
    await _recoverVaultFileState();

    final deletingDirectory = Directory('${profileDirectory.path}.sealed.tmp');
    final temporaryDirectory = Directory('${profileDirectory.path}.restore.tmp');
    final interruptedRestore = await temporaryDirectory.exists();
    final interruptedSeal = await deletingDirectory.exists();

    Archive? archive;
    if (interruptedRestore || interruptedSeal) {
      // The encrypted archive is the only complete source after an interrupted
      // extraction or profile-directory cleanup. Authenticate it before deleting
      // either directory so a damaged archive never destroys the remaining data.
      if (!await vaultFile.exists()) {
        throw const FormatException(
          'Une opération de profil WebView2 a été interrompue sans archive de récupération.',
        );
      }
      archive = await _decodeArchiveBytes(await vaultFile.readAsBytes());
      if (await deletingDirectory.exists()) {
        await deletingDirectory.delete(recursive: true);
      }
      if (await profileDirectory.exists()) {
        await profileDirectory.delete(recursive: true);
      }
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    } else if (await _directoryHasFiles(profileDirectory)) {
      await seal();
    } else if (await profileDirectory.exists()) {
      await profileDirectory.delete(recursive: true);
    }

    if (!await vaultFile.exists()) {
      await profileDirectory.create(recursive: true);
      return;
    }

    archive ??= await _decodeArchiveBytes(await vaultFile.readAsBytes());
    await temporaryDirectory.create(recursive: true);
    try {
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        if (name.startsWith('/') || name.split('/').contains('..')) {
          throw const FormatException('Le coffre WebView2 contient un chemin non valide.');
        }
        final destination = p.normalize(p.join(temporaryDirectory.path, name));
        if (!p.isWithin(temporaryDirectory.path, destination)) {
          throw const FormatException('Le coffre WebView2 contient un chemin hors profil.');
        }
        final file = File(destination);
        await file.parent.create(recursive: true);
        final data = entry.content;
        if (data is List<int>) {
          await file.writeAsBytes(data, flush: true);
        } else {
          throw const FormatException('Un fichier du coffre WebView2 ne peut pas être décodé.');
        }
      }

      if (await profileDirectory.exists()) {
        await profileDirectory.delete(recursive: true);
      }
      await temporaryDirectory.rename(profileDirectory.path);
    } catch (_) {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<void> seal() async {
    if (!await profileDirectory.exists()) return;
    final archive = Archive();
    var fileCount = 0;

    await for (final entity in profileDirectory.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final relative = p.relative(entity.path, from: profileDirectory.path);
      if (_isTransient(relative)) continue;
      final data = await entity.readAsBytes();
      final name = relative.split(p.separator).join('/');
      archive.addFile(ArchiveFile(name, data.length, data));
      fileCount++;
    }

    if (fileCount > 0) {
      final zipBytes = ZipEncoder().encode(archive);
      if (zipBytes == null || zipBytes.isEmpty) {
        throw StateError('Impossible de compresser le profil WebView2.');
      }
      final iv = enc.IV(Uint8List.fromList(
        List<int>.generate(12, (_) => _random.nextInt(256)),
      ));
      final encrypted = _encrypter.encryptBytes(zipBytes, iv: iv);
      final payload = <int>[
        ...ascii.encode('PVLT1'),
        ...iv.bytes,
        ...encrypted.bytes,
      ];

      await vaultFile.parent.create(recursive: true);
      final temporary = File('${vaultFile.path}.tmp');
      final backup = File('${vaultFile.path}.bak');
      if (await temporary.exists()) await temporary.delete();
      await temporary.writeAsBytes(payload, flush: true);
      await _decodeArchiveBytes(await temporary.readAsBytes());

      if (await backup.exists()) await backup.delete();
      if (await vaultFile.exists()) await vaultFile.rename(backup.path);
      try {
        await temporary.rename(vaultFile.path);
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        if (!await vaultFile.exists() && await backup.exists()) {
          await backup.rename(vaultFile.path);
        }
        rethrow;
      }
    }

    final deletingDirectory = Directory('${profileDirectory.path}.sealed.tmp');
    if (await deletingDirectory.exists()) {
      await deletingDirectory.delete(recursive: true);
    }
    await profileDirectory.rename(deletingDirectory.path);
    await deletingDirectory.delete(recursive: true);
  }

  Future<bool> _directoryHasFiles(Directory directory) async {
    if (!await directory.exists()) return false;
    await for (final entity in directory.list(recursive: true, followLinks: false)) {
      if (entity is File && !_isTransient(p.relative(entity.path, from: directory.path))) {
        return true;
      }
    }
    return false;
  }

  bool _isTransient(String relativePath) {
    final normalized = relativePath.replaceAll('\\', '/');
    const transientDirectories = {
      'Cache/',
      'Code Cache/',
      'GPUCache/',
      'GrShaderCache/',
      'ShaderCache/',
      'DawnCache/',
      'Crashpad/',
      'Crash Reports/',
      'BrowserMetrics/',
      'Service Worker/CacheStorage/',
      'WebStorage/CacheStorage/',
    };
    if (transientDirectories.any(normalized.startsWith)) return true;

    final parts = normalized.split('/');
    const transientSegments = {
      'Cache',
      'Cache_Data',
      'Code Cache',
      'GPUCache',
      'GrShaderCache',
      'ShaderCache',
      'DawnCache',
      'Crashpad',
      'Crash Reports',
      'BrowserMetrics',
    };
    if (parts.any(transientSegments.contains)) return true;

    final name = parts.isEmpty ? normalized : parts.last;
    return name.endsWith('.lock') ||
        name.endsWith('.tmp') ||
        name == 'SingletonLock' ||
        name == 'SingletonCookie' ||
        name == 'SingletonSocket' ||
        name == 'DevToolsActivePort' ||
        name == 'LOCK';
  }
}
