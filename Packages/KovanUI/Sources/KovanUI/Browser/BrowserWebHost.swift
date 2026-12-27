import AppKit
import WebKit

/// The cookies, storage and cache of one session's browser: in memory only, shared by its pages and by
/// nothing else (ADR-0028, ADR-0039).
@MainActor
final class BrowserStorage {
    fileprivate let store = WKWebsiteDataStore.nonPersistent()
}

/// One page of a session's browser: a `WKWebView` for `http(s)` pages (ADR-0028).
///
/// Nothing is stored on disk. There is no channel from the page to the app — no script message handler, no
/// custom scheme. The two scripts a document starts with record the console of a page of this Mac inside
/// the web view (ADR-0039).
@MainActor
final class BrowserWebHost: NSObject, BrowserDisplaying {
    private let webView: BrowserWebView
    private var observations: [NSKeyValueObservation] = []
    private var lastState = BrowserNavigationState()
    /// The world the automation script runs in: the page's scripts cannot see it.
    private static let automationWorld = WKContentWorld.world(name: "app.kovan.automation")
    /// The automation script, from the package's resources.
    private static let automationSource: String? = Bundle.module.url(
        forResource: "BrowserAutomation", withExtension: "js"
    ).flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// The console record: the collector in the app's world first, so it misses nothing (ADR-0039).
    private static let consoleScripts: [WKUserScript] = [
        ("BrowserConsoleCollector", automationWorld), ("BrowserConsolePage", .page),
    ].compactMap { name, world in
        guard let url = Bundle.module.url(forResource: name, withExtension: "js"),
            let source = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
    }

    var onEvent: (@MainActor (BrowserDisplayEvent) -> Void)?
    var onNewPage: (@MainActor (any BrowserDisplaying) -> Bool)?
    var onOpenInNewPage: (@MainActor (URL) -> Void)?
    var onCloseRequest: (@MainActor () -> Void)?
    /// While an agent's action runs: how the page's dialogs are answered, and what they said.
    private var driving: (accepts: Bool, dialogs: [String])?

    var view: NSView { webView }

    /// A page with the storage of its session.
    convenience init(storage: BrowserStorage = BrowserStorage()) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = storage.store
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        for script in Self.consoleScripts { configuration.userContentController.addUserScript(script) }
        self.init(configuration: configuration)
    }

    /// A page with a configuration that is there already: WebKit's own for a window another page opens, which
    /// ties the two together and carries the storage and the scripts.
    private init(configuration: WKWebViewConfiguration) {
        // Not empty: a page in the background is laid out — and can be read — before it is ever shown.
        webView = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.onAppearanceChange = { [weak self] in self?.applyGround() }
        applyGround()
        // The page is the user's own: Safari's Develop menu may inspect it.
        webView.isInspectable = true
        webView.onReload = { [weak self] in self?.reload() }
        observe()
    }

    /// The colour around the page, in the theme of the appearance the web view has now.
    private func applyGround() {
        let palette = KovanPalette.of(isDark: webView.effectiveAppearance.isDark)
        webView.underPageBackgroundColor = NSColor(hex: palette.surfaceGround)
    }

    // MARK: BrowserDisplaying

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    func reload() {
        webView.reload()
    }

    func stopLoading() {
        webView.stopLoading()
    }

    func goBack() {
        webView.goBack()
    }

    func goForward() {
        webView.goForward()
    }

    func focus() {
        if let window = webView.window {
            window.makeFirstResponder(webView)
        } else {
            // Not in the window yet: it takes the keyboard when the pane shows it.
            webView.focusWhenShown = true
        }
    }

    func close() {
        for observation in observations { observation.invalidate() }
        observations = []
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        onEvent = nil
        onNewPage = nil
        onOpenInNewPage = nil
        onCloseRequest = nil
    }

    func text() async -> String? {
        // In the client's world, so the page cannot answer in the app's place. The completion-handler
        // form: the async overload traps when the result does not bridge.
        await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(
                "return document.body ? document.body.innerText : ''", arguments: [:], in: nil, in: .defaultClient
            ) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
    }

    func run(_ action: String, arguments: [String: String]) async -> String? {
        // The script works on pages of this Mac only (ADR-0029): the address is checked here, and the
        // script checks that the document it runs in is the one that was checked.
        guard let url = webView.url, BrowserAddress.isLoopback(url), let host = url.host(percentEncoded: false) else {
            return Self.notLocalReply
        }
        var payload = arguments
        payload["expectedHost"] = host.lowercased()
        payload["expectedPort"] = Self.explicitPort(of: url)
        return await evaluate(action, payload: payload)
    }

    /// What `run` answers for a page that is not served from this Mac.
    static let notLocalReply =
        #"{"ok":false,"code":"unavailable","message":"the page in the browser pane is not served from this "#
        + #"computer; kovan browser works on local pages only (kovan browser open <port>)"}"#

    /// The port as the page's `location.port` gives it: empty for the scheme's own port.
    static func explicitPort(of url: URL) -> String {
        guard let port = url.port else { return "" }
        let standard = url.scheme?.lowercased() == "https" ? 443 : 80
        return port == standard ? "" : String(port)
    }

    /// Evaluates one action of the automation script with the payload as it is; `run` adds the host the
    /// page was checked for.
    func evaluate(_ action: String, payload: [String: String]) async -> String? {
        guard let source = Self.automationSource else { return nil }
        // The texts go as arguments. The completion-handler form: the async overload traps when the
        // result does not bridge.
        return await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(
                source + "\nreturn JSON.stringify(kovanAutomation(action, payload));",
                arguments: ["action": action, "payload": payload], in: nil, in: Self.automationWorld
            ) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
    }

    func beginDriving(acceptsDialogs: Bool) {
        driving = (acceptsDialogs, [])
    }

    func endDriving() -> [String] {
        defer { driving = nil }
        return driving?.dialogs ?? []
    }

    // MARK: Screenshot

    /// The widest picture, in pixels, and the most bytes one may have.
    private static let maxPictureWidth = 1280.0
    private static let maxPictureBytes = 450_000

    func screenshot() async -> BrowserPicture? {
        // The address is checked before and after: the page may leave this Mac in between (ADR-0039).
        guard isLocal, webView.bounds.width >= 1, webView.bounds.height >= 1 else { return nil }
        let configuration = WKSnapshotConfiguration()
        let scale = webView.window?.backingScaleFactor ?? 1
        // The width is in points of the screen the picture is made for.
        configuration.snapshotWidth = NSNumber(value: min(webView.bounds.width, Self.maxPictureWidth) / scale)
        let image = await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, _ in continuation.resume(returning: image) }
        }
        guard isLocal, let image, let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let picture = NSBitmapImageRep(cgImage: bitmap)
        for quality in [0.8, 0.6, 0.4, 0.2] {
            if let jpeg = picture.representation(using: .jpeg, properties: [.compressionFactor: quality]),
                jpeg.count <= Self.maxPictureBytes
            {
                return BrowserPicture(jpeg: jpeg, width: bitmap.width, height: bitmap.height)
            }
        }
        return nil
    }

    private var isLocal: Bool { webView.url.map(BrowserAddress.isLoopback) ?? false }

    // MARK: State

    /// Reports the address, title, progress and history whenever the web view changes one of them.
    private func observe() {
        let publish: @Sendable () -> Void = { [weak self] in
            // WebKit changes these on the main thread.
            MainActor.assumeIsolated { self?.publishState() }
        }
        observations = [
            webView.observe(\.url) { _, _ in publish() },
            webView.observe(\.title) { _, _ in publish() },
            webView.observe(\.isLoading) { _, _ in publish() },
            webView.observe(\.estimatedProgress) { _, _ in publish() },
            webView.observe(\.canGoBack) { _, _ in publish() },
            webView.observe(\.canGoForward) { _, _ in publish() },
        ]
    }

    private func publishState() {
        let state = BrowserNavigationState(
            url: webView.url, title: webView.title ?? "", isLoading: webView.isLoading,
            progress: webView.estimatedProgress, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward)
        guard state != lastState else { return }
        lastState = state
        onEvent?(.state(state))
    }

    /// Reports a failed load; a load the pane itself gave up is not one.
    private func report(_ error: any Error, for webView: WKWebView) {
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain, failure.code == NSURLErrorCancelled { return }
        // 102: the policy cancelled the load (a navigation that left this Mac).
        if failure.domain == "WebKitErrorDomain", failure.code == 102 { return }
        let url = failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? webView.url
        let unreachable: Set<Int> = [
            NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorCannotFindHost,
            NSURLErrorNetworkConnectionLost,
        ]
        if failure.domain == NSURLErrorDomain, unreachable.contains(failure.code), let url {
            onEvent?(.failed(.unreachable(url)))
        } else {
            onEvent?(.failed(.failed(url, message: failure.localizedDescription)))
        }
    }

    /// Applies the navigation policy to a request.
    /// - Returns: true when the web view may load it.
    private func follows(_ action: WKNavigationAction, isMainFrame: Bool) -> Bool {
        BrowserNavigationPolicy.decide(url: action.request.url, isMainFrame: isMainFrame) == .allow
    }
}

extension BrowserWebHost: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        // Nothing is downloaded.
        guard !navigationAction.shouldPerformDownload else {
            decisionHandler(.cancel)
            return
        }
        // A request for a new window has no frame; it is decided like a whole page in `createWebViewWith`.
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        // ⌘-click: the link gets a page of its own, behind this one.
        if navigationAction.navigationType == .linkActivated, navigationAction.modifierFlags.contains(.command),
            let url = navigationAction.request.url, follows(navigationAction, isMainFrame: true), let onOpenInNewPage
        {
            decisionHandler(.cancel)
            onOpenInNewPage(url)
            return
        }
        decisionHandler(follows(navigationAction, isMainFrame: isMainFrame) ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        // What cannot be shown would become a download.
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        onEvent?(.committed)
        publishState()
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        report(error, for: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        report(error, for: webView)
    }

    func webView(
        _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // A development server on this Mac usually has a self-signed certificate; any other host is
        // checked as the system checks it.
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            BrowserAddress.isLoopbackHost(space.host), let trust = space.serverTrust
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onEvent?(.failed(.failed(webView.url, message: Strings.text("browser.error.processEnded"))))
    }
}

extension BrowserWebHost: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard follows(navigationAction, isMainFrame: true) else { return nil }
        // The window becomes a page of the browser, still tied to the one that opened it; without room for
        // another page its address loads here.
        let page = BrowserWebHost(configuration: configuration)
        if onNewPage?(page) == true { return page.webView }
        page.close()
        webView.load(navigationAction.request)
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        onCloseRequest?()
    }

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        if answerWhileDriving("alert", message) != nil {
            completionHandler()
            return
        }
        present(dialog(message, cancellable: false)) { _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        if let accepts = answerWhileDriving("confirm", message) {
            completionHandler(accepts)
            return
        }
        present(dialog(message, cancellable: true)) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        if let accepts = answerWhileDriving("prompt", prompt) {
            completionHandler(accepts ? defaultText ?? "" : nil)
            return
        }
        let alert = dialog(prompt, cancellable: true)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        present(alert) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        // A file is the user's to choose: an agent's click never picks one, whatever it accepts.
        if driving != nil {
            driving?.dialogs.append("file chooser — dismissed; only the user can choose a file")
            completionHandler(nil)
            return
        }
        guard let window = webView.window else {
            completionHandler(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    /// Answers a dialog while an agent's action runs, and notes it for the answer (ADR-0039).
    /// - Returns: whether it is accepted; nil when nobody drives the page and the user is asked.
    private func answerWhileDriving(_ kind: String, _ message: String) -> Bool? {
        guard let accepts = driving?.accepts else { return nil }
        let isAccepted = accepts || kind == "alert"
        let text = ControlText.clean(message, limit: ControlText.bodyLimit)
        driving?.dialogs.append("\(kind) \"\(text)\" — \(isAccepted ? "accepted" : "dismissed")")
        return isAccepted
    }

    /// The alert of a page's `alert`, `confirm` or `prompt`: titled with the page's host, so it cannot be
    /// taken for a question of Kovan's.
    private func dialog(_ message: String, cancellable: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = webView.url.map(BrowserAddress.hostLabel) ?? ""
        alert.informativeText = String(message.prefix(2000))
        alert.addButton(withTitle: Strings.text("browser.dialog.ok"))
        if cancellable { alert.addButton(withTitle: Strings.text("browser.dialog.cancel")) }
        return alert
    }

    /// Shows an alert on the pane's window; without a window the page gets the answer of a cancel.
    private func present(_ alert: NSAlert, completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        guard let window = webView.window else {
            completion(.cancel)
            return
        }
        alert.beginSheetModal(for: window) { response in completion(response) }
    }
}

/// Which command-key shortcuts the page of a browser tab keeps (design §15.12). The others — the
/// palette, the tabs, the panels — reach the app's menu before the page, as in an editor tab.
enum BrowserKeyPolicy {
    /// Keys the page handles with ⌘ alone.
    private static let command: Set<String> = ["z", "x", "c", "v", "a"]

    /// Whether the page should get a key equivalent before the menu.
    /// - Parameters:
    ///   - key: the key's characters ignoring modifiers, lowercased.
    ///   - modifiers: the device-independent modifier flags.
    static func pageOwns(key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .shift, .option, .control])
        switch flags {
        case .command: return command.contains(key)
        case [.command, .shift]: return key == "z"
        default: return false
        }
    }

    /// Whether a key equivalent is ⌘R, which loads the page again.
    static func isReload(key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.intersection([.command, .shift, .option, .control]) == .command && key == "r"
    }
}

/// The web view of a browser tab: command-key shortcuts that are not the page's own reach the app's menu
/// first, and ⌘R loads the page again.
final class BrowserWebView: WKWebView {
    /// Take the keyboard as soon as the view is in a window.
    var focusWhenShown = false
    /// Called when the view has got another appearance (a theme change).
    var onAppearanceChange: (@MainActor () -> Void)?
    /// Called for ⌘R.
    var onReload: (@MainActor () -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusWhenShown, window != nil else { return }
        focusWhenShown = false
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let hasKeyboard = (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false
        guard hasKeyboard else { return super.performKeyEquivalent(with: event) }
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if BrowserKeyPolicy.isReload(key: key, modifiers: modifiers) {
            onReload?()
            return true
        }
        if !BrowserKeyPolicy.pageOwns(key: key, modifiers: modifiers),
            NSApp.mainMenu?.performKeyEquivalent(with: event) == true
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
