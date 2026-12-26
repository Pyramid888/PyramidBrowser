import Flutter
import UIKit
import WebKit
import Darwin

struct EngineConfigSwift {
    var httpsOnly = true
    var isolationMode = false
    var adblock = true
    var resistFingerprinting = true
    var textScale = 1.0
    var fingerprintScript = ""
    var darkScript = ""
    var findScript = ""
    var probeScript = ""
    var webkitRules = ""
}

final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

func jsQuote(_ s: String) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: [s], options: []),
          let str = String(data: data, encoding: .utf8) else { return "\"\"" }
    return String(str.dropFirst().dropLast())
}

func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? UIApplication.shared.windows.first?.rootViewController
    while let presented = vc?.presentedViewController { vc = presented }
    return vc
}

// ================================================================================== onglet
final class WebTab: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let id: String
    let secret: Bool
    let webView: WKWebView
    weak var plugin: StrasseWebkitPlugin?
    var desktop: Bool
    var zoom: Double = 1.0
    var reportedHosts = Set<String>()
    var allowedHttpHosts = Set<String>()
    var lastUpgraded: URL?
    private var observers: [NSKeyValueObservation] = []

    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    init(id: String, secret: Bool, desktop: Bool, container: String = "", plugin: StrasseWebkitPlugin) {
        self.id = id
        self.secret = secret
        self.desktop = desktop
        self.plugin = plugin
        let conf = WKWebViewConfiguration()
        if secret {
            conf.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        } else {
            let storageId = container.isEmpty ? "standard" : "container-\(container)"
            conf.websiteDataStore = StrasseWebkitPlugin.persistentStore(for: storageId)
        }
        conf.allowsInlineMediaPlayback = true
        conf.mediaTypesRequiringUserActionForPlayback = []
        conf.userContentController = WKUserContentController()
        webView = WKWebView(frame: .zero, configuration: conf)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        if #available(iOS 16.4, *) { webView.isInspectable = false }
        webView.isOpaque = false
        webView.customUserAgent = desktop ? WebTab.desktopUA : nil
        conf.userContentController.add(WeakScriptHandler(self), contentWorld: .defaultClient, name: "pyramid")
        observe()
    }

    deinit {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pyramid", contentWorld: .defaultClient)
    }

    private func observe() {
        observers = [
            webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                guard let self = self else { return }
                self.plugin?.emitTab(self.id, ["url": wv.url?.absoluteString ?? ""])
            },
            webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                guard let self = self else { return }
                self.plugin?.emitTab(self.id, ["title": wv.title ?? ""])
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                guard let self = self else { return }
                self.plugin?.emitTab(self.id, ["progress": wv.estimatedProgress, "isLoading": wv.estimatedProgress < 1.0])
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                guard let self = self else { return }
                self.plugin?.emitTab(self.id, ["canGoBack": wv.canGoBack])
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                guard let self = self else { return }
                self.plugin?.emitTab(self.id, ["canGoForward": wv.canGoForward])
            },
            webView.observe(\.hasOnlySecureContent, options: [.new]) { [weak self] wv, _ in
                guard let self = self else { return }
                self.plugin?.emitTab(self.id, ["isSecure": wv.hasOnlySecureContent])
            },
        ]
    }

    // ------------------------------------------------------------------ script messages (traqueurs)
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame,
              ["http", "https"].contains(origin.protocol.lowercased()),
              !origin.host.isEmpty,
              let body = message.body as? [String: Any],
              (body["t"] as? String) == "hosts",
              let hosts = body["hosts"] as? [String],
              let plugin = plugin,
              plugin.cfg.adblock else { return }

        var count = 0
        for rawHost in hosts {
            let host = rawHost.lowercased()
            guard !host.isEmpty,
                  host.count <= 253,
                  !host.contains("/"),
                  !host.contains(":"),
                  !reportedHosts.contains(host) else { continue }
            reportedHosts.insert(host)
            if plugin.isBlockedHost(host) { count += 1 }
        }
        if count > 0 {
            plugin.emit(["type": "blocked", "tabId": id, "count": count])
        }
    }

    private func isNonPublicIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        let a = Int(bytes[0])
        let b = Int(bytes[1])
        let c = Int(bytes[2])
        return a == 0 || a == 10 || a == 127 ||
            (a == 100 && (64...127).contains(b)) ||
            (a == 169 && b == 254) ||
            (a == 172 && (16...31).contains(b)) ||
            (a == 192 && b == 0) ||
            (a == 192 && b == 2) ||
            (a == 192 && b == 88 && c == 99) ||
            (a == 192 && b == 168) ||
            (a == 198 && (18...19).contains(b)) ||
            (a == 198 && b == 51 && c == 100) ||
            (a == 203 && b == 0 && c == 113) ||
            a >= 224
    }

    private func isPrivateNetworkHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init)?
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")) ?? ""

        if host.isEmpty { return true }
        if host == "localhost" || host.hasSuffix(".localhost") ||
            host.hasSuffix(".local") || host.hasSuffix(".lan") ||
            host.hasSuffix(".internal") || host.hasSuffix(".localdomain") ||
            host.hasSuffix(".home") || host.hasSuffix(".private") ||
            host == "home.arpa" || host.hasSuffix(".home.arpa") ||
            (!host.contains(".") && !host.contains(":")) {
            return true
        }

        var ipv4 = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &ipv4) }) == 1 {
            var address = ipv4.s_addr
            let bytes = withUnsafeBytes(of: &address) { Array($0) }
            return isNonPublicIPv4(bytes)
        }

        var ipv6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 {
            var address = ipv6
            let bytes = withUnsafeBytes(of: &address) { Array($0.prefix(16)) }
            guard bytes.count == 16 else { return true }

            let mappedV4 = bytes.prefix(10).allSatisfy { $0 == 0 } &&
                bytes[10] == 0xff && bytes[11] == 0xff
            let compatibleV4 = bytes.prefix(12).allSatisfy { $0 == 0 }
            let nat64WellKnown = bytes[0] == 0x00 && bytes[1] == 0x64 &&
                bytes[2] == 0xff && bytes[3] == 0x9b &&
                bytes[4...11].allSatisfy { $0 == 0 }
            if mappedV4 || compatibleV4 || nat64WellKnown {
                return isNonPublicIPv4(Array(bytes[12...15]))
            }

            let unspecified = bytes.allSatisfy { $0 == 0 }
            let loopback = bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1
            let uniqueLocal = (bytes[0] & 0xfe) == 0xfc
            let linkLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80
            let siteLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0
            let multicast = bytes[0] == 0xff
            let documentation = bytes[0] == 0x20 && bytes[1] == 0x01 &&
                bytes[2] == 0x0d && bytes[3] == 0xb8
            return unspecified || loopback || uniqueLocal || linkLocal ||
                siteLocal || multicast || documentation
        }

        // Invalid numeric-looking literals must not fall through to public DNS.
        if host.contains(":") || host.hasPrefix("0x") ||
            host.allSatisfy({ $0.isNumber || $0 == "." }) {
            return true
        }
        return false
    }
    // ------------------------------------------------------------------ navigation
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences, decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = desktop ? .desktop : .mobile
        guard let url = navigationAction.request.url else { decisionHandler(.cancel, preferences); return }
        let scheme = (url.scheme ?? "").lowercased()
        if ["tel", "mailto", "sms", "facetime", "itms-apps", "maps"].contains(scheme) {
            guard navigationAction.navigationType == .linkActivated,
                  navigationAction.sourceFrame.isMainFrame else {
                decisionHandler(.cancel, preferences)
                return
            }
            UIApplication.shared.open(url)
            decisionHandler(.cancel, preferences)
            return
        }
        if scheme == "pyramid-http" {
            guard navigationAction.navigationType == .linkActivated,
                  navigationAction.sourceFrame.isMainFrame else {
                decisionHandler(.cancel, preferences)
                return
            }
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
            c?.scheme = "http"
            if let http = c?.url {
                allowedHttpHosts.insert(http.host ?? "")
                webView.load(URLRequest(url: http))
            }
            decisionHandler(.cancel, preferences)
            return
        }
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        let isHttpPage = scheme == "http" || scheme == "https"
        if isHttpPage, let host = url.host, isPrivateNetworkHost(host) {
            decisionHandler(.cancel, preferences)
            return
        }
        let isSafeInternalPage = scheme == "blob" ||
            (scheme == "about" && (!isMain || url.absoluteString.lowercased() == "about:blank"))

        // Do not let a remote page navigate into local files, content providers,
        // JavaScript URLs or privileged WebKit schemes.
        if ["file", "content", "javascript", "vbscript", "ftp", "chrome", "resource"].contains(scheme) {
            decisionHandler(.cancel, preferences)
            return
        }
        if !isHttpPage && !isSafeInternalPage {
            decisionHandler(.cancel, preferences)
            return
        }
        if isMain && isHttpPage && url.host?.isEmpty != false {
            decisionHandler(.cancel, preferences)
            return
        }
        if scheme == "http", isMain, plugin?.cfg.httpsOnly == true, !allowedHttpHosts.contains(url.host ?? "") {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
            c?.scheme = "https"
            if let https = c?.url {
                lastUpgraded = url
                decisionHandler(.cancel, preferences)
                webView.load(URLRequest(url: https))
                return
            }
        }
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let resp = navigationResponse.response
        var isAttachment = false
        if let http = resp as? HTTPURLResponse, let cd = http.value(forHTTPHeaderField: "Content-Disposition") {
            isAttachment = cd.lowercased().contains("attachment")
        }
        if navigationResponse.isForMainFrame, isAttachment || !navigationResponse.canShowMIMEType, let url = resp.url {
            plugin?.emit([
                "type": "download", "tabId": id, "url": url.absoluteString,
                "fileName": resp.suggestedFilename, "mime": resp.mimeType, "length": resp.expectedContentLength,
            ])
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        reportedHosts.removeAll()
        plugin?.emitTab(id, ["isLoading": true, "progress": 0.05])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        plugin?.emitTab(id, ["isLoading": false, "progress": 1.0])
        if zoom != 1.0 { applyZoom() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        plugin?.emitTab(id, ["isLoading": false, "progress": 1.0])
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        plugin?.emitTab(id, ["isLoading": false, "progress": 1.0])
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        let failing = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        if let upgraded = lastUpgraded, let failing = failing, failing.scheme == "https", failing.host == upgraded.host {
            var c = URLComponents(url: upgraded, resolvingAgainstBaseURL: false)
            c?.scheme = "pyramid-http"
            let proceed = c?.url?.absoluteString ?? upgraded.absoluteString
            let host = upgraded.host ?? ""
            let html = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'><style>body{font-family:-apple-system;padding:32px;color:#222}h2{color:#6B3FE0}a.b{display:inline-block;margin-top:16px;padding:12px 20px;border-radius:12px;background:#eee;color:#222;text-decoration:none}</style></head><body><h2>Connexion sécurisée indisponible</h2><p><b>\(host)</b> ne propose pas de connexion HTTPS. Le mode « HTTPS uniquement » a bloqué cette page.</p><a class='b' href='\(proceed)'>Continuer en HTTP (non sécurisé)</a></body></html>"
            webView.loadHTMLString(html, baseURL: nil)
            lastUpgraded = nil
            return
        }
        let url = failing?.absoluteString ?? ""
        let html = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'><style>body{font-family:-apple-system;padding:32px;color:#222}h2{color:#6B3FE0}</style></head><body><h2>Connexion impossible</h2><p>\(ns.localizedDescription)</p><p style='word-break:break-all'>\(url)</p></body></html>"
        webView.loadHTMLString(html, baseURL: nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // ------------------------------------------------------------------ UI delegate
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            plugin?.emit(["type": "newTab", "tabId": id, "url": url.absoluteString])
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        topViewController()?.present(a, animated: true) ?? completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        topViewController()?.present(a, animated: true) ?? completionHandler(false)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: frame.request.url?.host, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        topViewController()?.present(a, animated: true) ?? completionHandler(nil)
    }

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let host = origin.host
        let wantsCam = type == .camera || type == .cameraAndMicrophone
        let wantsMic = type == .microphone || type == .cameraAndMicrophone
        if secret { decisionHandler(.deny); return }
        let cam = wantsCam ? StrasseWebkitPlugin.shared?.perm(host, "camera") : "allow"
        let mic = wantsMic ? StrasseWebkitPlugin.shared?.perm(host, "microphone") : "allow"
        if cam == "deny" || mic == "deny" { decisionHandler(.deny); return }
        if cam == "allow" && mic == "allow" { decisionHandler(.grant); return }
        decisionHandler(.prompt)
    }

    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo, completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let link = elementInfo.linkURL else { completionHandler(nil); return }
        let cfg = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(title: link.host ?? "", children: [
                UIAction(title: "Ouvrir dans un nouvel onglet", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    guard let self = self else { return }
                    self.plugin?.emit(["type": "newTab", "tabId": self.id, "url": link.absoluteString])
                },
                UIAction(title: "Copier le lien", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = link.absoluteString },
                UIAction(title: "Télécharger le fichier lié", image: UIImage(systemName: "arrow.down.circle")) { _ in
                    guard let self = self else { return }
                    self.plugin?.emit(["type": "download", "tabId": self.id, "url": link.absoluteString, "length": -1])
                },
            ])
        }
        completionHandler(cfg)
    }

    // ------------------------------------------------------------------ outils
    func applyZoom() {
        webView.evaluateJavaScript("document.documentElement.style.zoom='\(zoom)'", completionHandler: nil)
    }

    func setDesktop(_ on: Bool) {
        desktop = on
        webView.customUserAgent = on ? WebTab.desktopUA : nil
        webView.reload()
    }

    func runDark(_ on: Bool, script: String) {
        var body = script.trimmingCharacters(in: .whitespacesAndNewlines)
        if let re = try? NSRegularExpression(pattern: "\\((true|false)\\);?$") {
            let range = NSRange(body.startIndex..., in: body)
            body = re.stringByReplacingMatches(in: body, options: [], range: range, withTemplate: "(\(on ? "true" : "false"))")
        }
        webView.evaluateJavaScript(body, completionHandler: nil)
    }

    func find(text: String, forward: Bool, script: String, done: @escaping (Int, Int) -> Void) {
        let js = "\(script)\n;JSON.stringify(window.__pyrFind(\(jsQuote(text)), \(forward ? "true" : "false")))"
        webView.evaluateJavaScript(js) { r, _ in
            if let s = r as? String, let d = s.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: d) as? [Int], arr.count >= 2 {
                done(arr[0], arr[1])
            } else {
                done(0, 0)
            }
        }
    }

    func clearFind() {
        webView.evaluateJavaScript("if(window.__pyrFindClear)window.__pyrFindClear();", completionHandler: nil)
    }

    func thumbnail(done: @escaping (Data?) -> Void) {
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 360
        webView.takeSnapshot(with: c) { image, _ in done(image?.jpegData(compressionQuality: 0.72)) }
    }
}

// ================================================================================== plugin
public class StrasseWebkitPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    static var shared: StrasseWebkitPlugin?
    private static var persistentStores: [String: WKWebsiteDataStore] = [:]

    static func persistentStore(for identifier: String) -> WKWebsiteDataStore {
        if let existing = persistentStores[identifier] { return existing }
        let store: WKWebsiteDataStore
        if #available(iOS 17.0, *) {
            store = WKWebsiteDataStore(forIdentifier: containerUUID(identifier))
        } else if identifier == "standard" {
            store = WKWebsiteDataStore.default()
        } else {
            // Older WebKit versions cannot persist multiple independent data stores.
            // Keep secondary containers isolated rather than sharing standard cookies.
            store = WKWebsiteDataStore.nonPersistent()
        }
        persistentStores[identifier] = store
        return store
    }
    var sink: FlutterEventSink?
    var tabs: [String: WebTab] = [:]
    var cfg = EngineConfigSwift()
    var blockHosts = Set<String>()
    var shieldList: WKContentRuleList?
    var shieldKey = ""
    var extRuleLists: [String: WKContentRuleList] = [:]
    var rulesCompiling = false
    let extDir: URL
    var sitePerms: [String: String] = [:]

    func perm(_ host: String, _ type: String) -> String? { sitePerms["\(host)|\(type)"] }

    static func containerUUID(_ name: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (i, b) in Array(name.utf8).enumerated() { bytes[i % 16] = bytes[i % 16] &+ b &+ UInt8(i & 0x7f) }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = StrasseWebkitPlugin()
        shared = instance
        let channel = FlutterMethodChannel(name: "strasse/engine", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(instance, channel: channel)
        FlutterEventChannel(name: "strasse/engine/events", binaryMessenger: registrar.messenger()).setStreamHandler(instance)
        registrar.register(WebViewFactory(), withId: "strasse/engine_view")
    }

    override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        extDir = base.appendingPathComponent("PyramidExtensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)
        super.init()
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        return nil
    }

    func emit(_ m: [String: Any?]) {
        var d = [String: Any]()
        for (k, v) in m { d[k] = v ?? NSNull() }
        DispatchQueue.main.async { self.sink?(d) }
    }

    func emitTab(_ id: String, _ patch: [String: Any]) {
        emit(["type": "tab", "tabId": id, "patch": patch])
    }

    func isBlockedHost(_ host: String) -> Bool {
        var h = host.lowercased()
        while !h.isEmpty {
            if blockHosts.contains(h) { return true }
            guard let i = h.firstIndex(of: ".") else { return false }
            h = String(h[h.index(after: i)...])
        }
        return false
    }

    // ------------------------------------------------------------------ appels Dart
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let a = call.arguments as? [String: Any] ?? [:]
        let id = a["id"] as? String ?? ""
        switch call.method {
        case "extensionStoragePaths":
            var paths: [String] = []
            if let enumerator = FileManager.default.enumerator(
                at: extDir,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in enumerator {
                    let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
                    let path = url.path
                    if path.hasSuffix(".pvlt") {
                        paths.append(String(path.dropLast(5)))
                    } else if !path.hasSuffix(".tmp") && !path.hasSuffix(".restore.tmp") {
                        paths.append(path)
                    }
                }
            }
            result(paths)
        case "protectPath":
            guard let path = a["path"] as? String else {
                result(FlutterError(code: "vault_path", message: "Chemin de fichier manquant.", details: nil))
                return
            }
            do {
                let manager = FileManager.default
                var isDirectory = ObjCBool(false)
                guard manager.fileExists(atPath: path, isDirectory: &isDirectory) else {
                    throw NSError(
                        domain: "PyramidVault",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Le chemin à protéger n'existe pas."]
                    )
                }

                try manager.setAttributes(
                    [.protectionKey: FileProtectionType.complete],
                    ofItemAtPath: path
                )

                if isDirectory.boolValue,
                   let enumerator = manager.enumerator(
                    at: URL(fileURLWithPath: path, isDirectory: true),
                    includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                   ) {
                    for case let child as URL in enumerator {
                        let values = try child.resourceValues(forKeys: [.isSymbolicLinkKey])
                        if values.isSymbolicLink == true { continue }
                        try manager.setAttributes(
                            [.protectionKey: FileProtectionType.complete],
                            ofItemAtPath: child.path
                        )
                    }
                }
                result(true)
            } catch {
                result(FlutterError(code: "vault_protection", message: error.localizedDescription, details: nil))
            }
        case "shutdown":
            for tab in tabs.values {
                tab.webView.stopLoading()
                tab.webView.navigationDelegate = nil
                tab.webView.uiDelegate = nil
                tab.webView.removeFromSuperview()
            }
            tabs.removeAll()
            sitePerms.removeAll()
            StrasseWebkitPlugin.persistentStores.removeAll()
            URLCache.shared.removeAllCachedResponses()
            HTTPCookieStorage.shared.removeCookies(since: Date(timeIntervalSince1970: 0))
            result(nil)
        case "init", "applyConfig":
            applyConfig(a)
            result(nil)
        case "createTab":
            let tab = WebTab(id: id, secret: a["secret"] as? Bool ?? false, desktop: a["desktop"] as? Bool ?? false, container: a["container"] as? String ?? "", plugin: self)
            tabs[id] = tab
            installUserContent(tab)
            if tab.secret {
                compileShield {
                    self.rebuildAll()
                    if let u = a["url"] as? String, !u.isEmpty, let url = URL(string: u) {
                        tab.webView.load(URLRequest(url: url))
                    }
                }
            } else if let u = a["url"] as? String, !u.isEmpty, let url = URL(string: u) {
                tab.webView.load(URLRequest(url: url))
            }
            result(nil)
        case "closeTab":
            var closedSecretTab = false
            if let tab = tabs.removeValue(forKey: id) {
                closedSecretTab = tab.secret
                tab.webView.stopLoading()
                tab.webView.navigationDelegate = nil
                tab.webView.uiDelegate = nil
                tab.webView.removeFromSuperview()
            }
            if closedSecretTab {
                compileShield { self.rebuildAll() }
            }
            result(nil)
        case "selectTab":
            result(nil)
        case "load":
            if let s = a["url"] as? String, let url = URL(string: s) { tabs[id]?.webView.load(URLRequest(url: url)) }
            result(nil)
        case "back": tabs[id]?.webView.goBack(); result(nil)
        case "forward": tabs[id]?.webView.goForward(); result(nil)
        case "reload": tabs[id]?.webView.reload(); result(nil)
        case "stop": tabs[id]?.webView.stopLoading(); result(nil)
        case "setZoom":
            tabs[id]?.zoom = a["zoom"] as? Double ?? 1.0
            tabs[id]?.applyZoom()
            result(nil)
        case "setDesktop":
            tabs[id]?.setDesktop(a["enabled"] as? Bool ?? false)
            result(nil)
        case "setDark":
            tabs[id]?.runDark(a["enabled"] as? Bool ?? false, script: cfg.darkScript)
            result(nil)
        case "find":
            guard let t = tabs[id] else { result([0, 0]); return }
            t.find(text: a["text"] as? String ?? "", forward: a["forward"] as? Bool ?? true, script: cfg.findScript) { cur, total in
                self.emit(["type": "find", "tabId": id, "current": cur, "total": total])
                result([cur, total])
            }
        case "clearFind": tabs[id]?.clearFind(); result(nil)
        case "thumbnail":
            guard let t = tabs[id] else { result(nil); return }
            t.thumbnail { data in result(data.map { FlutterStandardTypedData(bytes: $0) }) }
        case "clearData":
            if a["secretOnly"] as? Bool ?? false {
                let secretIds = tabs.values.filter { $0.secret }.map { $0.id }
                for secretId in secretIds {
                    if let tab = tabs.removeValue(forKey: secretId) {
                        tab.webView.stopLoading()
                        tab.webView.navigationDelegate = nil
                        tab.webView.uiDelegate = nil
                        tab.webView.removeFromSuperview()
                    }
                }
                if !secretIds.isEmpty {
                    compileShield { self.rebuildAll() }
                }
                result(nil)
                return
            }
            var stores: [String: WKWebsiteDataStore] = ["default": WKWebsiteDataStore.default()]
            for (identifier, store) in StrasseWebkitPlugin.persistentStores {
                stores[identifier] = store
            }
            let group = DispatchGroup()
            for store in stores.values {
                group.enter()
                store.removeData(
                    ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                    modifiedSince: Date(timeIntervalSince1970: 0)
                ) {
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                URLCache.shared.removeAllCachedResponses()
                HTTPCookieStorage.shared.removeCookies(since: Date(timeIntervalSince1970: 0))
                result(nil)
            }
        case "evaluate":
            guard let t = tabs[id] else { result(nil); return }
            let js = a["js"] as? String ?? ""
            if #available(iOS 14.0, *) {
                t.webView.callAsyncJavaScript("return JSON.stringify(await (\(js)))", arguments: [:], in: nil, in: .page) { r in
                    switch r {
                    case .success(let v): result(v as? String)
                    case .failure: result(nil)
                    }
                }
            } else {
                result(nil)
            }
        case "pdf":
            guard let t = tabs[id] else { result(nil); return }
            if #available(iOS 14.0, *) {
                t.webView.createPDF { r in
                    switch r {
                    case .success(let d): result(FlutterStandardTypedData(bytes: d))
                    case .failure: result(nil)
                    }
                }
            } else {
                result(nil)
            }
        case "devtools":
            emit(["type": "notice", "message": "Inspecteur Web activé : connectez l'appareil à un Mac et ouvrez Safari > Développement."])
            result(nil)
        case "perm.set":
            let key = "\(a["host"] as? String ?? "")|\(a["type"] as? String ?? "")"
            let v = a["value"] as? String ?? "ask"
            if v == "ask" { sitePerms.removeValue(forKey: key) } else { sitePerms[key] = v }
            result(nil)
        case "pip": result(nil)
        case "pinShortcut": result(false)
        case "ext.list": result(extList())
        case "ext.installFile":
            guard !tabs.values.contains(where: { $0.secret }) else {
                result(FlutterError(code: "vault_extensions", message: "La gestion des extensions est indisponible pendant l’utilisation de StrasseVault.", details: nil))
                return
            }
            installExtension(path: a["path"] as? String ?? "") { error in
                if let error = error {
                    result(FlutterError(code: "ext", message: error.localizedDescription, details: nil))
                    return
                }
                self.rebuildAll()
                self.emit(["type": "extensions"])
                result(nil)
            }
        case "ext.installUrl":
            guard !tabs.values.contains(where: { $0.secret }) else {
                result(FlutterError(code: "vault_extensions", message: "La gestion des extensions est indisponible pendant l’utilisation de StrasseVault.", details: nil))
                return
            }
            result(FlutterError(code: "ext", message: "Téléchargez le fichier puis importez-le.", details: nil))
        case "ext.setEnabled":
            guard !tabs.values.contains(where: { $0.secret }) else {
                result(FlutterError(code: "vault_extensions", message: "La gestion des extensions est indisponible pendant l’utilisation de StrasseVault.", details: nil))
                return
            }
            setExtensionEnabled(id: id, enabled: a["enabled"] as? Bool ?? true)
            rebuildAll()
            emit(["type": "extensions"])
            result(nil)
        case "ext.uninstall":
            guard !tabs.values.contains(where: { $0.secret }) else {
                result(FlutterError(code: "vault_extensions", message: "La gestion des extensions est indisponible pendant l’utilisation de StrasseVault.", details: nil))
                return
            }
            uninstallExtension(id: id)
            rebuildAll()
            emit(["type": "extensions"])
            result(nil)
        case "ext.openPopup": result(false)
        default: result(FlutterMethodNotImplemented)
        }
    }

    // ------------------------------------------------------------------ configuration / contenu utilisateur
    func applyConfig(_ a: [String: Any]) {
        cfg.httpsOnly = a["httpsOnly"] as? Bool ?? true
        cfg.isolationMode = a["isolationMode"] as? Bool ?? false
        cfg.adblock = a["adblock"] as? Bool ?? true
        cfg.resistFingerprinting = a["resistFingerprinting"] as? Bool ?? true
        cfg.textScale = a["textScale"] as? Double ?? 1.0
        cfg.fingerprintScript = a["fingerprintScript"] as? String ?? ""
        cfg.darkScript = a["darkScript"] as? String ?? ""
        cfg.findScript = a["findScript"] as? String ?? ""
        cfg.probeScript = a["probeScript"] as? String ?? ""
        let hosts = a["blockHosts"] as? [String] ?? []
        blockHosts = Set(hosts.map { $0.lowercased() })
        cfg.webkitRules = a["webkitRules"] as? String ?? ""
        compileShield {
            self.restoreExtensionRuleLists {
                self.rebuildAll()
            }
        }
    }

    func compileShield(_ done: @escaping () -> Void) {
        var rules: [[String: Any]] = []
        if cfg.adblock, !cfg.webkitRules.isEmpty,
           let data = cfg.webkitRules.data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data),
           let adblockRules = decoded as? [[String: Any]] {
            rules.append(contentsOf: adblockRules)
        }

        let localAddressPattern = #"^https?://(localhost|[^/]+\.localhost|[^/]+\.local|[^/]+\.lan|[^/]+\.internal|[^/]+\.localdomain|[^/]+\.home|[^/]+\.private|home\.arpa|[^/]+\.home\.arpa|0\.[0-9.]+|10\.[0-9.]+|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9.]+|127\.[0-9.]+|169\.254\.[0-9.]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9.]+|192\.(0\.(0|2)|88\.99|168)\.[0-9.]+|198\.(18|19)\.[0-9.]+|198\.51\.100\.[0-9.]+|203\.0\.113\.[0-9.]+|22[4-9]\.[0-9.]+|23[0-9]\.[0-9.]+|24[0-9]\.[0-9.]+|25[0-5]\.[0-9.]+|\[(::[0-9a-fA-F:.]*|fc[0-9a-fA-F:]+|fd[0-9a-fA-F:]+|fe[89ab][0-9a-fA-F:]+|ff[0-9a-fA-F:]+|fec[0-9a-fA-F:]+|2001:db8:[0-9a-fA-F:]+)\])[:/]"#
        rules.append([
            "trigger": [
                "url-filter": localAddressPattern,
                "load-type": ["third-party", "first-party"]
            ],
            "action": ["type": "block"]
        ])

        // Block non-canonical numeric host forms in subresources as well as navigations.
        let ambiguousNumericHostPattern = #"^https?://(0x[0-9a-fA-F]+(?:\.[0-9a-fA-F]+)*|[0-9]+|[0-9]+\.[0-9]+|[0-9]+\.[0-9]+\.[0-9]+|0[0-9]+\.[0-9.]+)[:/]"#
        rules.append([
            "trigger": [
                "url-filter": ambiguousNumericHostPattern,
                "load-type": ["third-party", "first-party"]
            ],
            "action": ["type": "block"]
        ])

        if cfg.isolationMode || tabs.values.contains(where: { $0.secret }) {
            rules.append([
                "trigger": [
                    "url-filter": ".*",
                    "resource-type": ["font"]
                ],
                "action": ["type": "block"]
            ])
        }

        guard !rules.isEmpty,
              let encoded = try? JSONSerialization.data(withJSONObject: rules),
              let encodedString = String(data: encoded, encoding: .utf8) else {
            shieldList = nil
            shieldKey = ""
            done()
            return
        }

        let key = "\(encodedString.count)-\(encodedString.hashValue)"
        if key == shieldKey, shieldList != nil { done(); return }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "strasse-browser-security",
            encodedContentRuleList: encodedString
        ) { list, error in
            DispatchQueue.main.async {
                if let list = list {
                    self.shieldList = list
                    self.shieldKey = key
                } else {
                    self.emit([
                        "type": "notice",
                        "message": "Règles de sécurité WebKit non compilées : \(error?.localizedDescription ?? "")"
                    ])
                }
                done()
            }
        }
    }

    func rebuildAll() {
        for t in tabs.values { installUserContent(t) }
    }

    static let isolationScript = """
    (() => {
      if (window.__strasseIsolationApplied) return;
      Object.defineProperty(window, '__strasseIsolationApplied', { value: true });
      const block = () => Promise.reject(new DOMException('Blocked by StrasseBrowser isolation mode', 'NotAllowedError'));
      try {
        const original = HTMLCanvasElement.prototype.getContext;
        HTMLCanvasElement.prototype.getContext = function(type, ...args) {
          const value = String(type || '').toLowerCase();
          if (value === 'webgl' || value === 'webgl2' || value === 'experimental-webgl') return null;
          return original.call(this, type, ...args);
        };
      } catch (_) {}
      try {
        Object.defineProperty(window, 'RTCPeerConnection', { configurable: false, value: undefined });
        Object.defineProperty(window, 'webkitRTCPeerConnection', { configurable: false, value: undefined });
      } catch (_) {}
      try {
        if (navigator.mediaDevices) {
          navigator.mediaDevices.getUserMedia = block;
          navigator.mediaDevices.getDisplayMedia = block;
        }
      } catch (_) {}
      try {
        for (const name of ['Accelerometer','Gyroscope','Magnetometer','AbsoluteOrientationSensor','RelativeOrientationSensor','AmbientLightSensor']) {
          if (name in window) Object.defineProperty(window, name, { configurable: false, value: undefined });
        }
      } catch (_) {}
      try {
        for (const name of ['geolocation','bluetooth','usb','serial','hid']) {
          if (name in navigator) Object.defineProperty(navigator, name, { configurable: false, value: undefined });
        }
        if (navigator.getGamepads) {
          Object.defineProperty(navigator, 'getGamepads', { configurable: false, value: () => [] });
        }
      } catch (_) {}
    })();
    """

    func installUserContent(_ tab: WebTab) {
        let uc = tab.webView.configuration.userContentController
        uc.removeAllUserScripts()
        uc.removeAllContentRuleLists()
        if cfg.resistFingerprinting, !cfg.fingerprintScript.isEmpty {
            uc.addUserScript(WKUserScript(source: cfg.fingerprintScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        if cfg.isolationMode || tab.secret {
            if #available(iOS 14.0, *) {
                uc.addUserScript(
                    WKUserScript(
                        source: Self.isolationScript,
                        injectionTime: .atDocumentStart,
                        forMainFrameOnly: false,
                        in: .page
                    )
                )
            } else {
                uc.addUserScript(
                    WKUserScript(
                        source: Self.isolationScript,
                        injectionTime: .atDocumentStart,
                        forMainFrameOnly: false
                    )
                )
            }
        }
        if cfg.adblock {
            if !cfg.probeScript.isEmpty {
                uc.addUserScript(
                    WKUserScript(
                        source: cfg.probeScript,
                        injectionTime: .atDocumentStart,
                        forMainFrameOnly: true,
                        in: .defaultClient
                    )
                )
            }
            if let l = shieldList { uc.add(l) }
        }
        if !tab.secret {
            for meta in readExtensions() where (meta["enabled"] as? Bool ?? true) {
                let kind = meta["kind"] as? String ?? ""
                let dir = extDir.appendingPathComponent(meta["id"] as? String ?? "")
                if kind == "userScript", let src = try? String(contentsOf: dir.appendingPathComponent("script.js"), encoding: .utf8) {
                    let matches = (meta["matches"] as? [String]) ?? []
                    guard !matches.isEmpty else { continue }
                    let wrapped = "(function(){var __m=\(jsArray(matches));if(!__m.some(function(r){return new RegExp(r).test(location.href)}))return;\n\(src)\n})();"
                    let atStart = (meta["runAt"] as? String) == "start"
                    if #available(iOS 14.0, *) {
                        uc.addUserScript(
                            WKUserScript(
                                source: wrapped,
                                injectionTime: atStart ? .atDocumentStart : .atDocumentEnd,
                                forMainFrameOnly: true,
                                in: .defaultClient
                            )
                        )
                    } else {
                        uc.addUserScript(
                            WKUserScript(
                                source: wrapped,
                                injectionTime: atStart ? .atDocumentStart : .atDocumentEnd,
                                forMainFrameOnly: true
                            )
                        )
                    }
                }
            }
            for (id, list) in extRuleLists where isEnabled(id) { uc.add(list) }
        }
    }

    func jsArray(_ a: [String]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: a), let s = String(data: d, encoding: .utf8) else { return "[\".*\"]" }
        return s
    }

    // ------------------------------------------------------------------ extensions (scripts utilisateur, règles JSON)
    func readExtensions() -> [[String: Any]] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: extDir, includingPropertiesForKeys: nil) else { return [] }
        var out: [[String: Any]] = []
        for d in dirs {
            let metaURL = d.appendingPathComponent("meta.json")
            if let data = try? Data(contentsOf: metaURL), let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { out.append(m) }
        }
        return out
    }

    func isEnabled(_ id: String) -> Bool {
        let metaURL = extDir.appendingPathComponent(id).appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: metaURL), let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return m["enabled"] as? Bool ?? true
    }

    func writeMeta(_ id: String, _ meta: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: meta)
        try data.write(to: extDir.appendingPathComponent(id).appendingPathComponent("meta.json"))
    }

    func extList() -> [[String: Any]] {
        readExtensions().map { m in
            [
                "id": m["id"] as? String ?? "",
                "name": m["name"] as? String ?? "",
                "version": m["version"] as? String ?? "",
                "description": m["description"] as? String ?? "",
                "enabled": m["enabled"] as? Bool ?? true,
                "badge": "",
                "hasPopup": false,
                "removable": true,
                "kind": m["kind"] as? String ?? "userScript",
            ]
        }
    }

    func headerValues(_ src: String, _ key: String) -> [String] {
        var out: [String] = []
        for line in src.components(separatedBy: "\n").prefix(80) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("//") else { continue }
            let body = t.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("@\(key)") {
                let v = body.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { out.append(v) }
            }
        }
        return out
    }

    func patternToRegex(_ p: String) -> String {
        if p == "<all_urls>" || p == "*" { return ".*" }
        if p.hasPrefix("/") && p.hasSuffix("/") && p.count > 2 { return String(p.dropFirst().dropLast()) }
        let s = NSRegularExpression.escapedPattern(for: p).replacingOccurrences(of: "\\*", with: ".*")
        return "^" + s + "$"
    }

    func installExtension(path: String, completion: @escaping (Error?) -> Void) {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        let id = "ext-" + UUID().uuidString.prefix(8).lowercased()
        let dir = extDir.appendingPathComponent(id, isDirectory: true)

        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0 && size <= 50 * 1024 * 1024 else {
                throw NSError(domain: "strasse.extensions", code: 10, userInfo: [
                    NSLocalizedDescriptionKey: "Le fichier d’extension doit peser entre 1 octet et 50 Mo."
                ])
            }

            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if ext == "js" {
                let src = try String(contentsOf: url, encoding: .utf8)
                try src.write(to: dir.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
                let matches = (headerValues(src, "match") + headerValues(src, "include")).map(patternToRegex)
                guard !matches.isEmpty else {
                    throw NSError(domain: "strasse.extensions", code: 11, userInfo: [
                        NSLocalizedDescriptionKey: "Le script doit déclarer une portée avec @match ou @include."
                    ])
                }
                let runAt = (headerValues(src, "run-at").first ?? "").contains("start") ? "start" : "end"
                try writeMeta(id, [
                    "id": id,
                    "name": headerValues(src, "name").first ?? url.deletingPathExtension().lastPathComponent,
                    "version": headerValues(src, "version").first ?? "1.0",
                    "description": headerValues(src, "description").first ?? "Script utilisateur",
                    "enabled": true, "kind": "userScript", "matches": matches, "runAt": runAt,
                ])
                completion(nil)
                return
            }

            guard ext == "json" else {
                throw NSError(domain: "strasse.extensions", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Formats pris en charge : scripts JS et règles JSON WebKit."
                ])
            }

            let json = try String(contentsOf: url, encoding: .utf8)
            guard let data = json.data(using: .utf8),
                  let decoded = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw NSError(domain: "strasse.extensions", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Le JSON doit être une liste de règles de blocage WebKit."
                ])
            }
            guard !decoded.isEmpty else {
                throw NSError(domain: "strasse.extensions", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "La liste de règles WebKit est vide."
                ])
            }

            try json.write(to: dir.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: id,
                encodedContentRuleList: json
            ) { list, error in
                DispatchQueue.main.async {
                    guard let list = list else {
                        try? FileManager.default.removeItem(at: dir)
                        completion(error ?? NSError(domain: "strasse.extensions", code: 4, userInfo: [
                            NSLocalizedDescriptionKey: "WebKit n’a pas pu compiler cette liste de règles."
                        ]))
                        return
                    }

                    do {
                        try self.writeMeta(id, [
                            "id": id,
                            "name": url.deletingPathExtension().lastPathComponent,
                            "version": "1.0",
                            "description": "Règles de blocage WebKit",
                            "enabled": true,
                            "kind": "ruleList",
                        ])
                        self.extRuleLists[id] = list
                        completion(nil)
                    } catch {
                        try? FileManager.default.removeItem(at: dir)
                        completion(error)
                    }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            completion(error)
        }
    }

    func restoreExtensionRuleLists(_ completion: @escaping () -> Void) {
        let extensions = readExtensions().filter { ($0["kind"] as? String) == "ruleList" }
        if extensions.isEmpty {
            completion()
            return
        }

        let group = DispatchGroup()
        for meta in extensions {
            guard let id = meta["id"] as? String else { continue }
            let path = extDir.appendingPathComponent(id).appendingPathComponent("rules.json")
            guard let json = try? String(contentsOf: path, encoding: .utf8) else {
                emit(["type": "notice", "message": "Une liste de règles iOS est absente ou illisible."])
                continue
            }
            group.enter()
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: id,
                encodedContentRuleList: json
            ) { list, error in
                DispatchQueue.main.async {
                    if let list = list {
                        self.extRuleLists[id] = list
                    } else {
                        self.emit([
                            "type": "notice",
                            "message": "Une liste de règles iOS n’a pas pu être rechargée : \(error?.localizedDescription ?? "")"
                        ])
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            completion()
        }
    }

    func setExtensionEnabled(id: String, enabled: Bool) {
        let metaURL = extDir.appendingPathComponent(id).appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: metaURL), var m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        m["enabled"] = enabled
        try? writeMeta(id, m)
    }

    func uninstallExtension(id: String) {
        try? FileManager.default.removeItem(at: extDir.appendingPathComponent(id))
        extRuleLists.removeValue(forKey: id)
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier: id) { _ in }
    }
}

// ================================================================================== PlatformView
final class WebViewFactory: NSObject, FlutterPlatformViewFactory {
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        let id = (args as? [String: Any])?["tabId"] as? String ?? ""
        return WebPlatformView(tab: StrasseWebkitPlugin.shared?.tabs[id])
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
}

final class WebPlatformView: NSObject, FlutterPlatformView {
    private let container = UIView()

    init(tab: WebTab?) {
        super.init()
        if let wv = tab?.webView {
            wv.removeFromSuperview()
            wv.frame = container.bounds
            wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(wv)
        }
    }

    func view() -> UIView { container }
}
