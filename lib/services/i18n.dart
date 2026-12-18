import 'dart:convert';
import 'package:flutter/material.dart' as m;
import 'package:flutter/services.dart' show rootBundle;

/// Langues de l'interface (le français est la langue source ; les autres sont dans assets/i18n/*.json).
const Map<String, String> kUiLanguages = {
  'fr': 'Français',
  'en': 'English',
  'es': 'Español',
  'de': 'Deutsch',
  'it': 'Italiano',
  'pt': 'Português',
};

class I18n {
  static Map<String, String> _dict = {};
  static String code = 'fr';

  static String resolve(String setting, String systemCode) {
    final c = setting == 'system' ? systemCode : setting;
    return kUiLanguages.containsKey(c) ? c : 'en';
  }

  static Future<void> load(String lang) async {
    code = lang;
    if (lang == 'fr') {
      _dict = {};
      return;
    }
    try {
      _dict = Map<String, String>.from(jsonDecode(await rootBundle.loadString('assets/i18n/$lang.json')) as Map);
    } catch (_) {
      _dict = {};
    }
  }

  static String t(String fr) => _dict[fr] ?? fr;
}

String tr(String fr) => I18n.t(fr);

/// Remplace le widget Text de Flutter : le texte (source française) est traduit à l'affichage.
class Text extends m.StatelessWidget {
  final String data;
  final m.TextStyle? style;
  final m.TextAlign? textAlign;
  final int? maxLines;
  final m.TextOverflow? overflow;
  final bool? softWrap;

  const Text(this.data, {super.key, this.style, this.textAlign, this.maxLines, this.overflow, this.softWrap});

  @override
  m.Widget build(m.BuildContext context) =>
      m.Text(I18n.t(data), style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow, softWrap: softWrap);
}
