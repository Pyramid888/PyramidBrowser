import 'package:flutter/services.dart' show rootBundle;

class JsAssets {
  static final Map<String, String> _cache = {};

  static Future<String> load(String path) async => _cache[path] ??= await rootBundle.loadString(path);

  /// Supprime les « ; » finaux pour pouvoir insérer le script dans une expression.
  static String trim(String js) => js.trim().replaceAll(RegExp(r';+\s*$'), '');

  /// (function(){ LIB ; return (EXPR); })() : exécute [lib] puis évalue [expr] dans le même espace.
  static String withLib(String lib, String expr) => '(function(){\n$lib\n;return (${trim(expr)});\n})()';
}
