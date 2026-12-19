import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import '../engine/browser_engine_controller.dart';
import '../data/cipher.dart';
import 'js_assets.dart';
import 'translator.dart';

/// Outils exécutés dans la page via [BrowserEngineController.evaluate] (identique sur Gecko et WebKit).
class PageTools {
  final BrowserEngineController engine;
  final SharedPreferences prefs;
  final FieldCipher cipher;
  PageTools(this.engine, this.prefs, this.cipher);

  Future<dynamic> _eval(String tabId, String js) async {
    final r = await engine.evaluate(tabId, js);
    if (r == null) return null;
    try {
      return jsonDecode(r);
    } catch (_) {
      return r;
    }
  }

  Future<String> _libCall(String asset, String call) async {
    final lib = JsAssets.trim(await JsAssets.load(asset));
    return '(($lib), ${JsAssets.trim(call)})';
  }

  // ------------------------------------------------------------------ mode Lecteur / lecture vocale
  Future<String> toggleReader(String tabId) async {
    final lib = await JsAssets.load('assets/vendor/readability.js');
    final body = await JsAssets.load('assets/js/reader.js');
    return '${await _eval(tabId, JsAssets.withLib(lib, body))}';
  }

  Future<String> articleText(String tabId) async {
    final lib = await JsAssets.load('assets/vendor/readability.js');
    final body = await JsAssets.load('assets/js/reader_text.js');
    return '${await _eval(tabId, JsAssets.withLib(lib, body)) ?? ''}';
  }

  // ------------------------------------------------------------------ masquage manuel des distractions
  Map<String, List<String>> _hidden() {
    try {
      final m = jsonDecode(cipher.decrypt(prefs.getString('hidden_rules') ?? '{}')) as Map<String, dynamic>;
      return m.map((k, v) => MapEntry(k, (v as List).map((e) => '$e').toList()));
    } catch (_) {
      return {};
    }
  }

  List<String> hiddenFor(String host) => _hidden()[host] ?? const [];

  Future<void> saveHidden(String host, List<String> selectors) async {
    final m = _hidden();
    if (selectors.isEmpty) {
      m.remove(host);
    } else {
      m[host] = selectors;
    }
    await prefs.setString('hidden_rules', cipher.encrypt(jsonEncode(m)));
  }

  Map<String, List<String>> allHidden() => _hidden();

  Future<String?> pickElement(String tabId, String message) async {
    var js = await JsAssets.load('assets/js/picker.js');
    js = js.replaceAll('__MSG__', message.replaceAll("'", "\\'"));
    final r = await _eval(tabId, js);
    return r is String && r.isNotEmpty ? r : null;
  }

  Future<void> applyHidden(String tabId, String host) async {
    final sel = hiddenFor(host);
    final css = sel.isEmpty ? '' : '${sel.join(',')}{display:none!important}';
    await engine.evaluate(
        tabId,
        "(function(){var s=document.getElementById('__pyr_hide');if(!s){s=document.createElement('style');s.id='__pyr_hide';document.documentElement.appendChild(s);}"
        's.textContent=${jsonEncode(css)};return 1;})()');
  }

  // ------------------------------------------------------------------ vidéo, son, PiP
  Future<void> enableVideoGestures(String tabId) async {
    await engine.evaluate(tabId, JsAssets.trim(await JsAssets.load('assets/js/video.js')));
  }

  Future<void> setVideoSpeed(String tabId, double rate) async {
    await enableVideoGestures(tabId);
    await engine.evaluate(tabId, 'window.__pyrVidSpeed($rate)');
  }

  Future<void> setMuted(String tabId, bool on) async {
    await engine.evaluate(tabId, await _libCall('assets/js/media.js', 'window.__pyrMedia.mute($on)'));
  }

  Future<bool> isPlaying(String tabId) async {
    final r = await _eval(tabId, await _libCall('assets/js/media.js', 'window.__pyrMedia.playing()'));
    return r == true;
  }

  Future<void> pip(String tabId) async {
    if (Platform.isAndroid) {
      await engine.enterPip(tabId);
      return;
    }
    await engine.evaluate(tabId, await _libCall('assets/js/media.js', 'window.__pyrMedia.pip()'));
  }

  Future<String> selection(String tabId) async {
    final r = await _eval(tabId, await _libCall('assets/js/media.js', 'window.__pyrMedia.selection()'));
    return r is String ? r : '';
  }

  // ------------------------------------------------------------------ outils de développement intégrés (eruda)
  Future<void> openDevTools(String tabId) async {
    await engine.openDevTools(tabId);
    final src = await JsAssets.load('assets/vendor/eruda.js');
    final js = '(function(){var W=window.wrappedJSObject||window;'
        'if(W.eruda){W.eruda.show();return 1;}'
        'W.eval(${jsonEncode(src)});'
        'W.eruda.init();W.eruda.show();return 1;})()';
    await engine.evaluate(tabId, js);
  }

  // ------------------------------------------------------------------ remplissage automatique
  Future<bool> hasLogin(String tabId) async =>
      (await _eval(tabId, await _libCall('assets/js/autofill.js', 'window.__pyrAF.hasLogin()'))) == true;

  Future<Map<String, dynamic>?> readLogin(String tabId) async {
    final r = await _eval(tabId, await _libCall('assets/js/autofill.js', 'window.__pyrAF.read()'));
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  Future<bool> fillLogin(String tabId, String user, String pass) async =>
      (await _eval(tabId, await _libCall('assets/js/autofill.js', 'window.__pyrAF.fill(${jsonEncode(user)},${jsonEncode(pass)})'))) == true;

  Future<int> fillProfile(String tabId, Map<String, String> data) async {
    final r = await _eval(tabId, await _libCall('assets/js/autofill.js', 'window.__pyrAF.fillProfile(${jsonEncode(data)})'));
    return r is num ? r.toInt() : 0;
  }

  // ------------------------------------------------------------------ traduction de page
  Future<String> pageLanguage(String tabId, Translator? tr) async {
    final lang = await _eval(tabId, await _libCall('assets/js/translate.js', 'window.__pyrTr.lang()'));
    if (lang is String && lang.isNotEmpty) return lang;
    if (tr != null && tr.configured) {
      final sample = await _eval(tabId, await _libCall('assets/js/translate.js', 'window.__pyrTr.sample()'));
      if (sample is String && sample.length > 40) return await tr.detect(sample) ?? '';
    }
    return '';
  }

  Future<int> translatePage(String tabId, Translator tr, String target, {void Function(double)? onProgress}) async {
    final texts = await _eval(tabId, await _libCall('assets/js/translate.js', 'window.__pyrTr.collect()'));
    if (texts is! List || texts.isEmpty) return 0;
    final list = texts.map((e) => '$e').toList();
    var i = 0;
    while (i < list.length) {
      var j = i;
      var size = 0;
      while (j < list.length && j - i < 40 && size + list[j].length < 3500) {
        size += list[j].length;
        j++;
      }
      if (j == i) j = i + 1;
      final chunk = list.sublist(i, j);
      final out = await tr.translate(chunk, target);
      await engine.evaluate(tabId, 'window.__pyrTr.apply(${jsonEncode(out)}, $i)');
      i = j;
      onProgress?.call(i / list.length);
    }
    return list.length;
  }

  Future<void> restoreTranslation(String tabId) async {
    await engine.evaluate(tabId, 'window.__pyrTr&&window.__pyrTr.restore()');
  }
}
