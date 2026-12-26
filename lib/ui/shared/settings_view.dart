import 'package:flutter/material.dart' hide Text, Actions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../core/constants.dart';
import '../../core/utils.dart';
import '../../core/theme.dart';
import '../../services/i18n.dart';
import '../../services/translator.dart';
import 'actions.dart';
import 'feature_panels.dart';
import 'shortcuts.dart';
import '../../data/models.dart';
import '../../data/strasse_vault.dart';
import '../../state/browser_notifier.dart';
import '../../state/providers.dart';
import 'common.dart';
import 'vault_access.dart';

/// Broyeur : efface en un clic cache, cookies, stockage local, historique et onglets.
Future<void> runShredder(BuildContext context, WidgetRef ref) async {
  final ok = await confirmDialog(
    context,
    'Broyeur',
    'Cache, cookies, stockage local, historique, téléchargements listés et onglets ouverts seront effacés immédiatement.',
    action: 'Tout effacer',
  );
  if (!ok) return;
  final nb = ref.read(browserProvider.notifier);
  await nb.closeAll(secret: true);
  await ref.read(engineProvider).clearAllData();
  await ref.read(historyRepoProvider).clear();
  await ref.read(downloadsProvider.notifier).clearFinished();
  for (final t in ref.read(browserProvider).tabs.toList()) {
    await nb.closeTab(t.id);
  }
  ref.invalidate(historyGroupedProvider);
  toast(ref, 'Données effacées');
}

class SettingsView extends ConsumerWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final sn = ref.read(settingsProvider.notifier);
    final services = ref.read(servicesProvider);
    Widget section(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          child: Text(t, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
        );
    return ListView(children: [
      section('Recherche'),
      ListTile(
        title: const Text('Moteur de recherche par défaut'),
        trailing: DropdownButton<String>(
          value: s.searchEngine,
          underline: const SizedBox.shrink(),
          items: [for (final e in kSearchEngines) DropdownMenuItem(value: e.id, child: Text(e.name))],
          onChanged: (v) => sn.update((x) => x.copyWith(searchEngine: v)),
        ),
      ),
      section('Vie privée et sécurité'),
      SwitchListTile(
        title: const Text('Bloqueur de publicités et traqueurs'),
        subtitle: Text('EasyList / EasyPrivacy · ${services.adblock.rules.ruleCount} règles'),
        value: s.adblock,
        onChanged: (v) => sn.update((x) => x.copyWith(adblock: v)),
      ),
      ListTile(
        leading: const Icon(Icons.refresh_rounded),
        title: const Text('Mettre à jour les listes de filtres'),
        onTap: () async {
          toast(ref, 'Téléchargement des listes…');
          final ok = await services.adblock.update();
          await sn.refreshEngine();
          toast(ref, ok ? 'Listes mises à jour' : 'Échec de la mise à jour');
        },
      ),
      SwitchListTile(
        title: const Text('Anti-fingerprinting'),
        subtitle: const Text('Brouille Canvas, AudioContext et WebGL'),
        value: s.antiFingerprint,
        onChanged: (v) => sn.update((x) => x.copyWith(antiFingerprint: v)),
      ),
      SwitchListTile(
        title: const Text('Mode HTTPS uniquement'),
        subtitle: const Text('Force la connexion chiffrée ou affiche un avertissement'),
        value: s.httpsOnly,
        onChanged: (v) => sn.update((x) => x.copyWith(httpsOnly: v)),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.shield_rounded),
        title: const Text('Mode Isolement'),
        subtitle: const Text('Android désactive JIT, WebGL et WebRTC. iOS applique les protections de page disponibles. Sur Windows, les options moteur de démarrage prennent pleinement effet après redémarrage ; les protections de page sont immédiates.'),
        value: s.b('isolationMode', false),
        onChanged: (v) => sn.put('isolationMode', v),
      ),
      ListTile(
        title: const Text('DNS sécurisé (DNS-over-HTTPS)'),
        subtitle: const Text('Non pris en charge par WebKit sur iOS (profil système requis)'),
        trailing: DropdownButton<String>(
          value: s.doh,
          underline: const SizedBox.shrink(),
          items: [for (final d in kDohProviders) DropdownMenuItem(value: d.id, child: Text(d.name))],
          onChanged: (v) => sn.update((x) => x.copyWith(doh: v)),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.local_fire_department_rounded, color: Colors.deepOrange),
        title: const Text('Broyeur'),
        subtitle: const Text('Efface tout en un clic'),
        onTap: () => runShredder(context, ref),
      ),
      section('StrasseVault'),
      const _StrasseVaultSettingsPanel(),
      section('Affichage'),
      ListTile(
        title: const Text('Thème'),
        trailing: DropdownButton<int>(
          value: s.themeMode,
          underline: const SizedBox.shrink(),
          items: const [
            DropdownMenuItem(value: 0, child: Text('Système')),
            DropdownMenuItem(value: 1, child: Text('Clair')),
            DropdownMenuItem(value: 2, child: Text('Sombre')),
          ],
          onChanged: (v) => sn.update((x) => x.copyWith(themeMode: v)),
        ),
      ),
      SwitchListTile(
        title: const Text('Mode sombre web forcé'),
        subtitle: const Text('Assombrit les pages claires'),
        value: s.forceDark,
        onChanged: (v) => sn.update((x) => x.copyWith(forceDark: v)),
      ),
      SwitchListTile(
        title: const Text('Version ordinateur par défaut'),
        value: s.desktopModeDefault,
        onChanged: (v) => sn.update((x) => x.copyWith(desktopModeDefault: v)),
      ),
      if (!isDesktopPlatform)
        SwitchListTile(
          title: Text(tr("Barre d'adresse en bas")),
          subtitle: Text(tr("Garde les commandes près du pouce ; désactivez cette option pour placer la barre en haut.")),
          value: s.b('mobileAddressBarBottom', true),
          onChanged: (v) => sn.put('mobileAddressBarBottom', v),
        ),
      if (isDesktopPlatform)
        SwitchListTile(
          title: Text(tr('Mode compact du navigateur')),
          subtitle: Text(tr("Réduit la hauteur des onglets et de la barre d'outils sur Windows.")),
          value: s.b('desktopCompactMode', false),
          onChanged: (v) => sn.put('desktopCompactMode', v),
        ),
      ListTile(
        title: Text('Taille du texte : ${(s.textScale * 100).round()} %'),
        subtitle: Slider(
          min: 0.7,
          max: 2.0,
          divisions: 13,
          value: s.textScale.clamp(0.7, 2.0),
          onChanged: (v) => sn.update((x) => x.copyWith(textScale: double.parse(v.toStringAsFixed(1)))),
        ),
      ),
      SwitchListTile(
        title: const Text('Barre de favoris'),
        value: s.showBookmarksBar,
        onChanged: (v) => sn.update((x) => x.copyWith(showBookmarksBar: v)),
      ),
      section('Interface et langue'),
      ListTile(
        title: const Text('Langue de l\'interface'),
        trailing: DropdownButton<String>(
          value: s.str('uiLang', 'system'),
          underline: const SizedBox.shrink(),
          items: [
            DropdownMenuItem(value: 'system', child: Text(tr('Langue du système'))),
            for (final e in kUiLanguages.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) async {
            if (v == null) return;
            await I18n.load(I18n.resolve(v, WidgetsBinding.instance.platformDispatcher.locale.languageCode));
            sn.put('uiLang', v);
          },
        ),
      ),
      ListTile(
        title: const Text('Thème de couleur'),
        trailing: DropdownButton<String>(
          value: s.str('themePreset', 'default'),
          underline: const SizedBox.shrink(),
          items: [
            for (final e in kThemePresets.entries) DropdownMenuItem(value: e.key, child: Row(mainAxisSize: MainAxisSize.min, children: [CircleAvatar(radius: 7, backgroundColor: e.value.$2 == null ? Theme.of(context).colorScheme.primary : Color(e.value.$2!)), const SizedBox(width: 8), Text(tr(e.value.$1))])),
          ],
          onChanged: (v) => sn.put('themePreset', v),
        ),
      ),
      SwitchListTile(title: const Text('Noir AMOLED (thème sombre)'), value: s.b('amoled', false), onChanged: (v) => sn.put('amoled', v)),
      if (isDesktopPlatform) ...[
        SwitchListTile(title: const Text('Onglets verticaux'), value: s.b('verticalTabs', false), onChanged: (v) => sn.put('verticalTabs', v)),
        ListTile(
          leading: const Icon(Icons.keyboard_alt_outlined),
          title: const Text('Raccourcis clavier'),
          onTap: () => showPanel(context, tr('Raccourcis clavier'), const ShortcutsPanel(), width: 520, height: 640),
        ),
      ],
      section('Onglets'),
      SwitchListTile(title: const Text('Restaurer les onglets au démarrage'), value: s.b('restoreSession', true), onChanged: (v) => sn.put('restoreSession', v)),
      ListTile(
        title: const Text('Mettre les onglets inactifs en veille'),
        subtitle: const Text('Libère la mémoire et la batterie'),
        trailing: DropdownButton<int>(
          value: s.i('sleepMinutes', 20),
          underline: const SizedBox.shrink(),
          items: [
            DropdownMenuItem(value: 0, child: Text(tr('Jamais'))),
            for (final m in [5, 10, 20, 30, 60]) DropdownMenuItem(value: m, child: Text('$m min')),
          ],
          onChanged: (v) => sn.put('sleepMinutes', v),
        ),
      ),
      section('Traduction des pages'),
      ListTile(
        title: const Text('Serveur de traduction (LibreTranslate)'),
        subtitle: _SettingField(value: s.str('translateServer', ''), hint: 'https://translate.exemple.com', onSave: (v) => sn.put('translateServer', v.trim())),
      ),
      ListTile(
        title: const Text('Clé d\'API (facultatif)'),
        subtitle: _SettingField(value: s.str('translateKey', ''), hint: '', obscure: true, onSave: (v) => sn.put('translateKey', v.trim())),
      ),
      ListTile(
        title: const Text('Traduire vers'),
        trailing: DropdownButton<String>(
          value: kTranslateLanguages.containsKey(s.str('translateTarget', I18n.code)) ? s.str('translateTarget', I18n.code) : 'en',
          underline: const SizedBox.shrink(),
          items: [for (final e in kTranslateLanguages.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => sn.put('translateTarget', v),
        ),
      ),
      SwitchListTile(
        title: const Text('Proposer la traduction des pages en langue étrangère'),
        value: s.b('autoTranslate', true),
        onChanged: (v) => sn.put('autoTranslate', v),
      ),
      section('Vidéo et lecture'),
      SwitchListTile(
        title: const Text('Assistant vidéo (gestes)'),
        subtitle: const Text('Luminosité, volume, vitesse et avance rapide par gestes'),
        value: s.b('videoGestures', true),
        onChanged: (v) => sn.put('videoGestures', v),
      ),
      ListTile(
        title: const Text('Recherche visuelle'),
        trailing: DropdownButton<String>(
          value: s.str('visualEngine', 'tineye'),
          underline: const SizedBox.shrink(),
          items: [for (final e in kVisualSearchEngines.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => sn.put('visualEngine', v),
        ),
      ),
      section('Mots de passe et remplissage'),
      SwitchListTile(
        title: const Text('Proposer le remplissage des identifiants'),
        value: s.b('autofillOffer', true),
        onChanged: (v) => sn.put('autofillOffer', v),
      ),
      ListTile(leading: const Icon(Icons.key_outlined), title: const Text('Mots de passe'), onTap: () => Actions.run(context, ref, 'passwords')),
      ListTile(leading: const Icon(Icons.contact_mail_outlined), title: const Text('Adresses et cartes'), onTap: () => Actions.run(context, ref, 'autofill')),
      section('Sites'),
      ListTile(leading: const Icon(Icons.privacy_tip_outlined), title: const Text('Autorisations et cookies'), onTap: () => Actions.run(context, ref, 'permissions')),
      ListTile(leading: const Icon(Icons.apps_rounded), title: const Text('Applications web installées'), onTap: () => Actions.run(context, ref, 'webApps')),
      ListTile(
        leading: const Icon(Icons.hide_source_rounded),
        title: const Text('Éléments masqués'),
        onTap: () => showPanel(context, tr('Éléments masqués'), const HiddenElementsPanel(), width: 520, height: 560),
      ),
      ListTile(
        leading: const Icon(Icons.layers_outlined),
        title: const Text('Ajouter un conteneur'),
        subtitle: const Text('Isole les cookies pour ouvrir plusieurs comptes d\'un même site'),
        onTap: () async {
          final n = await promptText(context, 'Nom du conteneur', hint: 'Ex. Compte 2');
          if (n == null || n.trim().isEmpty) return;
          sn.put('containers', [...s.list('containers', const []), '${n.trim()}:custom']);
        },
      ),
      section('Synchronisation et profils'),
      ListTile(leading: const Icon(Icons.sync_rounded), title: const Text('Synchronisation chiffrée'), onTap: () => Actions.run(context, ref, 'sync')),
      ListTile(leading: const Icon(Icons.send_to_mobile_outlined), title: const Text('Envoyer à un appareil'), onTap: () => Actions.run(context, ref, 'drop')),
      ListTile(leading: const Icon(Icons.account_circle_outlined), title: const Text('Profils'), onTap: () => Actions.run(context, ref, 'profiles')),
      section('Développeur'),
      SwitchListTile(
        title: const Text('Débogage distant (Android)'),
        subtitle: const Text('about:debugging depuis Firefox sur ordinateur'),
        value: s.b('remoteDebugging', false),
        onChanged: (v) => sn.put('remoteDebugging', v),
      ),
      section('À propos'),
      FutureBuilder<PackageInfo>(
        future: PackageInfo.fromPlatform(),
        builder: (_, snap) => ListTile(
          title: const Text('StrasseBrowser'),
          subtitle: Text('Version ${snap.data?.version ?? '1.0.0'} · moteur ${services.engine.name}'),
        ),
      ),
      const SizedBox(height: 24),
    ]);
  }
}

class _StrasseVaultSettingsPanel extends ConsumerStatefulWidget {
  const _StrasseVaultSettingsPanel({super.key});

  @override
  ConsumerState<_StrasseVaultSettingsPanel> createState() => _StrasseVaultSettingsPanelState();
}

class _StrasseVaultSettingsPanelState extends ConsumerState<_StrasseVaultSettingsPanel> {
  bool? _biometricEnabled;
  bool _biometricAvailable = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadBiometricState();
  }

  Future<void> _loadBiometricState() async {
    final values = await Future.wait<bool>([
      StrasseVault.canUseBiometrics(),
      StrasseVault.biometricUnlockEnabled(),
    ]);
    if (!mounted) return;
    setState(() {
      _biometricAvailable = values[0];
      _biometricEnabled = values[1];
    });
  }

  Future<void> _openVault() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final allowed = await ensureVaultAccess(context, ref);
      if (allowed && mounted) {
        await ref.read(browserProvider.notifier).setSecretView(true);
      }
    } catch (error) {
      if (mounted) toast(ref, 'Impossible d’ouvrir StrasseVault : $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _lockVault() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(browserProvider.notifier).lockSecretTabs();
    } catch (error) {
      if (mounted) toast(ref, 'Impossible de verrouiller StrasseVault : $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleBiometrics(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (enabled && !ref.read(servicesProvider).vaultUnlocked) {
        final allowed = await ensureVaultAccess(context, ref);
        if (!allowed) return;
      }
      await StrasseVault.setBiometricUnlockEnabled(enabled);
      if (mounted) {
        setState(() => _biometricEnabled = enabled);
        toast(ref, enabled
            ? 'Déverrouillage biométrique activé'
            : 'Déverrouillage biométrique désactivé');
      }
    } catch (error) {
      if (mounted) toast(ref, 'Impossible de modifier le déverrouillage biométrique : $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassphrase() async {
    if (_busy || !ref.read(servicesProvider).vaultUnlocked) return;
    final current = await promptText(
      context,
      'Phrase secrète actuelle',
      obscure: true,
    );
    if (current == null || !mounted) return;
    final next = await promptText(
      context,
      'Nouvelle phrase secrète (12 caractères minimum)',
      obscure: true,
    );
    if (next == null || !mounted) return;
    final confirmation = await promptText(
      context,
      'Confirmer la nouvelle phrase secrète',
      obscure: true,
    );
    if (confirmation == null || !mounted) return;
    if (next != confirmation) {
      toast(ref, 'Les deux nouvelles phrases secrètes ne correspondent pas.');
      return;
    }

    setState(() => _busy = true);
    try {
      await StrasseVault.changePassphrase(current, next);
      if (mounted) toast(ref, 'Phrase secrète StrasseVault modifiée.');
    } catch (error) {
      if (mounted) toast(ref, 'Impossible de modifier la phrase secrète : $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = ref.watch(secretUnlockedProvider) &&
        ref.watch(servicesProvider).vaultUnlocked;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  unlocked ? Icons.lock_open_rounded : Icons.shield_outlined,
                  color: unlocked ? colors.primary : colors.secondary,
                ),
                title: const Text('Espace privé'),
                subtitle: Text(unlocked
                    ? 'StrasseVault est déverrouillé.'
                    : 'Mots de passe et données sensibles protégés séparément.'),
                trailing: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(unlocked ? Icons.open_in_new_rounded : Icons.lock_rounded),
                onTap: _busy ? null : _openVault,
              ),
              if (unlocked)
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: const Text('Verrouiller StrasseVault'),
                  onTap: _busy ? null : _lockVault,
                ),
              ListTile(
                leading: const Icon(Icons.fingerprint_rounded),
                title: const Text('Déverrouillage biométrique / Windows Hello'),
                subtitle: Text(!_biometricAvailable
                    ? 'Non disponible sur cet appareil.'
                    : (_biometricEnabled == true
                        ? 'Activé pour ce périphérique.'
                        : 'Désactivé.')),
                trailing: Switch(
                  value: _biometricEnabled ?? false,
                  onChanged: _busy || !_biometricAvailable || _biometricEnabled == null
                      ? null
                      : _toggleBiometrics,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.key_rounded),
                title: const Text('Modifier la phrase secrète'),
                subtitle: Text(unlocked
                    ? 'Vérification de la phrase actuelle obligatoire.'
                    : 'Déverrouillez le coffre pour modifier sa phrase secrète.'),
                enabled: unlocked && !_busy,
                onTap: _changePassphrase,
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Verrouillage automatique après 5 minutes d’inactivité et lorsque l’application passe en arrière-plan.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Champ de réglage enregistré à la validation (évite de recompiler les règles à chaque frappe).
class _SettingField extends StatefulWidget {
  final String value;
  final String hint;
  final bool obscure;
  final void Function(String) onSave;
  const _SettingField({required this.value, required this.hint, required this.onSave, this.obscure = false});
  @override
  State<_SettingField> createState() => _SettingFieldState();
}

class _SettingFieldState extends State<_SettingField> {
  late final TextEditingController _c = TextEditingController(text: widget.value);
  final FocusNode _f = FocusNode();

  @override
  void initState() {
    super.initState();
    _f.addListener(() {
      if (!_f.hasFocus) widget.onSave(_c.text);
    });
  }

  @override
  void dispose() {
    _f.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _c,
        focusNode: _f,
        obscureText: widget.obscure,
        decoration: InputDecoration(hintText: widget.hint, isDense: true),
        onSubmitted: widget.onSave,
      );
}

class HiddenElementsPanel extends ConsumerStatefulWidget {
  const HiddenElementsPanel({super.key});
  @override
  ConsumerState<HiddenElementsPanel> createState() => _HiddenElementsPanelState();
}

class _HiddenElementsPanelState extends ConsumerState<HiddenElementsPanel> {
  @override
  Widget build(BuildContext context) {
    final tools = ref.read(pageToolsProvider);
    final all = tools.allHidden();
    if (all.isEmpty) return Center(child: Text('Aucun élément masqué.'));
    return ListView(children: [
      for (final e in all.entries) ...[
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(e.key, style: Theme.of(context).textTheme.titleSmall)),
        for (final sel in e.value)
          ListTile(
            dense: true,
            title: Text(sel, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              icon: const Icon(Icons.restore_from_trash_outlined),
              tooltip: 'Réafficher',
              onPressed: () async {
                await tools.saveHidden(e.key, e.value.where((x) => x != sel).toList());
                setState(() {});
              },
            ),
          ),
      ],
    ]);
  }
}
