import 'package:flutter/material.dart';

class StrasseColors {
  // Mobile (esprit One UI)
  static const blue = Color(0xFF4D9CFF);
  static const mobileBgLight = Color(0xFFF2F2F7);
  static const mobileBgDark = Color(0xFF0B0D12);
  static const secretBg = Color(0xFF0B0D12);
  static const secretAccent = Color(0xFF52C7E8);
  static const secretSurface = Color(0xFF151922);
  // Desktop (Firefox Nova-inspired): violet accents and soft, rounded surfaces.
  static const violet = Color(0xFF7546B8);
  static const violetDeep = Color(0xFF3B2A50);
  static const toolbarLight = Color(0xFFFBF9FD);
  static const stripLight = Color(0xFFF0ECF4);
  static const toolbarDark = Color(0xFF211E28);
  static const stripDark = Color(0xFF17151D);
  static const desktopPageLight = Color(0xFFF6F3F8);
  static const desktopPageDark = Color(0xFF17151D);
  static const desktopTabLight = Color(0xFFFFFFFF);
  static const desktopTabDark = Color(0xFF302A38);
  static const desktopFieldLight = Color(0xFFF1EDF5);
  static const desktopFieldDark = Color(0xFF302B37);
  static const desktopAccentLight = Color(0xFF7546B8);
  static const desktopAccentDark = Color(0xFFBBA3E9);
  static const pink = Color(0xFFFF5C93);
  static const orange = Color(0xFFFF9F43);
}

ThemeData mobileTheme(Brightness b, {bool secret = false}) {
  if (secret) {
    final scheme = ColorScheme.fromSeed(seedColor: StrasseColors.secretAccent, brightness: Brightness.dark)
        .copyWith(surface: StrasseColors.secretBg, primary: StrasseColors.secretAccent);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: StrasseColors.secretBg,
      canvasColor: StrasseColors.secretBg,
      dividerColor: Colors.white12,
      appBarTheme: const AppBarTheme(backgroundColor: StrasseColors.secretBg, elevation: 0),
    );
  }
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: StrasseColors.blue, brightness: b).copyWith(
    primary: StrasseColors.blue,
    surface: dark ? StrasseColors.mobileBgDark : StrasseColors.mobileBgLight,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? StrasseColors.mobileBgDark : StrasseColors.mobileBgLight,
    canvasColor: dark ? StrasseColors.mobileBgDark : StrasseColors.mobileBgLight,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? StrasseColors.mobileBgDark : StrasseColors.mobileBgLight,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? StrasseColors.blue : null),
    ),
  );
}

ThemeData desktopTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: StrasseColors.violet,
    brightness: b,
  ).copyWith(
    primary: dark ? StrasseColors.desktopAccentDark : StrasseColors.desktopAccentLight,
    secondary: dark ? const Color(0xFFD4B3CF) : const Color(0xFF8A557E),
    surface: dark ? StrasseColors.toolbarDark : StrasseColors.toolbarLight,
    surfaceContainer: dark ? const Color(0xFF292530) : const Color(0xFFF1EDF5),
    surfaceContainerHigh: dark ? const Color(0xFF332E3B) : const Color(0xFFEAE5EF),
    surfaceContainerHighest: dark ? const Color(0xFF3B3544) : const Color(0xFFE3DCE9),
    outline: dark ? const Color(0xFF514A5A) : const Color(0xFFD9D1E0),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? StrasseColors.desktopPageDark : StrasseColors.desktopPageLight,
    canvasColor: dark ? StrasseColors.toolbarDark : StrasseColors.toolbarLight,
    dividerColor: dark ? Colors.white12 : Colors.black12,
    visualDensity: VisualDensity.compact,
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
  );
}

/// Thèmes de couleur : id -> (nom, couleur d'accent ou null = accent par défaut de la plateforme).
const Map<String, (String, int?)> kThemePresets = {
  'default': ('Par défaut', null),
  'ocean': ('Océan', 0xFF0A84FF),
  'forest': ('Forêt', 0xFF2BB673),
  'rose': ('Rose', 0xFFE5487E),
  'sunset': ('Coucher de soleil', 0xFFFF7A33),
  'graphite': ('Graphite', 0xFF6B7280),
};

ThemeData withAccent(ThemeData base, Brightness b, int? seed, {bool amoled = false}) {
  var t = base;
  if (seed != null) {
    final scheme = ColorScheme.fromSeed(seedColor: Color(seed), brightness: b);
    t = base.copyWith(colorScheme: scheme.copyWith(surface: base.colorScheme.surface));
  }
  if (amoled && b == Brightness.dark) {
    t = t.copyWith(
      scaffoldBackgroundColor: Colors.black,
      canvasColor: Colors.black,
      colorScheme: t.colorScheme.copyWith(surface: Colors.black, surfaceContainerHighest: const Color(0xFF16161A)),
      appBarTheme: t.appBarTheme.copyWith(backgroundColor: Colors.black),
    );
  }
  return t;
}

