import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/engine/windows/webview2_windows_engine.dart';

Future<File> _writeArchive(
  Directory directory,
  String name,
  Map<String, String> files,
) async {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final encoded = ZipEncoder().encode(archive);
  if (encoded == null) throw StateError('Unable to encode test archive.');
  final file = File(directory.path + '/' + name + '.zip');
  await file.writeAsBytes(encoded, flush: true);
  return file;
}

void main() {
  late Directory temporaryDirectory;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('strasse-webview2-extension-');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('reads a nested Chromium Manifest V3 archive and its permissions', () async {
    final archive = await _writeArchive(temporaryDirectory, 'valid', {
      'release/manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Example extension',
        'version': '2.4.1',
        'description': 'A test extension',
        'permissions': ['storage', 'tabs'],
        'host_permissions': ['https://example.com/*'],
      }),
      'release/background.js': 'self.addEventListener("install", () => {});',
    });

    final manifest = await WebView2ExtensionPackage.inspect(archive.path);

    expect(manifest.name, 'Example extension');
    expect(manifest.version, '2.4.1');
    expect(manifest.permissions, ['storage', 'tabs']);
    expect(manifest.hostPermissions, ['https://example.com/*']);
  });

  test('rejects Manifest V2 packages', () async {
    final archive = await _writeArchive(temporaryDirectory, 'manifest-v2', {
      'manifest.json': jsonEncode({
        'manifest_version': 2,
        'name': 'Legacy extension',
        'version': '1.0',
      }),
    });

    await expectLater(
      WebView2ExtensionPackage.inspect(archive.path),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects archives without exactly one manifest', () async {
    final missing = await _writeArchive(temporaryDirectory, 'missing-manifest', {
      'background.js': 'void 0;',
    });
    final duplicate = await _writeArchive(temporaryDirectory, 'duplicate-manifest', {
      'one/manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'One',
        'version': '1.0',
      }),
      'two/manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Two',
        'version': '1.0',
      }),
    });

    await expectLater(
      WebView2ExtensionPackage.inspect(missing.path),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      WebView2ExtensionPackage.inspect(duplicate.path),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects archive paths that escape the extension directory', () async {
    final archive = await _writeArchive(temporaryDirectory, 'unsafe-path', {
      '../manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Unsafe extension',
        'version': '1.0',
      }),
    });

    await expectLater(
      WebView2ExtensionPackage.inspect(archive.path),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects manifests without a name or version', () async {
    final archive = await _writeArchive(temporaryDirectory, 'incomplete-manifest', {
      'manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Incomplete extension',
      }),
    });

    await expectLater(
      WebView2ExtensionPackage.inspect(archive.path),
      throwsA(isA<FormatException>()),
    );
  });
}
