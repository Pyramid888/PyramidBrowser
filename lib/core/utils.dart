import 'dart:io';
import 'package:intl/intl.dart';
import '../services/i18n.dart';
import 'constants.dart';

bool get isDesktopPlatform => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
bool get isMobilePlatform => Platform.isAndroid || Platform.isIOS;

final RegExp _schemeRe = RegExp(r'^(https?|file|ftp|about|pyramid|view-source|data|blob|moz-extension):', caseSensitive: false);
final RegExp _localRe = RegExp(r'^(localhost|(\d{1,3}\.){3}\d{1,3}|\[[0-9a-fA-F:]+\])(:\d+)?$');
final RegExp _domainRe = RegExp(r'^([a-zA-Z0-9\u00a1-\uffff\-]+\.)+[a-zA-Z\u00a1-\uffff]{2,}(:\d+)?$');

/// Détecte si le texte est une URL ou une recherche et renvoie l'URL à charger.
String resolveInput(String raw, SearchEngine engine) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  if (_schemeRe.hasMatch(t)) return t;
  if (!t.contains(' ')) {
    final hostPart = t.split('/').first.split('?').first.split('#').first;
    if (_localRe.hasMatch(hostPart)) return 'http://$t';
    if (_domainRe.hasMatch(hostPart)) return 'https://$t';
  }
  return engine.searchFor(t);
}

bool looksLikeUrl(String raw) {
  final t = raw.trim();
  if (t.isEmpty || t.contains(' ')) return _schemeRe.hasMatch(t);
  final hostPart = t.split('/').first.split('?').first;
  return _schemeRe.hasMatch(t) || _localRe.hasMatch(hostPart) || _domainRe.hasMatch(hostPart);
}

String hostOf(String url) {
  try {
    final u = Uri.parse(url);
    return u.host;
  } catch (_) {
    return '';
  }
}

String displayUrl(String url) {
  if (url.isEmpty || url == kHomeUrl || url == 'about:blank') return '';
  try {
    final u = Uri.parse(url);
    if (u.host.isEmpty) return url;
    var h = u.host.startsWith('www.') ? u.host.substring(4) : u.host;
    final rest = (u.path == '/' ? '' : u.path) + (u.hasQuery ? '?${u.query}' : '');
    return rest.isEmpty ? h : '$h$rest';
  } catch (_) {
    return url;
  }
}

String faviconUrl(String url) {
  try {
    final u = Uri.parse(url);
    if (u.host.isEmpty || !(u.scheme == 'http' || u.scheme == 'https')) return '';
    return '${u.scheme}://${u.host}/favicon.ico';
  } catch (_) {
    return '';
  }
}

String formatBytes(num bytes) {
  if (bytes < 0) return '—';
  const u = ['o', 'Ko', 'Mo', 'Go', 'To'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${u[i]}';
}

String formatSpeed(double bytesPerSec) => '${formatBytes(bytesPerSec)}/s';

String formatEta(Duration? d) {
  if (d == null) return '—';
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes > 0) return '${d.inMinutes} min ${d.inSeconds % 60} s';
  return '${d.inSeconds} s';
}

String dayLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return tr("Aujourd'hui");
  if (diff == 1) return tr('Hier');
  if (diff < 7) return DateFormat('EEEE', I18n.code).format(d);
  return DateFormat('d MMMM y', I18n.code).format(d);
}

String fileNameFromUrl(String url) {
  try {
    final seg = Uri.parse(url).pathSegments.where((s) => s.isNotEmpty).toList();
    if (seg.isNotEmpty) return Uri.decodeComponent(seg.last);
  } catch (_) {}
  return 'telechargement_${DateTime.now().millisecondsSinceEpoch}';
}

String sanitizeFileName(String n) => n.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
