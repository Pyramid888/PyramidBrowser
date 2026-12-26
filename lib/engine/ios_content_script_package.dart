import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

/// Converts the static content-script subset that WKWebView can execute.
/// Background workers and privileged WebExtension APIs are rejected explicitly.
class IosContentScriptPackage {
  static const int _maxArchiveBytes = 50 * 1024 * 1024;
  static const int _maxExpandedBytes = 40 * 1024 * 1024;
  static const int _maxEntries = 1000;
  static const int _maxEntryBytes = 8 * 1024 * 1024;

  static String _safePath(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    if (normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized) ||
        normalized.split('/').contains('..')) {
      throw const FormatException('L’archive contient un chemin interdit.');
    }
    return normalized.split('/').where((part) => part.isNotEmpty && part != '.').join('/');
  }

  static Future<File> convertZip(String zipPath) async {
    final archiveBytes = await File(zipPath).readAsBytes();
    if (archiveBytes.isEmpty || archiveBytes.length > _maxArchiveBytes) {
      throw const FormatException('L’archive d’extension dépasse 50 Mo.');
    }

    final archive = ZipDecoder().decodeBytes(archiveBytes, verify: true);
    if (archive.files.length > _maxEntries) {
      throw const FormatException('L’archive contient trop de fichiers.');
    }

    var expandedSize = 0;
    for (final entry in archive.files) {
      if (entry.isSymbolicLink) {
        throw const FormatException('Les liens symboliques ne sont pas acceptés dans une extension iOS.');
      }
      if (!entry.isFile) continue;
      _safePath(entry.name);
      if (entry.size < 0 || entry.size > _maxEntryBytes) {
        throw const FormatException('Un fichier de l’extension dépasse 8 Mo.');
      }
      expandedSize += entry.size;
      if (expandedSize > _maxExpandedBytes) {
        throw const FormatException('La taille décompressée de l’extension dépasse 40 Mo.');
      }
    }

    final manifests = archive.files.where(
      (entry) => entry.isFile && _safePath(entry.name) == 'manifest.json',
    ).toList();
    if (manifests.length != 1) {
      throw const FormatException('L’archive doit contenir exactement un manifest.json à sa racine.');
    }

    final manifestBytes = manifests.single.content;
    if (manifestBytes is! List<int>) {
      throw const FormatException('Le manifeste de l’extension ne peut pas être lu.');
    }
    final dynamic decoded = jsonDecode(utf8.decode(manifestBytes));
    if (decoded is! Map<String, dynamic> ||
        (decoded['manifest_version'] != 2 && decoded['manifest_version'] != 3)) {
      throw const FormatException('Le manifeste doit être une WebExtension Manifest V2 ou V3.');
    }
    final manifest = decoded;
    final name = (manifest['name'] as String? ?? '').trim();
    final version = (manifest['version'] as String? ?? '').trim();
    if (name.isEmpty || version.isEmpty) {
      throw const FormatException('Le manifeste doit déclarer un nom et une version.');
    }

    const unsupportedFeatures = [
      'background',
      'permissions',
      'host_permissions',
      'browser_action',
      'page_action',
      'action',
      'options_page',
      'options_ui',
      'commands',
      'web_accessible_resources',
    ];
    for (final feature in unsupportedFeatures) {
      final value = manifest[feature];
      if (value == null || value == false || value == '') continue;
      if (value is List && value.isEmpty) continue;
      if (value is Map && value.isEmpty) continue;
      throw UnsupportedError(
        'Cette extension utilise "' + feature + '", qui n’est pas pris en charge par le mode scripts WKWebView.',
      );
    }

    final rawScripts = manifest['content_scripts'];
    if (rawScripts is! List || rawScripts.isEmpty) {
      throw UnsupportedError(
        'Cette extension ne contient aucun content_script compatible avec WKWebView.',
      );
    }

    String readAsset(String name) {
      final path = _safePath(name);
      if (path.isEmpty) {
        throw const FormatException('Chemin de ressource vide dans le manifeste.');
      }
      final matches = archive.files.where(
        (entry) => entry.isFile && _safePath(entry.name) == path,
      ).toList();
      if (matches.length != 1) {
        throw FormatException('Fichier référencé absent ou dupliqué dans l’extension : ' + path);
      }
      final bytes = matches.single.content;
      if (bytes is! List<int>) {
        throw FormatException('Fichier référencé illisible dans l’extension : ' + path);
      }
      return utf8.decode(bytes, allowMalformed: true);
    }

    final scripts = <Map<String, List<String>>>[];
    final matches = <String>{};
    String? runAt;
    for (final rawScript in rawScripts) {
      if (rawScript is! Map<String, dynamic>) {
        throw const FormatException('Entrée content_script invalide dans le manifeste.');
      }
      final script = rawScript;
      if (script['all_frames'] == true ||
          (script['world'] != null && script['world'] != 'ISOLATED') ||
          script['match_about_blank'] == true ||
          script['match_origin_as_fallback'] == true ||
          (script['exclude_matches'] is List && (script['exclude_matches'] as List).isNotEmpty) ||
          (script['include_globs'] is List && (script['include_globs'] as List).isNotEmpty) ||
          (script['exclude_globs'] is List && (script['exclude_globs'] as List).isNotEmpty)) {
        throw UnsupportedError(
          'Cette extension utilise des règles de ciblage de frames ou d’exclusion non disponibles dans le mode iOS.',
        );
      }

      final scriptMatches = script['matches'];
      if (scriptMatches is! List ||
          scriptMatches.isEmpty ||
          !scriptMatches.every((item) => item is String)) {
        throw const FormatException('Chaque content_script doit déclarer au moins une règle matches.');
      }
      for (final match in scriptMatches.cast<String>()) {
        if (match != '<all_urls>' &&
            !match.startsWith('http://') &&
            !match.startsWith('https://')) {
          throw UnsupportedError('Schéma de match non pris en charge par WKWebView : ' + match + '.');
        }
        if (match.contains('\n') || match.contains('\r')) {
          throw const FormatException('Une règle matches contient un saut de ligne interdit.');
        }
        matches.add(match);
      }

      final requestedRunAt = script['run_at'] as String? ?? 'document_idle';
      if (requestedRunAt != 'document_start' &&
          requestedRunAt != 'document_end' &&
          requestedRunAt != 'document_idle') {
        throw UnsupportedError('Moment d’injection non pris en charge : ' + requestedRunAt + '.');
      }
      final normalizedRunAt = requestedRunAt == 'document_start' ? 'start' : 'end';
      if (runAt != null && runAt != normalizedRunAt) {
        throw UnsupportedError(
          'Les scripts de cette archive demandent des moments d’injection différents.',
        );
      }
      runAt = normalizedRunAt;

      final jsFiles = script['js'] as List? ?? const [];
      final cssFiles = script['css'] as List? ?? const [];
      if (jsFiles.any((item) => item is! String) ||
          cssFiles.any((item) => item is! String)) {
        throw const FormatException('Les fichiers JS/CSS du manifeste doivent être des chemins texte.');
      }
      if (jsFiles.isEmpty && cssFiles.isEmpty) {
        throw const FormatException('Un content_script ne référence aucun fichier JS ou CSS.');
      }

      scripts.add({
        'js': [for (final item in jsFiles.cast<String>()) readAsset(item)],
        'css': [for (final item in cssFiles.cast<String>()) readAsset(item)],
      });
    }

    if (matches.isEmpty) {
      throw const FormatException('Aucune règle de correspondance ne peut être appliquée.');
    }

    String safeHeader(String value) => value.replaceAll(RegExp(r'[\r\n]'), ' ');
    final output = StringBuffer()
      ..writeln('// ==UserScript==')
      ..writeln('// @name ' + safeHeader(name))
      ..writeln('// @version ' + safeHeader(version))
      ..writeln('// @description ' + safeHeader((manifest['description'] as String?) ?? 'WebExtension compatible WKWebView'));
    for (final match in matches) {
      output.writeln('// @match ' + (match == '<all_urls>' ? '*' : match));
    }
    output
      ..writeln('// @run-at ' + (runAt ?? 'end'))
      ..writeln('// ==/UserScript==');

    for (final script in scripts) {
      for (final css in script['css']!) {
        output.writeln(
          '(function(){var s=document.createElement("style");s.textContent=' +
              jsonEncode(css) +
              ';(document.head||document.documentElement).appendChild(s);})();',
        );
      }
      for (final js in script['js']!) {
        output.writeln(js);
      }
    }

    final outputFile = File(
      Directory.systemTemp.path +
          '/strasse-extension-' +
          DateTime.now().microsecondsSinceEpoch.toString() +
          '.js',
    );
    await outputFile.writeAsString(output.toString(), flush: true);
    return outputFile;
  }
}
