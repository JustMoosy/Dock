import UIKit
import WebKit
import UserNotifications

let site = "getdockchat.com"
let home = URL(string: "https://getdockchat.com/app/")!
let sea = UIColor(red: 10 / 255, green: 35 / 255, blue: 38 / 255, alpha: 1)

@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?
    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.backgroundColor = sea
        w.rootViewController = DockScreen()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

/// Dock's web version, full screen, with the iPhone parts it can't do by itself: permissions, saving files, alerts and outside links.
final class DockScreen: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandlerWithReply {
    private var web: WKWebView!
    private let trouble = UIStackView()
    private var files: [ObjectIdentifier: URL] = [:]

    // The page asks for alerts and the icon's number the usual web way. This passes them on to the iPhone.
    private let bridge = """
    (() => {
      const send = m => window.webkit.messageHandlers.dock.postMessage(m);
      Object.defineProperty(navigator, "standalone", {value: true});
      let state = "default";
      class Note { constructor(t, o) { send({k: "note", t: String(t), b: String((o && o.body) || "")}).catch(() => {}); } close() {} static get permission() { return state; } static async requestPermission(f) { state = await send({k: "ask"}); if (f) f(state); return state; } }
      window.Notification = Note;
      if (window.ServiceWorkerRegistration) ServiceWorkerRegistration.prototype.showNotification = async (t, o) => { new Note(t, o); };
      navigator.setAppBadge = n => send({k: "badge", n: n | 0}); navigator.clearAppBadge = () => send({k: "badge", n: 0});
      send({k: "state"}).then(s => { state = s; }).catch(() => {});
    })();
    """

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = sea
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.limitsNavigationsToAppBoundDomains = true
        c.preferences.isElementFullscreenEnabled = true
        c.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Safari/604.1 DockApp/1.0"
        c.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "dock")
        web = WKWebView(frame: view.bounds, configuration: c)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = sea
        web.scrollView.backgroundColor = sea
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(web)
        // below the clock and camera, and down to the bottom edge
        NSLayoutConstraint.activate([web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), web.leadingAnchor.constraint(equalTo: view.leadingAnchor), web.trailingAnchor.constraint(equalTo: view.trailingAnchor), web.bottomAnchor.constraint(equalTo: view.bottomAnchor)])

        let title = UILabel(); title.text = "Can't reach Dock"; title.font = .preferredFont(forTextStyle: .title2); title.textColor = .white
        let text = UILabel(); text.text = "Check your internet, then try again."; text.font = .preferredFont(forTextStyle: .body); text.textColor = .white; text.numberOfLines = 0; text.textAlignment = .center
        var b = UIButton.Configuration.filled(); b.title = "Try again"; b.baseBackgroundColor = UIColor(red: 217 / 255, green: 61 / 255, blue: 23 / 255, alpha: 1)
        let again = UIButton(configuration: b, primaryAction: UIAction { [weak self] _ in self?.open() })
        [title, text, again].forEach(trouble.addArrangedSubview)
        trouble.axis = .vertical; trouble.alignment = .center; trouble.spacing = 14; trouble.isHidden = true
        trouble.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(trouble)
        NSLayoutConstraint.activate([trouble.centerYAnchor.constraint(equalTo: view.centerYAnchor), trouble.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32), trouble.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)])
        open()
    }

    private func open() { trouble.isHidden = true; web.isHidden = false; web.load(URLRequest(url: home)) }
    private func ours(_ u: URL?) -> Bool { u?.scheme == "https" && u?.host == site && (u?.path == "/app" || u?.path.hasPrefix("/app/") == true) }
    private func outside(_ u: URL?) { if let u, ["https", "http", "mailto"].contains(u.scheme ?? "") { UIApplication.shared.open(u) } }

    // MARK: where it may go
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler done: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = a.request.url
        if a.shouldPerformDownload { return done(ours(u) || u?.scheme == "blob" || u?.scheme == "data" ? .download : .cancel) }
        if a.targetFrame?.isMainFrame == false || ours(u) || u?.absoluteString == "about:blank" { return done(.allow) }
        done(.cancel); outside(u)
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler done: @escaping (WKNavigationResponsePolicy) -> Void) { done(r.canShowMIMEType ? .allow : .download) }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { outside(a.request.url); return nil }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let x = e as NSError
        if x.code == NSURLErrorCancelled || x.domain == "WebKitErrorDomain" { return }
        web.isHidden = true; trouble.isHidden = false
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }

    // MARK: camera and microphone. iOS still asks the person the first time
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler done: @escaping (WKPermissionDecision) -> Void) { done(o.protocol == "https" && o.host == site && f.isMainFrame ? .grant : .deny) }

    // MARK: messages from the page
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: m, preferredStyle: .alert); a.addAction(UIAlertAction(title: "OK", style: .default) { _ in done() })
        if presentedViewController == nil { present(a, animated: true) } else { done() }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: m, preferredStyle: .alert); a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done(false) }); a.addAction(UIAlertAction(title: "OK", style: .default) { _ in done(true) })
        if presentedViewController == nil { present(a, animated: true) } else { done(false) }
    }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard m.frameInfo.isMainFrame, m.frameInfo.securityOrigin.host == site, let b = m.body as? [String: Any], let k = b["k"] as? String else { return reply(nil, "no") }
        let n = UNUserNotificationCenter.current()
        switch k {
        case "ask": n.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in DispatchQueue.main.async { reply(ok ? "granted" : "denied", nil) } }
        case "state": n.getNotificationSettings { s in let v = s.authorizationStatus == .notDetermined ? "default" : s.authorizationStatus == .denied ? "denied" : "granted"; DispatchQueue.main.async { reply(v, nil) } }
        case "badge": UIApplication.shared.applicationIconBadgeNumber = max(0, (b["n"] as? Int) ?? 0); reply(true, nil)
        case "note":
            let x = UNMutableNotificationContent(); x.title = String(((b["t"] as? String) ?? "Dock").prefix(80)); x.body = String(((b["b"] as? String) ?? "").prefix(250)); x.sound = .default
            n.add(UNNotificationRequest(identifier: UUID().uuidString, content: x, trigger: nil)); reply(true, nil)
        default: reply(nil, "no")
        }
    }

    // MARK: saving files
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String, completionHandler done: @escaping (URL?) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let clean = name.replacingOccurrences(of: "/", with: "-"), f = dir.appendingPathComponent(clean.isEmpty ? "file" : clean)
        files[ObjectIdentifier(d)] = f; done(f)
    }
    func downloadDidFinish(_ d: WKDownload) {
        guard let f = files.removeValue(forKey: ObjectIdentifier(d)) else { return }
        let s = UIActivityViewController(activityItems: [f], applicationActivities: nil)
        s.popoverPresentationController?.sourceView = view
        s.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        s.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
        (presentedViewController ?? self).present(s, animated: true)
    }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { files.removeValue(forKey: ObjectIdentifier(d)) }
}
