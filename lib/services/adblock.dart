import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/constants.dart';

class AdblockRules {
  final List<String> domains;
  final List<String> patterns;
  final List<String> cosmetic;
  final int version;
  const AdblockRules({this.domains = const [], this.patterns = const [], this.cosmetic = const [], this.version = 0});

  bool get isEmpty => domains.isEmpty && patterns.isEmpty;
  int get ruleCount => domains.length + patterns.length + cosmetic.length;

  /// Format consommé par l'extension Pyramid Shield (GeckoView / Firefox).
  String toShieldJson() => jsonEncode({
        'version': version,
        'domains': domains,
        'patterns': patterns,
        'cosmetic': cosmetic,
      });

  /// Règles de blocage WebKit (WKContentRuleList), limitées à 100 000 entrées par la plateforme.
  String toWebKitJson({int maxRules = 60000}) {
    final rules = <Map<String, dynamic>>[];
    String esc(String s) => s.replaceAllMapped(RegExp(r'[.*+?^${}()|[\]\\/]'), (m) => '\\${m[0]}');
    for (final d in domains) {
      if (rules.length >= maxRules) break;
      rules.add({
        'trigger': {'url-filter': '^[a-z0-9+.-]+://([^/]*\\.)?${esc(d)}[:/]', 'load-type': ['third-party']},
        'action': {'type': 'block'},
      });
    }
    for (final pat in patterns) {
      if (rules.length >= maxRules + 5000) break;
      rules.add({
        'trigger': {'url-filter': esc(pat), 'load-type': ['third-party']},
        'action': {'type': 'block'},
      });
    }
    for (var i = 0; i < cosmetic.length; i += 40) {
      final chunk = cosmetic.sublist(i, (i + 40).clamp(0, cosmetic.length));
      rules.add({
        'trigger': {'url-filter': '.*'},
        'action': {'type': 'css-display-none', 'selector': chunk.join(',')},
      });
    }
    if (rules.isEmpty) {
      rules.add({
        'trigger': {'url-filter': '^https?://pyramid-no-op\\.invalid/'},
        'action': {'type': 'block'},
      });
    }
    return jsonEncode(rules);
  }
}

AdblockRules _parseLists(List<String> texts) {
  final domains = <String>{};
  final patterns = <String>{};
  final cosmetic = <String>{};
  final exceptions = <String>{};
  final domainRe = RegExp(r'^\|\|([a-z0-9.\-]+)\^?(\$[^\s]*)?$', caseSensitive: false);
  final pathRe = RegExp(r'^\|\|([a-z0-9.\-]+)(/[^\s*^$|]*)\^?(\$[^\s]*)?$', caseSensitive: false);
  final cosmeticRe = RegExp(r'^##([.#][A-Za-z0-9_\-]+|\[[^\]]+\]|[a-z]+\.[A-Za-z0-9_\-]+)$');
  for (final text in texts) {
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('!') || line.startsWith('[')) continue;
      if (line.startsWith('@@')) {
        final m = domainRe.firstMatch(line.substring(2));
        if (m != null) exceptions.add(m.group(1)!.toLowerCase());
        continue;
      }
      final cm = cosmeticRe.firstMatch(line);
      if (cm != null) {
        cosmetic.add(line.substring(2));
        continue;
      }
      if (line.contains('##') || line.contains('#@#') || line.contains('#?#')) continue;
      final dm = domainRe.firstMatch(line);
      if (dm != null) {
        final opts = dm.group(2) ?? '';
        if (opts.contains('script') || opts.contains('image') || opts.contains('popup') || opts.isEmpty || opts.contains('third-party') || opts.contains('3p')) {
          domains.add(dm.group(1)!.toLowerCase());
        }
        continue;
      }
      final pm = pathRe.firstMatch(line);
      if (pm != null) {
        patterns.add('${pm.group(1)!.toLowerCase()}${pm.group(2)}');
      }
    }
  }
  domains.removeAll(exceptions);
  return AdblockRules(
    domains: domains.toList()..sort(),
    patterns: patterns.take(8000).toList(),
    cosmetic: cosmetic.take(2000).toList(),
    version: DateTime.now().millisecondsSinceEpoch ~/ 1000,
  );
}

class AdblockEngine {
  AdblockRules rules = const AdblockRules();
  DateTime? lastUpdate;
  final Dio _dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 60)));

  Future<Directory> _dir() async {
    final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'filters'));
    await d.create(recursive: true);
    return d;
  }

  /// Charge les listes en cache, ou à défaut les listes de départ embarquées.
  Future<void> load() async {
    final dir = await _dir();
    final texts = <String>[];
    for (final name in ['easylist.txt', 'easyprivacy.txt']) {
      final f = File(p.join(dir.path, name));
      if (await f.exists()) {
        texts.add(await f.readAsString());
        lastUpdate = (await f.lastModified());
      } else {
        texts.add(await rootBundle.loadString('assets/filters/seed_${name.replaceAll('.txt', '')}.txt'));
      }
    }
    rules = await compute(_parseLists, texts);
  }

  /// Télécharge EasyList + EasyPrivacy puis recharge. Retourne vrai en cas de succès.
  Future<bool> update() async {
    try {
      final dir = await _dir();
      final pairs = {'easylist.txt': kEasyListUrl, 'easyprivacy.txt': kEasyPrivacyUrl};
      for (final e in pairs.entries) {
        final r = await _dio.get<String>(e.value, options: Options(responseType: ResponseType.plain));
        if (r.data == null || r.data!.length < 1000) return false;
        await File(p.join(dir.path, e.key)).writeAsString(r.data!);
      }
      await load();
      return true;
    } catch (_) {
      return false;
    }
  }

  bool get isStale => lastUpdate == null || DateTime.now().difference(lastUpdate!).inDays >= 7;
}
