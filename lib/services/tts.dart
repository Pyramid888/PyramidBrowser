import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Lecture à voix haute (voix de synthèse du système).
class TtsService {
  final FlutterTts _tts = FlutterTts();
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);
  double rate = 0.5;
  String? language;

  TtsService() {
    _tts.setStartHandler(() => speaking.value = true);
    _tts.setCompletionHandler(() => speaking.value = false);
    _tts.setCancelHandler(() => speaking.value = false);
    _tts.setErrorHandler((_) => speaking.value = false);
  }

  Future<List<String>> languages() async {
    final l = await _tts.getLanguages;
    return (l as List?)?.map((e) => '$e').toList() ?? <String>[];
  }

  Future<void> speak(String text, {String? lang}) async {
    await _tts.stop();
    await _tts.setSpeechRate(rate);
    final l = lang ?? language;
    if (l != null && l.isNotEmpty) await _tts.setLanguage(l);
    // le moteur limite la longueur d'un énoncé : on découpe en phrases groupées
    final chunks = <String>[];
    var cur = StringBuffer();
    for (final s in text.split(RegExp(r'(?<=[.!?…])\s+'))) {
      if (cur.length + s.length > 1500) {
        chunks.add(cur.toString());
        cur = StringBuffer();
      }
      cur.write('$s ');
    }
    if (cur.isNotEmpty) chunks.add(cur.toString());
    await _tts.awaitSpeakCompletion(true);
    speaking.value = true;
    for (final c in chunks) {
      if (!speaking.value) break;
      await _tts.speak(c);
    }
    speaking.value = false;
  }

  Future<void> stop() async {
    speaking.value = false;
    await _tts.stop();
  }
}
