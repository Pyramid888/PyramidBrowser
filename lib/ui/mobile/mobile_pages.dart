import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../state/browser_notifier.dart';
import '../shared/panels.dart';
import '../shared/settings_view.dart';
import '../../services/i18n.dart';

void _open(BuildContext context, WidgetRef ref, String url) {
  ref.read(browserProvider.notifier).navigate(url);
  Navigator.of(context).popUntil((r) => r.isFirst);
}

class BookmarksPage extends ConsumerWidget {
  const BookmarksPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Favoris')),
        body: BookmarksPanel(onOpen: (u) => _open(context, ref, u)),
      );
}

class HistoryPage extends ConsumerWidget {
  const HistoryPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Historique')),
        body: HistoryPanel(onOpen: (u) => _open(context, ref, u)),
      );
}

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Téléchargements')), body: const DownloadsPanel());
}

class ExtensionsPage extends StatelessWidget {
  const ExtensionsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Extensions')), body: const ExtensionsPanel());
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Paramètres')), body: const SettingsView());
}

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});
  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  final MobileScannerController _ctrl = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates, formats: const [BarcodeFormat.qrCode]);
  bool _done = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('Scanner un QR code'),
          actions: [
            IconButton(icon: const Icon(Icons.flash_on_rounded), onPressed: () => _ctrl.toggleTorch()),
            IconButton(icon: const Icon(Icons.cameraswitch_rounded), onPressed: () => _ctrl.switchCamera()),
          ],
        ),
        body: Stack(children: [
          MobileScanner(
            controller: _ctrl,
            onDetect: (capture) {
              if (_done) return;
              for (final b in capture.barcodes) {
                final v = b.rawValue;
                if (v != null && v.isNotEmpty) {
                  _done = true;
                  Navigator.of(context).pop(v);
                  return;
                }
              }
            },
            errorBuilder: (ctx, e, _) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text("Caméra indisponible : ${e.errorDetails?.message ?? e.errorCode.name}", style: const TextStyle(color: Colors.white)))),
          ),
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(24)),
            ),
          ),
          const Positioned(bottom: 40, left: 0, right: 0, child: Text('Placez le QR code dans le cadre', textAlign: TextAlign.center, style: TextStyle(color: Colors.white))),
        ]),
      );
}
