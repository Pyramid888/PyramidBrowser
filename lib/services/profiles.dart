import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/cipher.dart';

class ProfileInfo {
  final String id;
  final String name;
  final int color;
  const ProfileInfo(this.id, this.name, this.color);
}

/// Profils locaux : base de données, réglages et conteneurs de cookies séparés.
class ProfileManager {
  final SharedPreferences prefs;
  final FieldCipher cipher;
  ProfileManager(this.prefs, this.cipher);

  List<ProfileInfo> list() {
    final out = <ProfileInfo>[const ProfileInfo('default', 'Personnel', 0xFF6B3FE0)];
    try {
      for (final p in (jsonDecode(cipher.decrypt(prefs.getString('profiles') ?? '[]')) as List)) {
        final m = p as Map<String, dynamic>;
        out.add(ProfileInfo(m['id'] as String, m['name'] as String, (m['color'] as num).toInt()));
      }
    } catch (_) {}
    return out;
  }

  String get active => cipher.decrypt(prefs.getString('active_profile') ?? 'default');
  Future<void> setActive(String id) => prefs.setString('active_profile', cipher.encrypt(id));

  Future<ProfileInfo> add(String name, int color) async {
    final id = 'p${DateTime.now().millisecondsSinceEpoch}';
    final all = list().where((p) => p.id != 'default').toList()..add(ProfileInfo(id, name, color));
    await prefs.setString('profiles', cipher.encrypt(jsonEncode([for (final p in all) {'id': p.id, 'name': p.name, 'color': p.color}])));
    return ProfileInfo(id, name, color);
  }

  Future<void> remove(String id) async {
    final all = list().where((p) => p.id != 'default' && p.id != id).toList();
    await prefs.setString('profiles', cipher.encrypt(jsonEncode([for (final p in all) {'id': p.id, 'name': p.name, 'color': p.color}])));
  }
}
