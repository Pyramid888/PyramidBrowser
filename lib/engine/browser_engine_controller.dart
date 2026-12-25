import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import '../data/models.dart';
import '../services/adblock.dart';

/// Configuration poussée vers le moteur natif (Gecko / WebKit / Firefox hébergé).
class EngineConfig {
  final bool httpsOnly;
  final bool isolationMode;
  final String dohUri; // vide = désactivé
  final bool resistFingerprinting;
  final bool adblock;
  final AdblockRules rules;
  final double textScale;
  final int cookiePolicy; // 0 standard (isolation), 1 bloquer les tiers, 2 tout bloquer
  final bool remoteDebugging;
  final String fingerprintScript;
  final String darkScript;
  final String findScript;
  final String probeScript;

  const EngineConfig({
    required this.httpsOnly,
    this.isolationMode = false,
    required this.dohUri,
    required this.resistFingerprinting,
    required this.adblock,
    required this.rules,
    required this.textScale,
    this.cookiePolicy = 0,
    this.remoteDebugging = false,
    required this.fingerprintScript,
    required this.darkScript,
    required this.findScript,
    required this.probeScript,
  });

  EngineConfig copyWith({bool? isolationMode}) => EngineConfig(
        httpsOnly: httpsOnly,
        isolationMode: isolationMode ?? this.isolationMode,
        dohUri: dohUri,
        resistFingerprinting: resistFingerprinting,
        adblock: adblock,
        rules: rules,
        textScale: textScale,
        cookiePolicy: cookiePolicy,
        remoteDebugging: remoteDebugging,
        fingerprintScript: fingerprintScript,
        darkScript: darkScript,
        findScript: findScript,
        probeScript: probeScript,
      );
}

sealed class EngineEvent {
  const EngineEvent();
}

class TabChanged extends EngineEvent {
  final String tabId;
  final Map<String, dynamic> patch;
  const TabChanged(this.tabId, this.patch);
}

class NewTabRequested extends EngineEvent {
  final String fromTabId;
  final String url;
  const NewTabRequested(this.fromTabId, this.url);
}

class DownloadRequested extends EngineEvent {
  final String? tabId;
  final String url;
  final String? fileName;
  final String? mimeType;
  final int contentLength;
  const DownloadRequested({this.tabId, required this.url, this.fileName, this.mimeType, this.contentLength = -1});
}

class TrackersBlocked extends EngineEvent {
  final String? tabId;
  final String? originHost;
  final int count;
  const TrackersBlocked({this.tabId, this.originHost, required this.count});
}

class FindChanged extends EngineEvent {
  final String tabId;
  final int current;
  final int total;
  const FindChanged(this.tabId, this.current, this.total);
}

class ContextMenuRequested extends EngineEvent {
  final String tabId;
  final String? linkUrl;
  final String? imageUrl;
  const ContextMenuRequested(this.tabId, this.linkUrl, this.imageUrl);
}

class TabAdopted extends EngineEvent {
  final String tabId;
  final String url;
  const TabAdopted(this.tabId, this.url);
}

class FullscreenChanged extends EngineEvent {
  final String tabId;
  final bool fullscreen;
  const FullscreenChanged(this.tabId, this.fullscreen);
}

class ExtensionsChanged extends EngineEvent {
  const ExtensionsChanged();
}

class EngineNotice extends EngineEvent {
  final String message;
  const EngineNotice(this.message);
}

class PopupHandle {
  final Widget? widget;
  final String? url;
  const PopupHandle({this.widget, this.url});
}

abstract class ExtensionApi {
  /// Vrai si le moteur sait installer des paquets .xpi (Gecko).
  bool get supportsXpi;
  List<String> get importExtensions; // extensions de fichiers acceptées par le sélecteur
  Future<List<ExtensionInfo>> list();
  Future<void> installFromUrl(String url);
  Future<void> installFromFile(String path);
  Future<void> setEnabled(String id, bool enabled);
  Future<void> uninstall(String id);
  Future<PopupHandle?> openPopup(String id);
}

/// Couche d'abstraction commune aux trois moteurs de rendu.
abstract class BrowserEngineController {
  String get name;
  Stream<EngineEvent> get events;
  ExtensionApi get extensions;

  Future<void> initialize(EngineConfig config);
  Future<void> applyConfig(EngineConfig config);

  Future<void> createTab(String id, {String? url, bool secret = false, bool desktopMode = false, String? containerId});
  Future<void> closeTab(String id);
  Future<void> selectTab(String id);
  Future<void> loadUrl(String id, String url);
  Future<void> goBack(String id);
  Future<void> goForward(String id);
  Future<void> reload(String id);
  Future<void> stop(String id);

  Future<void> setZoom(String id, double zoom);
  Future<void> setDesktopMode(String id, bool enabled);
  Future<void> setDarkMode(String id, bool enabled);

  Future<FindResult> find(String id, String text, {bool forward = true});
  Future<void> clearFind(String id);

  Future<Uint8List?> captureThumbnail(String id);
  Future<void> clearAllData();
  Future<void> clearSecretData();

  /// Évalue [js] (expression ou IIFE, éventuellement asynchrone) dans la page et renvoie le résultat sérialisé en JSON.
  Future<String?> evaluate(String tabId, String js);

  /// Exporte la page en PDF (octets) ; null si le moteur ne sait pas le faire.
  Future<Uint8List?> exportPdf(String tabId);

  /// Ouvre les outils de développement natifs du moteur quand ils existent.
  Future<void> openDevTools(String tabId);

  /// Autorisation par site : [type] ∈ camera, microphone, geolocation, notifications, popups ; [value] ∈ allow, deny, ask.
  Future<void> setSitePermission(String host, String type, String value);

  /// Image dans l'image (Android : fenêtre flottante de l'activité).
  Future<void> enterPip(String tabId);

  /// Épingle un raccourci d'application web sur l'écran d'accueil (Android).
  Future<bool> pinShortcut(String title, String url);

  /// Vue du moteur pour l'onglet [tabId] (PlatformView mobile, zone d'incrustation sous Windows).
  Widget buildView(String tabId);

  /// Sous Windows la vue native est une fenêtre : elle doit être masquée sous les surcouches Flutter.
  Future<void> setViewVisible(bool visible) async {}

  Future<void> dispose();
}
