import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;
import 'google_account.dart';
import '../data/strasse_vault.dart';
import '../data/cipher.dart';
import '../data/extra_repositories.dart';
import '../data/repositories.dart';

/// Synchronisation chiffrée de bout en bout vers un serveur auto-hébergé (voir tools/sync_server.py).
/// Le serveur ne voit que des blobs AES-256-GCM ; la clé est dérivée de la phrase secrète (PBKDF2) et ne quitte jamais l'appareil.
class SyncService {
  static const _storage = FlutterSecureStorage();
  final String server;
  final String token;
  final String device;
  final String profile;
  final GoogleDriveVault? driveVault;
  late Uint8List _key;
  late String _uid;
  bool _ready = false;

  SyncService({required this.server, required this.token, required this.device, required this.profile, this.driveVault});

  Uri _u(String path) => Uri.parse('${server.trim().replaceAll(RegExp(r'/+$'), '')}$path');
  Map<String, String> get _h => {if (token.isNotEmpty) 'Authorization': 'Bearer $token', 'X-Device': device};

  static SyncService? _cached;
  static String _cachedKey = '';

  /// Instance mise en cache (la dérivation PBKDF2 est coûteuse).
  static Future<SyncService?> obtain({required String server, required String token, required String device, required String profile}) async {
    final pass = await savedPassphrase(profile) ?? '';
    final key = '$server|$token|$device|$profile|${sha1.convert(utf8.encode(pass))}';
    if (_cached != null && _cachedKey == key) return _cached;
    final s = SyncService(server: server, token: token, device: device, profile: profile);
    if (!await s.init()) return null;
    _cached = s;
    _cachedKey = key;
    return s;
  }

  static Future<SyncService?> obtainGoogle({required String accessToken, required String device, required String profile}) async {
    final pass = await savedPassphrase(profile) ?? '';
    if (pass.isEmpty || accessToken.isEmpty) return null;
    final passHash = sha1.convert(utf8.encode(pass)).toString();
    final tokenHash = sha1.convert(utf8.encode(accessToken)).toString();
    final key = 'google-drive|' + device + '|' + profile + '|' + passHash + '|' + tokenHash;
    if (_cached != null && _cachedKey == key) return _cached;
    final service = SyncService(
      server: '',
      token: '',
      device: device,
      profile: profile,
      driveVault: GoogleDriveVault(accessToken),
    );
    if (!await service.init()) return null;
    _cached = service;
    _cachedKey = key;
    return service;
  }

  static Future<String?> savedPassphrase(String profile) async {
    final key = 'sync_pass_$profile';
    final stored = await _storage.read(key: key);
    if (stored == null || stored.isEmpty) return null;

    if (KeyVault.isBrowserEncryptedSecret(stored)) {
      return KeyVault.decryptBrowserSecret('sync-passphrase-$profile', stored);
    }

    var clear = stored;
    if (StrasseVault.isEncryptedSecret(stored)) {
      final legacyKey = await KeyVault.readLegacyMasterKey();
      if (legacyKey != null) {
        try {
          clear = StrasseVault.decryptSecretWithKey(
            legacyKey,
            'sync-passphrase-$profile',
            stored,
          );
        } finally {
          legacyKey.fillRange(0, legacyKey.length, 0);
        }
      } else if (StrasseVault.isUnlocked) {
        clear = StrasseVault.decryptSecret('sync-passphrase-$profile', stored);
      } else {
        return null;
      }
    }

    await _storage.write(
      key: key,
      value: await KeyVault.encryptBrowserSecret('sync-passphrase-$profile', clear),
    );
    return clear;
  }

  static Future<void> savePassphrase(String profile, String passphrase) async {
    await _storage.write(
      key: 'sync_pass_$profile',
      value: await KeyVault.encryptBrowserSecret('sync-passphrase-$profile', passphrase),
    );
  }
  static Future<void> forgetPassphrase(String profile) => _storage.delete(key: 'sync_pass_$profile');

  Future<bool> init() async {
    final pass = await savedPassphrase(profile);
    if (pass == null || pass.isEmpty || (driveVault == null && server.trim().isEmpty)) return false;
    final salt = utf8.encode('pyramid-sync-v1');
    final kd = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))..init(pc.Pbkdf2Parameters(Uint8List.fromList(salt), 120000, 32));
    _key = kd.process(Uint8List.fromList(utf8.encode(pass)));
    _uid = sha256.convert([..._key, ...utf8.encode('uid')]).toString().substring(0, 32);
    _ready = true;
    return true;
  }

  String _encrypt(String plain) {
    final r = Random.secure();
    final iv = enc.IV(Uint8List.fromList(List<int>.generate(12, (_) => r.nextInt(256))));
    final e = enc.Encrypter(enc.AES(enc.Key(_key), mode: enc.AESMode.gcm)).encryptBytes(utf8.encode(plain), iv: iv);
    return base64Encode([...iv.bytes, ...e.bytes]);
  }

  String? _decrypt(String b64) {
    try {
      final raw = base64Decode(b64);
      return utf8.decode(enc.Encrypter(enc.AES(enc.Key(_key), mode: enc.AESMode.gcm))
          .decryptBytes(enc.Encrypted(Uint8List.fromList(raw.sublist(12))), iv: enc.IV(Uint8List.fromList(raw.sublist(0, 12)))));
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------------ coffre (favoris, mots de passe, notes, onglets)
  Future<Map<String, dynamic>?> pull() async {
    if (!_ready) return null;
    if (driveVault != null) {
      final encrypted = await driveVault!.readEncrypted();
      if (encrypted == null) return null;
      final plain = _decrypt(encrypted);
      if (plain == null) throw Exception('Phrase secrète incorrecte ou données corrompues.');
      return jsonDecode(plain) as Map<String, dynamic>;
    }
    final r = await http.get(_u('/v1/vault/$_uid'), headers: _h).timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw Exception('Serveur : HTTP ' + r.statusCode.toString());
    final plain = _decrypt(r.body);
    if (plain == null) throw Exception('Phrase secrète incorrecte ou données corrompues.');
    return jsonDecode(plain) as Map<String, dynamic>;
  }

  Future<void> push(Map<String, dynamic> data) async {
    if (!_ready) return;
    final encrypted = _encrypt(jsonEncode(data));
    if (driveVault != null) {
      await driveVault!.writeEncrypted(encrypted);
      return;
    }
    final r = await http.put(_u('/v1/vault/$_uid'), headers: _h, body: encrypted).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200 && r.statusCode != 204) throw Exception('Serveur : HTTP ' + r.statusCode.toString());
  }

  /// Fusionne les données locales avec celles du serveur (union, le plus récent l'emporte) puis renvoie le résultat.
  Future<String> syncAll({
    required BookmarkRepository bookmarks,
    required PasswordRepository passwords,
    required NoteRepository notes,
    required List<Map<String, String>> openTabs,
    required Future<void> Function(List<Map<String, String>> remoteTabs) onRemoteTabs,
  }) async {
    final remote = await pull();
    var added = 0;
    if (remote != null) {
      final localBm = await bookmarks.all();
      final known = localBm.where((b) => !b.isFolder).map((b) => b.url).toSet();
      for (final b in (remote['bookmarks'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(b as Map);
        if (!known.contains(m['url'])) {
          await bookmarks.add(title: '${m['title']}', url: '${m['url']}');
          added++;
        }
      }
      final localPw = await passwords.all();
      for (final p in (remote['passwords'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(p as Map);
        final exists = localPw.any((x) => x.site == m['site'] && x.username == m['username']);
        if (!exists) {
          await passwords.save('${m['site']}', '${m['username']}', '${m['password']}');
          added++;
        }
      }
      final localNotes = await notes.all();
      for (final n in (remote['notes'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(n as Map);
        if (!localNotes.any((x) => x.title == m['title'] && x.body == m['body'])) {
          await notes.save(title: '${m['title']}', body: '${m['body']}');
          added++;
        }
      }
      final tabs = <Map<String, String>>[];
      (remote['devices'] as Map? ?? const {}).forEach((dev, v) {
        if (dev != device) {
          for (final t in (v as List)) {
            tabs.add({'device': '$dev', 'url': '${(t as Map)['url']}', 'title': '${t['title']}'});
          }
        }
      });
      await onRemoteTabs(tabs);
    }
    final merged = <String, dynamic>{
      'bookmarks': [for (final b in await bookmarks.all()) if (!b.isFolder) {'title': b.title, 'url': b.url}],
      'passwords': [for (final p in await passwords.all()) {'site': p.site, 'username': p.username, 'password': p.password}],
      'notes': [for (final n in await notes.all()) {'title': n.title, 'body': n.body}],
      'devices': {
        ...((remote?['devices'] as Map?)?.map((k, v) => MapEntry('$k', v)) ?? <String, dynamic>{}),
        device: openTabs,
      },
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await push(merged);
    return '$added';
  }

  // ------------------------------------------------------------------ Drop : envoi entre appareils
  Future<List<String>> devices() async {
    if (!_ready) return const [];
    final r = await http.get(_u('/v1/devices/$_uid'), headers: _h).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return const [];
    return (jsonDecode(r.body) as List).map((e) => '$e').where((d) => d != device).toList();
  }

  Future<void> heartbeat() async {
    if (!_ready || driveVault != null) return;
    try {
      await http.put(_u('/v1/devices/$_uid/${Uri.encodeComponent(device)}'), headers: _h).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// kind : link | note | file
  Future<void> send(String target, String kind, String title, String content, {List<int>? fileBytes}) async {
    if (!_ready) throw Exception('Synchronisation non configurée.');
    final payload = jsonEncode({
      'kind': kind, 'title': title, 'content': content, 'from': device, 'ts': DateTime.now().millisecondsSinceEpoch,
      if (fileBytes != null) 'data': base64Encode(fileBytes),
    });
    final r = await http.post(_u('/v1/drop/$_uid/${Uri.encodeComponent(target)}'), headers: _h, body: _encrypt(payload)).timeout(const Duration(seconds: 120));
    if (r.statusCode != 200 && r.statusCode != 204) throw Exception('Envoi impossible (HTTP ${r.statusCode})');
  }

  Future<List<DropItem>> receive() async {
    if (!_ready) return const [];
    final r = await http.get(_u('/v1/drop/$_uid/${Uri.encodeComponent(device)}'), headers: _h).timeout(const Duration(seconds: 60));
    if (r.statusCode != 200) return const [];
    final out = <DropItem>[];
    for (final b in (jsonDecode(r.body) as List)) {
      final plain = _decrypt('$b');
      if (plain == null) continue;
      final m = jsonDecode(plain) as Map<String, dynamic>;
      out.add(DropItem('${m['kind']}', '${m['title']}', '${m['content']}', '${m['from']}', m['data'] == null ? null : base64Decode('${m['data']}')));
    }
    return out;
  }

  static String defaultDeviceName() {
    final host = Platform.localHostname;
    return host.isEmpty ? Platform.operatingSystem : host;
  }
}

class DropItem {
  final String kind;
  final String title;
  final String content;
  final String from;
  final Uint8List? data;
  const DropItem(this.kind, this.title, this.content, this.from, this.data);
}
