import 'dart:convert';
import 'dart:typed_data';
import '../core/constants.dart';

const Object _keep = Object();

class TabGroup {
  final String id;
  final String name;
  final int color;
  final bool collapsed;
  const TabGroup({required this.id, required this.name, required this.color, this.collapsed = false});
  TabGroup copyWith({String? name, int? color, bool? collapsed}) =>
      TabGroup(id: id, name: name ?? this.name, color: color ?? this.color, collapsed: collapsed ?? this.collapsed);
}

const List<int> kGroupColors = [0xFF3E91FF, 0xFFFF5C93, 0xFFFF9F43, 0xFF2BB673, 0xFF8B5CF6, 0xFF14B8C4, 0xFFE5484D, 0xFF8A8F98];

class ClosedTab {
  final String url;
  final String title;
  final bool secret;
  final String? containerId;
  const ClosedTab(this.url, this.title, this.secret, this.containerId);
}

class ContainerDef {
  final String id;
  final String name;
  final int color;
  const ContainerDef(this.id, this.name, this.color);
}

const List<ContainerDef> kDefaultContainers = [
  ContainerDef('perso', 'Personnel', 0xFF3E91FF),
  ContainerDef('travail', 'Travail', 0xFFFF9F43),
  ContainerDef('banque', 'Banque', 0xFF2BB673),
  ContainerDef('achats', 'Achats', 0xFFFF5C93),
];

class TabState {
  final String id;
  final String url;
  final String title;
  final double progress;
  final bool isLoading;
  final bool canGoBack;
  final bool canGoForward;
  final bool isSecret;
  final bool isSecure;
  final bool desktopMode;
  final bool darkMode;
  final bool showHome;
  final double zoom;
  final int blockedCount;
  final Uint8List? thumbnail;
  final bool pinned;
  final bool muted;
  final bool audible;
  final bool sleeping;
  final String? groupId;
  final String? containerId;
  final String? splitWith;
  final bool appMode;
  final bool translated;
  final DateTime lastActive;

  TabState({
    required this.id,
    this.url = '',
    this.title = '',
    this.progress = 0,
    this.isLoading = false,
    this.canGoBack = false,
    this.canGoForward = false,
    this.isSecret = false,
    this.isSecure = false,
    this.desktopMode = false,
    this.darkMode = false,
    this.showHome = true,
    this.zoom = 1.0,
    this.blockedCount = 0,
    this.thumbnail,
    this.pinned = false,
    this.muted = false,
    this.audible = false,
    this.sleeping = false,
    this.groupId,
    this.containerId,
    this.splitWith,
    this.appMode = false,
    this.translated = false,
    DateTime? lastActive,
  }) : lastActive = lastActive ?? DateTime.now();

  bool get isHome => showHome;
  String get displayTitle => showHome ? 'Nouvel onglet' : (title.isNotEmpty ? title : (url.isEmpty ? 'Nouvel onglet' : url));

  TabState copyWith({
    String? url,
    String? title,
    double? progress,
    bool? isLoading,
    bool? canGoBack,
    bool? canGoForward,
    bool? isSecure,
    bool? desktopMode,
    bool? darkMode,
    bool? showHome,
    double? zoom,
    int? blockedCount,
    Object? thumbnail = _keep,
    bool? pinned,
    bool? muted,
    bool? audible,
    bool? sleeping,
    Object? groupId = _keep,
    Object? splitWith = _keep,
    bool? translated,
    DateTime? lastActive,
  }) =>
      TabState(
        id: id,
        url: url ?? this.url,
        title: title ?? this.title,
        progress: progress ?? this.progress,
        isLoading: isLoading ?? this.isLoading,
        canGoBack: canGoBack ?? this.canGoBack,
        canGoForward: canGoForward ?? this.canGoForward,
        isSecret: isSecret,
        isSecure: isSecure ?? this.isSecure,
        desktopMode: desktopMode ?? this.desktopMode,
        darkMode: darkMode ?? this.darkMode,
        showHome: showHome ?? this.showHome,
        zoom: zoom ?? this.zoom,
        blockedCount: blockedCount ?? this.blockedCount,
        thumbnail: identical(thumbnail, _keep) ? this.thumbnail : thumbnail as Uint8List?,
        pinned: pinned ?? this.pinned,
        muted: muted ?? this.muted,
        audible: audible ?? this.audible,
        sleeping: sleeping ?? this.sleeping,
        groupId: identical(groupId, _keep) ? this.groupId : groupId as String?,
        containerId: containerId,
        splitWith: identical(splitWith, _keep) ? this.splitWith : splitWith as String?,
        appMode: appMode,
        translated: translated ?? this.translated,
        lastActive: lastActive ?? this.lastActive,
      );
}

class BookmarkItem {
  final int id;
  final int? parentId;
  final bool isFolder;
  final String title;
  final String url;
  final int position;
  const BookmarkItem({required this.id, this.parentId, required this.isFolder, required this.title, required this.url, required this.position});
}

class HistoryItem {
  final int id;
  final String url;
  final String title;
  final DateTime visitedAt;
  const HistoryItem({required this.id, required this.url, required this.title, required this.visitedAt});
}

enum DownloadStatus { queued, running, paused, completed, failed, canceled }

class DownloadItem {
  final int id;
  final String url;
  final String fileName;
  final String savePath;
  final int totalBytes;
  final int receivedBytes;
  final DownloadStatus status;
  final double speed;
  final Duration? eta;
  final String? error;
  final DateTime createdAt;

  const DownloadItem({
    required this.id,
    required this.url,
    required this.fileName,
    required this.savePath,
    required this.totalBytes,
    required this.receivedBytes,
    required this.status,
    this.speed = 0,
    this.eta,
    this.error,
    required this.createdAt,
  });

  double get progress => totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0;
  bool get isActive => status == DownloadStatus.running || status == DownloadStatus.queued;

  DownloadItem copyWith({
    String? fileName,
    String? savePath,
    int? totalBytes,
    int? receivedBytes,
    DownloadStatus? status,
    double? speed,
    Object? eta = _keep,
    String? error,
  }) =>
      DownloadItem(
        id: id,
        url: url,
        fileName: fileName ?? this.fileName,
        savePath: savePath ?? this.savePath,
        totalBytes: totalBytes ?? this.totalBytes,
        receivedBytes: receivedBytes ?? this.receivedBytes,
        status: status ?? this.status,
        speed: speed ?? this.speed,
        eta: identical(eta, _keep) ? this.eta : eta as Duration?,
        error: error ?? this.error,
        createdAt: createdAt,
      );
}

enum ExtensionKind { xpi, userScript, ruleList, webExtension, builtin }

class ExtensionInfo {
  final String id;
  final String name;
  final String version;
  final String description;
  final bool enabled;
  final Uint8List? icon;
  final String badgeText;
  final bool hasPopup;
  final bool removable;
  final ExtensionKind kind;

  const ExtensionInfo({
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.enabled = true,
    this.icon,
    this.badgeText = '',
    this.hasPopup = false,
    this.removable = true,
    this.kind = ExtensionKind.xpi,
  });
}

class FindResult {
  final int current;
  final int total;
  const FindResult(this.current, this.total);
}

enum SecretLock { none, biometric, password }

List<String> _toolbarWithBookmarks(List<String> value, List<String> defaults) {
  const previousDefaults = [
    ['back', 'forward', 'home', 'tabs', 'menu'],
    ['back', 'forward', 'home', 'bookmarks', 'tabs', 'menu'],
  ];
  if (previousDefaults.any((candidate) =>
      value.length == candidate.length &&
      List.generate(value.length, (i) => value[i] == candidate[i]).every((same) => same))) {
    return defaults;
  }
  return value;
}

class BrowserSettings {
  final String searchEngine;
  final bool httpsOnly;
  final String doh;
  final bool adblock;
  final bool antiFingerprint;
  final bool forceDark;
  final double textScale;
  final bool showBookmarksBar;
  final bool showSidebar;
  final SecretLock secretLock;
  final String secretPasswordHash;
  final bool secretIntroSeen;
  final int themeMode; // 0 système, 1 clair, 2 sombre
  final List<String> toolbarButtons;
  final List<String> menuItems;
  final bool desktopModeDefault;
  final Map<String, dynamic> x;

  bool b(String k, bool d) => x[k] is bool ? x[k] as bool : d;
  String str(String k, String d) => x[k] is String ? x[k] as String : d;
  int i(String k, int d) => x[k] is num ? (x[k] as num).toInt() : d;
  double dbl(String k, double d) => x[k] is num ? (x[k] as num).toDouble() : d;
  List<String> list(String k, List<String> d) => x[k] is List ? (x[k] as List).map((e) => e.toString()).toList() : d;
  BrowserSettings with_(String k, dynamic v) => copyWith(x: {...x, k: v});

  const BrowserSettings({
    this.searchEngine = 'ddg',
    this.httpsOnly = true,
    this.doh = 'cloudflare',
    this.adblock = true,
    this.antiFingerprint = true,
    this.forceDark = false,
    this.textScale = 1.0,
    this.showBookmarksBar = true,
    this.showSidebar = false,
    this.secretLock = SecretLock.biometric,
    this.secretPasswordHash = '',
    this.secretIntroSeen = false,
    this.themeMode = 2,
    this.toolbarButtons = const ['back', 'forward', 'home', 'bookmarks', 'tabs', 'menu'],
    this.menuItems = const [
      'newTab', 'secret', 'bookmarks', 'history', 'downloads', 'extensions', 'find', 'desktop', 'dark', 'textSize', 'share', 'settings',
      'reader', 'translate', 'tts', 'hide', 'pdf', 'print', 'split', 'pin', 'mute', 'pip', 'videoSpeed', 'devtools', 'collections',
      'addCollection', 'passwords', 'savePassword', 'fill', 'autofill', 'notes', 'drop', 'sync', 'profiles', 'permissions',
      'installApp', 'webApps', 'newContainer', 'reopen', 'visualSearch', 'shield', 'shredder',
    ],
    this.desktopModeDefault = false,
    this.x = const {},
  });

  BrowserSettings copyWith({
    String? searchEngine,
    bool? httpsOnly,
    String? doh,
    bool? adblock,
    bool? antiFingerprint,
    bool? forceDark,
    double? textScale,
    bool? showBookmarksBar,
    bool? showSidebar,
    SecretLock? secretLock,
    String? secretPasswordHash,
    bool? secretIntroSeen,
    int? themeMode,
    List<String>? toolbarButtons,
    List<String>? menuItems,
    bool? desktopModeDefault,
    Map<String, dynamic>? x,
  }) =>
      BrowserSettings(
        searchEngine: searchEngine ?? this.searchEngine,
        httpsOnly: httpsOnly ?? this.httpsOnly,
        doh: doh ?? this.doh,
        adblock: adblock ?? this.adblock,
        antiFingerprint: antiFingerprint ?? this.antiFingerprint,
        forceDark: forceDark ?? this.forceDark,
        textScale: textScale ?? this.textScale,
        showBookmarksBar: showBookmarksBar ?? this.showBookmarksBar,
        showSidebar: showSidebar ?? this.showSidebar,
        secretLock: secretLock ?? this.secretLock,
        secretPasswordHash: secretPasswordHash ?? this.secretPasswordHash,
        secretIntroSeen: secretIntroSeen ?? this.secretIntroSeen,
        themeMode: themeMode ?? this.themeMode,
        toolbarButtons: toolbarButtons ?? this.toolbarButtons,
        menuItems: menuItems ?? this.menuItems,
        desktopModeDefault: desktopModeDefault ?? this.desktopModeDefault,
        x: x ?? this.x,
      );

  Map<String, dynamic> toJson() => {
        'x': x,
        'searchEngine': searchEngine,
        'httpsOnly': httpsOnly,
        'doh': doh,
        'adblock': adblock,
        'antiFingerprint': antiFingerprint,
        'forceDark': forceDark,
        'textScale': textScale,
        'showBookmarksBar': showBookmarksBar,
        'showSidebar': showSidebar,
        'secretLock': secretLock.name,
        'secretPasswordHash': secretPasswordHash,
        'secretIntroSeen': secretIntroSeen,
        'themeMode': themeMode,
        'toolbarButtons': toolbarButtons,
        'menuItems': menuItems,
        'desktopModeDefault': desktopModeDefault,
      };

  factory BrowserSettings.fromJson(Map<String, dynamic> j) {
    const d = BrowserSettings();
    List<String> strs(dynamic v, List<String> fb) => v is List ? v.map((e) => e.toString()).toList() : fb;
    return BrowserSettings(
      searchEngine: j['searchEngine'] as String? ?? d.searchEngine,
      httpsOnly: j['httpsOnly'] as bool? ?? d.httpsOnly,
      doh: j['doh'] as String? ?? d.doh,
      adblock: j['adblock'] as bool? ?? d.adblock,
      antiFingerprint: j['antiFingerprint'] as bool? ?? d.antiFingerprint,
      forceDark: j['forceDark'] as bool? ?? d.forceDark,
      textScale: (j['textScale'] as num?)?.toDouble() ?? d.textScale,
      showBookmarksBar: j['showBookmarksBar'] as bool? ?? d.showBookmarksBar,
      showSidebar: j['showSidebar'] as bool? ?? d.showSidebar,
      secretLock: SecretLock.values.firstWhere((e) => e.name == j['secretLock'], orElse: () => d.secretLock),
      secretPasswordHash: j['secretPasswordHash'] as String? ?? '',
      secretIntroSeen: j['secretIntroSeen'] as bool? ?? false,
      themeMode: j['themeMode'] as int? ?? 0,
      toolbarButtons: _toolbarWithBookmarks(strs(j['toolbarButtons'], d.toolbarButtons), d.toolbarButtons),
      menuItems: strs(j['menuItems'], d.menuItems),
      desktopModeDefault: j['desktopModeDefault'] as bool? ?? false,
      x: j['x'] is Map ? Map<String, dynamic>.from(j['x'] as Map) : const {},
    );
  }

  String encode() => jsonEncode(toJson());
  static BrowserSettings decode(String? s) {
    if (s == null || s.isEmpty) return const BrowserSettings();
    try {
      return BrowserSettings.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return const BrowserSettings();
    }
  }

  SearchEngine get engine => searchEngineById(searchEngine);
}

class BlockStats {
  final int today;
  final int total;
  final List<int> week; // 7 derniers jours, le dernier = aujourd'hui
  const BlockStats({this.today = 0, this.total = 0, this.week = const [0, 0, 0, 0, 0, 0, 0]});
}
