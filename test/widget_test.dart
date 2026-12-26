import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/core/theme.dart';

void main() {
  testWidgets('mobile light theme renders with the One UI surface palette', (tester) async {
    final theme = mobileTheme(Brightness.light);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: Center(child: Text('StrasseBrowser')),
        ),
      ),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.useMaterial3, isTrue);
    expect(app.theme?.scaffoldBackgroundColor, StrasseColors.mobileBgLight);
    expect(app.theme?.colorScheme.primary, StrasseColors.blue);
    expect(find.text('StrasseBrowser'), findsOneWidget);
  });

  testWidgets('mobile dark and StrasseVault themes keep their own surfaces', (tester) async {
    final mobileDark = mobileTheme(Brightness.dark);
    final vaultDark = mobileTheme(Brightness.light, secret: true);

    await tester.pumpWidget(
      MaterialApp(
        theme: mobileDark,
        home: const Scaffold(body: Text('Mobile')),
      ),
    );
    final darkApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(darkApp.theme?.scaffoldBackgroundColor, StrasseColors.mobileBgDark);

    await tester.pumpWidget(
      MaterialApp(
        theme: vaultDark,
        home: const Scaffold(body: Text('Vault')),
      ),
    );
    final vaultApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(vaultApp.theme?.brightness, Brightness.dark);
    expect(vaultApp.theme?.scaffoldBackgroundColor, StrasseColors.secretBg);
    expect(vaultApp.theme?.colorScheme.primary, StrasseColors.secretAccent);
  });

  testWidgets('desktop theme uses compact density and its own toolbar surface', (tester) async {
    final theme = desktopTheme(Brightness.light);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: Text('Desktop')),
      ),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.useMaterial3, isTrue);
    expect(app.theme?.visualDensity, VisualDensity.compact);
    expect(app.theme?.canvasColor, StrasseColors.toolbarLight);
    expect(app.theme?.scaffoldBackgroundColor, StrasseColors.desktopPageLight);
  });

  testWidgets('accent presets preserve the base surface and AMOLED uses true black', (tester) async {
    final base = mobileTheme(Brightness.dark);
    final ocean = withAccent(base, Brightness.dark, kThemePresets['ocean']!.$2);
    final amoled = withAccent(base, Brightness.dark, null, amoled: true);

    expect(ocean.colorScheme.primary, isNot(base.colorScheme.primary));
    expect(ocean.colorScheme.surface, base.colorScheme.surface);
    expect(amoled.scaffoldBackgroundColor, Colors.black);
    expect(amoled.colorScheme.surface, Colors.black);
    expect(amoled.appBarTheme.backgroundColor, Colors.black);
  });
}
