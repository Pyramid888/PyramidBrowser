import 'package:flutter/material.dart';

class PyramidColors {
  // Mobile (esprit One UI)
  static const blue = Color(0xFF4D9CFF);
  static const mobileBgLight = Color(0xFFF2F2F7);
  static const mobileBgDark = Color(0xFF0B0D12);
  static const secretBg = Color(0xFF0B0D12);
  static const secretAccent = Color(0xFF52C7E8);
  static const secretSurface = Color(0xFF151922);
  // Desktop (esprit Proton violet)
  static const violet = Color(0xFF398DFF);
  static const violetDeep = Color(0xFF123D72);
  static const toolbarLight = Color(0xFFF9F9FB);
  static const stripLight = Color(0xFFEDEDF3);
  static const toolbarDark = Color(0xFF151922);
  static const stripDark = Color(0xFF0F131B);
  static const pink = Color(0xFFFF5C93);
  static const orange = Color(0xFFFF9F43);
}

ThemeData mobileTheme(Brightness b, {bool secret = false}) {
  if (secret) {
    final scheme = ColorScheme.fromSeed(seedColor: PyramidColors.secretAccent, brightness: Brightness.dark)
        .copyWith(surface: PyramidColors.secretBg, primary: PyramidColors.secretAccent);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: PyramidColors.secretBg,
      canvasColor: PyramidColors.secretBg,
      dividerColor: Colors.white12,
      appBarTheme: const AppBarTheme(backgroundColor: PyramidColors.secretBg, elevation: 0),
    );
  }
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: PyramidColors.blue, brightness: b).copyWith(
    primary: PyramidColors.blue,
    surface: dark ? PyramidColors.mobileBgDark : PyramidColors.mobileBgLight,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? PyramidColors.mobileBgDark : PyramidColors.mobileBgLight,
    canvasColor: dark ? PyramidColors.mobileBgDark : PyramidColors.mobileBgLight,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? PyramidColors.mobileBgDark : PyramidColors.mobileBgLight,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? PyramidColors.blue : null),
    ),
  );
}

ThemeData desktopTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: PyramidColors.violet, brightness: b).copyWith(
    primary: dark ? const Color(0xFF69B7FF) : PyramidColors.violet,
    surface: dark ? PyramidColors.toolbarDark : PyramidColors.toolbarLight,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF0B0D12) : const Color(0xFFF7F9FC),
    canvasColor: dark ? PyramidColors.toolbarDark : PyramidColors.toolbarLight,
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
