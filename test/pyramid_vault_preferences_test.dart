import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pyramid_browser/data/cipher.dart';
import 'package:pyramid_browser/data/pyramid_vault_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('preference keys and values are encrypted at rest', () async {
    final raw = await SharedPreferences.getInstance();
    final cipher = FieldCipher.create(Uint8List.fromList(List<int>.generate(32, (i) => i + 1)));
    final vault = await PyramidVaultPreferences.open(raw, cipher);

    const secretUrl = 'https://private.example/account?session=do-not-store-in-clear';
    await vault.setString('pyramid_last_private_url', secretUrl);
    await vault.setBool('pyramid_private_mode', true);
    await vault.setInt('pyramid_tab_count', 7);
    await vault.setDouble('pyramid_zoom', 1.25);
    await vault.setStringList('pyramid_labels', ['home', 'private']);

    expect(vault.getString('pyramid_last_private_url'), secretUrl);
    expect(vault.getBool('pyramid_private_mode'), isTrue);
    expect(vault.getInt('pyramid_tab_count'), 7);
    expect(vault.getDouble('pyramid_zoom'), 1.25);
    expect(vault.getStringList('pyramid_labels'), ['home', 'private']);

    final persistedKeys = raw.getKeys();
    expect(persistedKeys.any((key) => key == 'pyramid_last_private_url'), isFalse);
    final persistedValues = persistedKeys
        .map((key) => raw.getString(key))
        .whereType<String>()
        .toList();
    expect(persistedValues.any((value) => value.contains(secretUrl)), isFalse);
    expect(persistedValues.any((value) => value.contains('pyramid_last_private_url')), isFalse);

    await vault.reload();
    expect(vault.getString('pyramid_last_private_url'), secretUrl);
    expect(vault.getStringList('pyramid_labels'), ['home', 'private']);

    await vault.remove('pyramid_last_private_url');
    expect(vault.containsKey('pyramid_last_private_url'), isFalse);
    vault.dispose();
  });

  test('legacy app preferences are migrated and removed in clear form', () async {
    SharedPreferences.setMockInitialValues({
      'settings': '{"homepage":"https://legacy.example"}',
      'unrelated_plugin_setting': 'leave-as-managed-by-plugin',
    });
    final raw = await SharedPreferences.getInstance();
    final cipher = FieldCipher.create(Uint8List.fromList(List<int>.generate(32, (i) => 255 - i)));
    final vault = await PyramidVaultPreferences.open(raw, cipher);

    expect(vault.getString('settings'), '{"homepage":"https://legacy.example"}');
    expect(raw.getString('settings'), isNull);
    expect(raw.getString('unrelated_plugin_setting'), 'leave-as-managed-by-plugin');

    vault.dispose();
  });

  test('tampered encrypted preferences are never returned as clear values', () async {
    final raw = await SharedPreferences.getInstance();
    final cipher = FieldCipher.create(Uint8List.fromList(List<int>.generate(32, (i) => i * 3)));
    final vault = await PyramidVaultPreferences.open(raw, cipher);

    await vault.setString('settings', 'secret setting');
    final physicalKey = raw.getKeys().single;
    await raw.setString(physicalKey, 'pvs1:tampered');
    await vault.reload();

    expect(vault.getString('settings'), isNull);
    vault.dispose();
  });
}
