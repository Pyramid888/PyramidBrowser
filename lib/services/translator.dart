import 'dart:convert';
import 'package:http/http.dart' as http;

/// Client d'une instance LibreTranslate (open source, auto-hébergeable : aucun service propriétaire).
class Translator {
  final String server;
  final String apiKey;
  Translator(this.server, this.apiKey);

  bool get configured => server.trim().isNotEmpty;

  Uri _u(String path) => Uri.parse('${server.trim().replaceAll(RegExp(r'/+$'), '')}$path');

  Future<List<String>> translate(List<String> texts, String target, {String source = 'auto'}) async {
    final r = await http
        .post(_u('/translate'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'q': texts, 'source': source, 'target': target, 'format': 'text', if (apiKey.isNotEmpty) 'api_key': apiKey}))
        .timeout(const Duration(seconds: 60));
    if (r.statusCode != 200) throw Exception('Traduction impossible (HTTP ${r.statusCode})');
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final t = j['translatedText'];
    if (t is List) return t.map((e) => '$e').toList();
    return [if (t != null) '$t'];
  }

  Future<String?> detect(String sample) async {
    try {
      final r = await http
          .post(_u('/detect'),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode({'q': sample, if (apiKey.isNotEmpty) 'api_key': apiKey}))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as List;
      return j.isEmpty ? null : '${(j.first as Map)['language']}';
    } catch (_) {
      return null;
    }
  }
}

const Map<String, String> kTranslateLanguages = {
  'fr': 'Français', 'en': 'English', 'es': 'Español', 'de': 'Deutsch', 'it': 'Italiano', 'pt': 'Português', 'nl': 'Nederlands',
  'ru': 'Русский', 'uk': 'Українська', 'pl': 'Polski', 'tr': 'Türkçe', 'ar': 'العربية', 'zh': '中文', 'ja': '日本語', 'ko': '한국어',
  'hi': 'हिन्दी', 'sv': 'Svenska', 'cs': 'Čeština', 'el': 'Ελληνικά', 'he': 'עברית', 'id': 'Bahasa Indonesia', 'vi': 'Tiếng Việt',
};
