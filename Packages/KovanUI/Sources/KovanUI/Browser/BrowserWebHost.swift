import AppKit
import WebKit

/// The page of one browser tab: a `WKWebView` for `http(s)` pages (ADR-0028).
///
/// Nothing is stored on disk and nothing is shared between tabs: every host has a non-persistent data
/// store of its own. There is no bridge between the page and the app — no script message handler, no
/// user script, no custom scheme.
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

    var onEvent: (@MainActor (BrowserDisplayEvent) -> Void)?

    var view: NSView { webView }

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = BrowserWebView(frame: .zero, configuration: configuration)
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
        // No second window: the page loads here.
        if follows(navigationAction, isMainFrame: true) { webView.load(navigationAction.request) }
        return nil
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
        present(dialog(message, cancellable: false)) { _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        present(dialog(message, cancellable: true)) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void
    ) {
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
