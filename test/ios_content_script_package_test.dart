import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/engine/ios_content_script_package.dart';

void main() {
  Future<File> makeZip(Directory root, Map<String, String> files) async {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    final bytes = ZipEncoder().encode(archive);
    if (bytes == null) throw StateError('Unable to build test ZIP.');
    final file = File('${root.path}/extension.zip');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  test('converts only supported static content scripts', () async {
    final root = await Directory.systemTemp.createTemp('strasse-ios-extension-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final zip = await makeZip(root, {
      'manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Reader',
        'version': '1.2.3',
        'content_scripts': [
          {
            'matches': ['https://*.example.com/*'],
            'js': ['content.js'],
            'css': ['style.css'],
            'run_at': 'document_start',
          },
        ],
      }),
      'content.js': 'window.strasseReaderLoaded = true;',
      'style.css': 'body { color: black; }',
    });

    final converted = await IosContentScriptPackage.convertZip(zip.path);
    addTearDown(() async {
      if (await converted.exists()) await converted.delete();
    });
    final source = await converted.readAsString();
    expect(source, contains('// @match https://*.example.com/*'));
    expect(source, contains('// @run-at start'));
    expect(source, contains('window.strasseReaderLoaded = true;'));
    expect(source, contains('body { color: black; }'));
  });

  test('rejects background workers instead of pretending they work on WKWebView', () async {
    final root = await Directory.systemTemp.createTemp('strasse-ios-extension-background-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final zip = await makeZip(root, {
      'manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Worker extension',
        'version': '1.0',
        'background': {'service_worker': 'background.js'},
        'content_scripts': [
          {'matches': ['https://example.com/*'], 'js': ['content.js']},
        ],
      }),
      'background.js': 'self.addEventListener("install", () => {});',
      'content.js': 'console.log("content");',
    });

    await expectLater(
      IosContentScriptPackage.convertZip(zip.path),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test('rejects content scripts that request the page main world', () async {
    final root = await Directory.systemTemp.createTemp('strasse-ios-extension-world-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final zip = await makeZip(root, {
      'manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Main world extension',
        'version': '1.0',
        'content_scripts': [
          {
            'matches': ['https://example.com/*'],
            'js': ['content.js'],
            'world': 'MAIN',
          },
        ],
      }),
      'content.js': 'console.log("main world");',
    });

    await expectLater(
      IosContentScriptPackage.convertZip(zip.path),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test('rejects extension resources that escape the archive root', () async {
    final root = await Directory.systemTemp.createTemp('strasse-ios-extension-path-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final zip = await makeZip(root, {
      'manifest.json': jsonEncode({
        'manifest_version': 2,
        'name': 'Unsafe path',
        'version': '1.0',
        'content_scripts': [
          {'matches': ['https://example.com/*'], 'js': ['../outside.js']},
        ],
      }),
      'outside.js': 'alert("should not load");',
    });

    await expectLater(
      IosContentScriptPackage.convertZip(zip.path),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects privileged WebExtension permissions', () async {
    final root = await Directory.systemTemp.createTemp('strasse-ios-extension-permissions-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final zip = await makeZip(root, {
      'manifest.json': jsonEncode({
        'manifest_version': 3,
        'name': 'Permissions extension',
        'version': '1.0',
        'permissions': ['storage'],
        'content_scripts': [
          {'matches': ['https://example.com/*'], 'js': ['content.js']},
        ],
      }),
      'content.js': 'console.log("content");',
    });

    await expectLater(
      IosContentScriptPackage.convertZip(zip.path),
      throwsA(isA<UnsupportedError>()),
    );
  });
}
