import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

/// Localise (ou installe en silence) Firefox, le moteur Gecko utilisé sous Windows.
/// Gecko n'existe pas sous forme de bibliothèque embarquable sur Windows : PyramidBrowser
/// pilote donc un vrai Firefox dédié, avec son propre profil isolé.
class GeckoProvisioner {
  static const installerUrl = 'https://download.mozilla.org/?product=firefox-latest-ssl&os=win64&lang=fr';

  static String get privateInstallDir {
    final base = Platform.environment['LOCALAPPDATA'] ?? Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    return p.join(base, 'PyramidBrowser', 'gecko');
  }

  static Future<String?> find() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
    final pf86 = Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
    final candidates = [
      p.join(exeDir, 'gecko', 'firefox.exe'),
      p.join(privateInstallDir, 'firefox.exe'),
      p.join(pf, 'Mozilla Firefox', 'firefox.exe'),
      p.join(pf86, 'Mozilla Firefox', 'firefox.exe'),
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    return null;
  }

  static Future<String> ensure(void Function(String) status) async {
    final existing = await find();
    if (existing != null) return existing;
    status('Téléchargement du moteur Gecko (Firefox)…');
    final tmp = p.join(Directory.systemTemp.path, 'pyramid_firefox_setup.exe');
    final dio = Dio();
    await dio.download(installerUrl, tmp, onReceiveProgress: (r, t) {
      if (t > 0) status('Téléchargement du moteur Gecko… ${(r * 100 / t).round()} %');
    });
    status('Installation du moteur Gecko…');
    await Directory(privateInstallDir).create(recursive: true);
    final res = await Process.run(tmp, [
      '/S',
      '/InstallDirectoryPath=$privateInstallDir',
      '/TaskbarShortcut=false',
      '/DesktopShortcut=false',
      '/StartMenuShortcut=false',
      '/MaintenanceService=false',
      '/PreventRebootRequired=true',
    ]);
    if (res.exitCode != 0) {
      throw Exception('Installation de Firefox impossible (code ${res.exitCode}).');
    }
    // L'installateur silencieux rend parfois la main avant d'avoir fini d'écrire les fichiers.
    final exe = p.join(privateInstallDir, 'firefox.exe');
    for (var i = 0; i < 60; i++) {
      if (await File(exe).exists()) return exe;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    throw Exception('firefox.exe introuvable après installation.');
  }
}
