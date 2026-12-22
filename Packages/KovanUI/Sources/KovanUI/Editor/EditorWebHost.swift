import AppKit
import WebKit

/// The editor surface of the window: Monaco in one web view, one model per open file (ADR-0021).
///
/// The page is loaded from `kovan-editor://` only; calls made before it is ready wait in order. Texts go
/// to the page as arguments of `callAsyncJavaScript`, never inside the script. Nothing is stored on disk:
/// the web view has a non-persistent data store.
@MainActor
final class EditorWebHost: NSObject, EditorDisplaying {
    private let webView: EditorWebView
    private var isReady = false
    /// The theme the page was last given; nil before the first.
    private var drawsDark: Bool?
    /// The folder of each open Markdown file: the preview may show images from these.
    private var imageRoots: [EditorID: String] = [:]
    private var pending: [(script: String, arguments: [String: Any])] = []

    var onEvent: (@MainActor (EditorDisplayEvent) -> Void)?

    var view: NSView { webView }

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let schemeHandler = EditorSchemeHandler()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: EditorSchemeHandler.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.suppressesIncrementalRendering = true
        webView = EditorWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakMessageHandler(self), name: "kovan")
        schemeHandler.imageRoots = { [weak self] in Set(self?.imageRoots.values.map { $0 } ?? []) }
        webView.navigationDelegate = self
        // Transparent until the page paints, so no white flash shows before the editor's own background.
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        #if DEBUG
            webView.isInspectable = true
        #endif
        webView.onAppearanceChange = { [weak self] in self?.applyTheme() }
        applyTheme()
        webView.load(URLRequest(url: EditorSchemeHandler.pageURL))
    }

    /// Draws the page in the theme of the appearance the web view has now.
    private func applyTheme() {
        let isDark = webView.effectiveAppearance.isDark
        guard isDark != drawsDark else { return }
        drawsDark = isDark
        webView.underPageBackgroundColor = NSColor(hex: KovanPalette.of(isDark: isDark).surfaceGround)
        if isReady { configurePage(isDark: isDark) }
    }

    private func configurePage(isDark: Bool) {
        var arguments = EditorTheme.arguments(isDark: isDark)
        arguments["fontSize"] = 13
        webView.callAsyncJavaScript(
            "kovan.configure(theme, tokens, isDark, fontSize)", arguments: arguments, in: nil, in: .page,
            completionHandler: nil)
    }

    func open(_ id: EditorID, path: String, text: String) {
        let url = URL(fileURLWithPath: path)
        if EditorDocument.isMarkdown(url) { imageRoots[id] = url.deletingLastPathComponent().path }
        call("kovan.open(id, path, text)", ["id": id.description, "path": path, "text": text])
    }

    func show(_ id: EditorID) {
        call("kovan.show(id)", ["id": id.description])
    }

    func focus() {
        if let window = webView.window {
            window.makeFirstResponder(webView)
        } else {
            // Not in the window yet: the content area shows it on its next update.
            webView.focusWhenShown = true
        }
        call("kovan.focus()", [:])
    }

    func close(_ id: EditorID) {
        imageRoots[id] = nil
        call("kovan.close(id)", ["id": id.description])
    }

    func replace(_ id: EditorID, text: String) {
        call("kovan.replace(id, text)", ["id": id.description, "text": text])
    }

    func requestSave(_ id: EditorID) {
        call("kovan.requestSave(id)", ["id": id.description])
    }

    func markSaved(_ id: EditorID, version: Int) {
        call("kovan.markSaved(id, version)", ["id": id.description, "version": version])
    }

    func setPreview(_ id: EditorID, mode: EditorPreviewMode) {
        call("kovan.setPreview(id, mode)", ["id": id.description, "mode": mode.rawValue])
    }

    func find(_ command: FindCommand) {
        webView.window?.makeFirstResponder(webView)
        call("kovan.find(action)", ["action": command.rawValue])
    }

    func text(of id: EditorID) async -> String? {
        guard isReady else { return nil }
        // The completion-handler form: the async overload traps when the result does not bridge.
        return await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(
                "return kovan.text(id)", arguments: ["id": id.description], in: nil, in: .page
            ) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
    }

    /// Runs a script in the page and returns its result as JSON text; for tests that look at what the
    /// page shows.
    func evaluateJSON(_ script: String) async -> String? {
        // The completion-handler form: the async overload traps when the result does not bridge.
        await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(
                "return JSON.stringify((() => { \(script) })())", arguments: [:], in: nil, in: .page
            ) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
    }

    private func call(_ script: String, _ arguments: [String: Any]) {
        guard isReady else {
            pending.append((script, arguments))
            return
        }
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page, completionHandler: nil)
    }

    /// The page reported that its editor exists: apply the theme, then run what waited.
    private func pageReady() {
        isReady = true
        configurePage(isDark: drawsDark ?? true)
        let waiting = pending
        pending = []
        for (script, arguments) in waiting { call(script, arguments) }
    }

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        if type == "ready" {
            pageReady()
            return
        }
        if type == "find" {
            guard let command = (message["action"] as? String).flatMap(FindCommand.init(rawValue:)) else { return }
            onEvent?(.findRequested(command))
            return
        }
        guard let raw = message["id"] as? String, let uuid = UUID(uuidString: raw) else { return }
        let id = EditorID(raw: uuid)
        switch type {
        case "opened":
            onEvent?(.opened(id, language: message["language"] as? String ?? ""))
        case "dirty":
            onEvent?(.dirty(id, message["dirty"] as? Bool ?? false))
        case "cursor":
            onEvent?(.cursor(id, line: Self.int(message["line"]), column: Self.int(message["column"])))
        case "openLink":
            guard let href = message["href"] as? String else { return }
            onEvent?(.openLink(id, href: href))
        case "save":
            guard let text = message["text"] as? String else { return }
            onEvent?(.save(id, text: text, version: Self.int(message["version"])))
        default:
            break
        }
    }

    private static func int(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? 0
    }
}

extension EditorWebHost: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        // Only the page itself; links and anything else go nowhere (Kovan makes no network calls).
        let isPage = navigationAction.request.url == EditorSchemeHandler.pageURL
        let allowed = isPage && navigationAction.targetFrame?.isMainFrame == true
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The page's process ended: start it again and let the store open every file anew.
        isReady = false
        pending = []
        webView.load(URLRequest(url: EditorSchemeHandler.pageURL))
        onEvent?(.restarted)
    }
}

/// Forwards page messages without the user content controller keeping the host alive.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var host: EditorWebHost?

    init(_ host: EditorWebHost) {
        self.host = host
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            host?.receive(message.body)
        }
    }
}

extension EditorID {
    init(raw: UUID) {
        self.raw = raw
    }
}

/// The web view of the editor: command-key shortcuts that are not the editor's own reach the app's menu
/// before the page, so ⌘K, ⌘T, ⌘W and the tab shortcuts work in an editor tab too (ADR-0021).
final class EditorWebView: WKWebView {
    /// Take the keyboard as soon as the view is in a window.
    var focusWhenShown = false
    /// Called when the view may have got another appearance: a theme change, or the way into a window.
    var onAppearanceChange: (@MainActor () -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChange?()
        guard focusWhenShown, window != nil else { return }
        focusWhenShown = false
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let hasKeyboard = (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false
        if hasKeyboard, !EditorKeyPolicy.editorOwns(event), NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
