import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'cipher.dart';

/// Adaptateur SharedPreferences qui ne conserve que des clés et valeurs chiffrées
/// dans le magasin natif. Les clés des extensions et des plugins ne sont pas
/// migrées : seules les préférences identifiées comme appartenant à StrasseBrowser
/// sont reprises au premier lancement du coffre.
class StrasseVaultPreferences implements SharedPreferences {
  static const String _prefix = 'strasse_device_p1_';
  static const String legacyPrefix = 'pyramidvault_pv1_';
  final SharedPreferences _raw;
  final FieldCipher _cipher;
  final Map<String, Object> _cache = {};
  final Map<String, String> _physicalKeys = {};

  StrasseVaultPreferences._(this._raw, this._cipher);

  static Future<StrasseVaultPreferences> open(
    SharedPreferences raw,
    FieldCipher cipher,
  ) async {
    final store = StrasseVaultPreferences._(raw, cipher);
    await store.reload();
    return store;
  }

  String _physicalKey(String key) {
    final existing = _physicalKeys[key];
    if (existing != null) return existing;
    final encrypted = _cipher.encrypt(key);
    final physical = '$_prefix${base64Url.encode(utf8.encode(encrypted))}';
    _physicalKeys[key] = physical;
    return physical;
  }

  String _encodeValue(Object value) {
    final envelope = <String, Object>{
      if (value is bool) 'type': 'bool',
      if (value is int) 'type': 'int',
      if (value is double) 'type': 'double',
      if (value is String) 'type': 'string',
      if (value is List<String>) 'type': 'stringList',
      'value': value is List<String> ? value.toList() : value,
    };
    return _cipher.encrypt(jsonEncode(envelope));
  }

  Object _decodeValue(String encrypted) {
    final clear = _cipher.decrypt(encrypted);
    final decoded = jsonDecode(clear);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Préférence StrasseVault invalide.');
    }
    final value = decoded['value'];
    switch (decoded['type']) {
      case 'bool':
        if (value is bool) return value;
        break;
      case 'int':
        if (value is int) return value;
        break;
      case 'double':
        if (value is num) return value.toDouble();
        break;
      case 'string':
        if (value is String) return value;
        break;
      case 'stringList':
        if (value is List && value.every((item) => item is String)) {
          return value.cast<String>().toList();
        }
        break;
    }
    throw const FormatException('Type de préférence StrasseVault inconnu.');
  }

  String? _logicalKey(String physicalKey) {
    if (!physicalKey.startsWith(_prefix)) return null;
    try {
      final encoded = physicalKey.substring(_prefix.length);
      final encrypted = utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
      return _cipher.decrypt(encrypted);
    } catch (_) {
      return null;
    }
  }

  bool _isLegacyAppKey(String key) {
    const exact = {
      'active_profile',
      'profiles',
      'hidden_rules',
      'settings',
      'session',
    };
    if (exact.contains(key)) return true;
    return key.startsWith('settings_') || key.startsWith('session_');
  }

  Future<void> _load() async {
    _cache.clear();
    _physicalKeys.clear();
    final keys = _raw.getKeys().toList();

    for (final physical in keys.where((key) => key.startsWith(_prefix))) {
      final logical = _logicalKey(physical);
      if (logical != null) _physicalKeys[logical] = physical;
      final encrypted = _raw.getString(physical);
      if (logical == null || encrypted == null) continue;
      try {
        _cache[logical] = _decodeValue(encrypted);
      } catch (_) {
        // Une valeur altérée ou illisible n'est jamais retournée en clair.
      }
    }

    // Migration atomique par entrée des préférences applicatives historiques.
    for (final legacyKey in keys.where((key) => !key.startsWith(_prefix) && _isLegacyAppKey(key))) {
      final value = _raw.get(legacyKey);
      if (value == null ||
          !(value is bool || value is int || value is double || value is String || value is List<String>)) {
        continue;
      }
      final physical = _physicalKey(legacyKey);
      final ok = await _raw.setString(physical, _encodeValue(value));
      if (ok) {
        _cache[legacyKey] = value is List<String> ? value.toList() : value;
        await _raw.remove(legacyKey);
      }
    }
  }

  Future<bool> _write(String key, Object value) async {
    final storedValue = value is List<String> ? value.toList() : value;
    final ok = await _raw.setString(_physicalKey(key), _encodeValue(storedValue));
    if (ok) _cache[key] = storedValue;
    return ok;
  }

  @override
  Set<String> getKeys() => Set<String>.from(_cache.keys);

  @override
  Object? get(String key) => _cache[key];

  @override
  bool? getBool(String key) => _cache[key] as bool?;

  @override
  int? getInt(String key) => _cache[key] as int?;

  @override
  double? getDouble(String key) => _cache[key] as double?;

  @override
  String? getString(String key) => _cache[key] as String?;

  @override
  List<String>? getStringList(String key) {
    final value = _cache[key];
    return value is List<String> ? value.toList() : null;
  }

  @override
  bool containsKey(String key) => _cache.containsKey(key);

  @override
  Future<bool> setBool(String key, bool value) => _write(key, value);

  @override
  Future<bool> setInt(String key, int value) => _write(key, value);

  @override
  Future<bool> setDouble(String key, double value) => _write(key, value);

  @override
  Future<bool> setString(String key, String value) => _write(key, value);

  @override
  Future<bool> setStringList(String key, List<String> value) => _write(key, value);

  @override
  Future<bool> remove(String key) async {
    _cache.remove(key);
    return _raw.remove(_physicalKey(key));
  }

  @override
  Future<bool> clear() async {
    final keys = _raw.getKeys().where((key) => key.startsWith(_prefix)).toList();
    _cache.clear();
    _physicalKeys.clear();
    var allRemoved = true;
    for (final key in keys) {
      allRemoved = await _raw.remove(key) && allRemoved;
    }
    return allRemoved;
  }

  @override
  Future<bool> commit() async => true;

  void dispose() {
    _cache.clear();
    _physicalKeys.clear();
    _cipher.dispose();
  }


  static Future<int> migrateLegacyPreferences(
    SharedPreferences raw,
    FieldCipher legacyCipher,
    StrasseVaultPreferences target,
  ) async {
    var migrated = 0;
    final legacyKeys = raw.getKeys().where((key) => key.startsWith(legacyPrefix)).toList();
    for (final physical in legacyKeys) {
      try {
        final encodedKey = physical.substring(legacyPrefix.length);
        final encryptedKey = utf8.decode(base64Url.decode(base64Url.normalize(encodedKey)));
        final logicalKey = legacyCipher.decrypt(encryptedKey);
        final storedValue = raw.getString(physical);
        if (storedValue == null) continue;
        final clearValue = legacyCipher.decrypt(storedValue);
        final decoded = jsonDecode(clearValue);
        if (decoded is! Map<String, dynamic>) continue;
        final value = decoded['value'];
        var ok = false;
        switch (decoded['type']) {
          case 'bool':
            if (value is bool) ok = await target.setBool(logicalKey, value);
            break;
          case 'int':
            if (value is int) ok = await target.setInt(logicalKey, value);
            break;
          case 'double':
            if (value is num) ok = await target.setDouble(logicalKey, value.toDouble());
            break;
          case 'string':
            if (value is String) ok = await target.setString(logicalKey, value);
            break;
          case 'stringList':
            if (value is List && value.every((item) => item is String)) {
              ok = await target.setStringList(logicalKey, value.cast<String>());
            }
            break;
        }
        if (ok) {
          await raw.remove(physical);
          migrated++;
        }
      } catch (_) {
        // Un élément ancien illisible est conservé dans son enveloppe d'origine.
      }
    }
    return migrated;
  }

  @override
  Future<void> reload() async {
    await _raw.reload();
    await _load();
  }
}
