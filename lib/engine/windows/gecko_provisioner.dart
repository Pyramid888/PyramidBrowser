import 'dart:io';
import 'package:path/path.dart' as p;

/// Locate the private Gecko runtime shipped with PyramidBrowser.
class GeckoProvisioner {
  static String get privateInstallDir {
    final base = Platform.environment['LOCALAPPDATA'] ?? Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    return p.join(base, 'PyramidBrowser', 'gecko');
  }

  static Future<String?> find() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = [
      p.join(exeDir, 'gecko', 'firefox.exe'),
      p.join(privateInstallDir, 'firefox.exe'),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  static Future<String> ensure(void Function(String) status) async {
    status('Chargement du moteur Gecko…');
    final executable = await find();
    if (executable != null) return executable;
    throw StateError(
      'Le moteur Gecko est absent de cette installation. Réinstallez PyramidBrowser avec son installeur complet.',
    );
  }
}
