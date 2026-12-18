import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/i18n.dart';
import '../../state/providers.dart';

class ShortcutDef {
  final String id;
  final String label;
  final String combo;
  const ShortcutDef(this.id, this.label, this.combo);
}

const List<ShortcutDef> kShortcuts = [
  ShortcutDef('newTab', 'Nouvel onglet', 'ctrl+t'),
  ShortcutDef('privateTab', 'Nouvel onglet privé', 'ctrl+shift+p'),
  ShortcutDef('closeTab', 'Fermer l\'onglet', 'ctrl+w'),
  ShortcutDef('reopenTab', 'Rouvrir l\'onglet fermé', 'ctrl+shift+t'),
  ShortcutDef('focusUrl', 'Barre d\'adresse', 'ctrl+l'),
  ShortcutDef('reload', 'Actualiser', 'ctrl+r'),
  ShortcutDef('back', 'Précédent', 'alt+left'),
  ShortcutDef('forward', 'Suivant', 'alt+right'),
  ShortcutDef('find', 'Rechercher dans la page', 'ctrl+f'),
  ShortcutDef('history', 'Historique', 'ctrl+h'),
  ShortcutDef('bookmarks', 'Marque-pages', 'ctrl+b'),
  ShortcutDef('downloads', 'Téléchargements', 'ctrl+j'),
  ShortcutDef('bookmarkPage', 'Ajouter aux marque-pages', 'ctrl+d'),
  ShortcutDef('nextTab', 'Onglet suivant', 'ctrl+tab'),
  ShortcutDef('zoomIn', 'Zoom +', 'ctrl+equal'),
  ShortcutDef('zoomOut', 'Zoom −', 'ctrl+minus'),
  ShortcutDef('zoomReset', 'Zoom 100 %', 'ctrl+digit0'),
  ShortcutDef('reader', 'Mode Lecteur', 'ctrl+alt+r'),
  ShortcutDef('devtools', 'Outils développeur', 'f12'),
  ShortcutDef('shredder', 'Broyeur', 'ctrl+shift+delete'),
  ShortcutDef('pin', 'Épingler l\'onglet', 'ctrl+alt+p'),
  ShortcutDef('sidebar', 'Panneau latéral', 'ctrl+alt+b'),
];

SingleActivator? parseCombo(String combo) {
  final parts = combo.toLowerCase().split('+');
  if (parts.isEmpty) return null;
  final keyName = parts.last;
  LogicalKeyboardKey? key;
  for (final k in LogicalKeyboardKey.knownLogicalKeys) {
    final name = k.debugName?.toLowerCase().replaceAll(' ', '').replaceAll(RegExp(r'^key'), '') ?? '';
    if (name == keyName || name == 'key$keyName' || k.keyLabel.toLowerCase() == keyName && k.keyLabel.length == 1) {
      key = k;
      if (name == keyName) break;
    }
  }
  if (key == null) return null;
  return SingleActivator(key, control: parts.contains('ctrl'), shift: parts.contains('shift'), alt: parts.contains('alt'), meta: parts.contains('meta'));
}

String comboFromEvent(KeyEvent e, Set<LogicalKeyboardKey> pressed) {
  final mods = <String>[
    if (pressed.contains(LogicalKeyboardKey.controlLeft) || pressed.contains(LogicalKeyboardKey.controlRight)) 'ctrl',
    if (pressed.contains(LogicalKeyboardKey.altLeft) || pressed.contains(LogicalKeyboardKey.altRight)) 'alt',
    if (pressed.contains(LogicalKeyboardKey.shiftLeft) || pressed.contains(LogicalKeyboardKey.shiftRight)) 'shift',
  ];
  var name = (e.logicalKey.debugName ?? '').toLowerCase().replaceAll(' ', '').replaceAll(RegExp(r'^key'), '');
  if (name.isEmpty) name = e.logicalKey.keyLabel.toLowerCase();
  return [...mods, name].join('+');
}

String shortcutFor(Map<String, dynamic> custom, ShortcutDef d) => (custom[d.id] as String?) ?? d.combo;

/// Édition des raccourcis clavier (bureau).
class ShortcutsPanel extends ConsumerStatefulWidget {
  const ShortcutsPanel({super.key});
  @override
  ConsumerState<ShortcutsPanel> createState() => _ShortcutsPanelState();
}

class _ShortcutsPanelState extends ConsumerState<ShortcutsPanel> {
  Map<String, dynamic> _custom() {
    final raw = ref.read(settingsProvider).x['shortcuts'];
    return raw is Map ? Map<String, dynamic>.from(raw) : {};
  }

  Future<void> _capture(ShortcutDef d) async {
    final pressed = <LogicalKeyboardKey>{};
    String? result;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(d.label),
        content: Focus(
          autofocus: true,
          onKeyEvent: (node, e) {
            if (e is KeyDownEvent) {
              pressed.add(e.logicalKey);
              final isMod = {LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight}.contains(e.logicalKey);
              if (!isMod) {
                result = comboFromEvent(e, pressed);
                Navigator.pop(ctx);
              }
            } else if (e is KeyUpEvent) {
              pressed.remove(e.logicalKey);
            }
            return KeyEventResult.handled;
          },
          child: const SizedBox(height: 60, child: Center(child: Text('Appuyez sur la nouvelle combinaison…'))),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler'))],
      ),
    );
    if (result != null) {
      final c = _custom()..[d.id] = result;
      ref.read(settingsProvider.notifier).put('shortcuts', c);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final custom = _custom();
    return ListView(children: [
      for (final d in kShortcuts)
        ListTile(
          dense: true,
          title: Text(d.label),
          subtitle: Text(shortcutFor(custom, d).toUpperCase()),
          onTap: () => _capture(d),
          trailing: custom.containsKey(d.id)
              ? IconButton(
                  icon: const Icon(Icons.restart_alt_rounded),
                  onPressed: () {
                    final c = _custom()..remove(d.id);
                    ref.read(settingsProvider.notifier).put('shortcuts', c);
                    setState(() {});
                  },
                )
              : null,
        ),
    ]);
  }
}
