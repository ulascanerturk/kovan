import AppKit
import KovanCore

/// Why the browser pane shows no page (design §15.12).
enum BrowserFailure: Equatable, Sendable {
    /// Nothing answered at the address: the server is not running, or not yet.
    case unreachable(URL)
    /// The page could not be loaded for another reason.
    case failed(URL?, message: String)
}

/// What a browser surface shows at the moment.
struct BrowserNavigationState: Equatable, Sendable {
    /// The address of the page shown or being loaded; nil before the first page.
    var url: URL?
    /// The page's title; empty when it has none.
    var title = ""
    /// Whether a page is being loaded.
    var isLoading = false
    /// How much of the page is loaded, 0…1.
    var progress = 0.0
    /// Whether there is a page to go back to.
    var canGoBack = false
    /// Whether there is a page to go forward to.
    var canGoForward = false
}

/// What a browser surface reports.
enum BrowserDisplayEvent: Equatable, Sendable {
    /// The address, title, progress or history changed.
    case state(BrowserNavigationState)
    /// A page arrived and is being shown: whatever failed before is over.
    case committed
    /// Loading a page failed.
    case failed(BrowserFailure)
}

/// A picture of the visible part of a page (`kovan browser screenshot`, ADR-0039).
struct BrowserPicture: Equatable, Sendable {
    /// The picture as a JPEG file.
    var jpeg: Data
    /// Its size in pixels.
    var width: Int
    var height: Int
}

/// The surface that shows one page of a session's browser. `BrowserWebHost` is the real one (a `WKWebView`,
/// ADR-0028); tests use a fake.
@MainActor
protocol BrowserDisplaying: AnyObject {
    /// The view to put in the pane.
    var view: NSView { get }
    /// Receives what the surface reports.
    var onEvent: (@MainActor (BrowserDisplayEvent) -> Void)? { get set }
    /// Asked when the page opens a window: true when the surface of that window became a page of the
    /// browser; false loads the address here instead.
    var onNewPage: (@MainActor (any BrowserDisplaying) -> Bool)? { get set }
    /// Called when the user opens a link in a page of its own (⌘-click).
    var onOpenInNewPage: (@MainActor (URL) -> Void)? { get set }
    /// Called when a page that was opened by another one closes itself.
    var onCloseRequest: (@MainActor () -> Void)? { get set }
    /// Loads a web page.
    func load(_ url: URL)
    /// Loads the page again.
    func reload()
    /// Stops loading.
    func stopLoading()
    /// Goes to the page before.
    func goBack()
    /// Goes to the page after.
    func goForward()
    /// Gives the page the keyboard.
    func focus()
    /// Ends the page; the surface is not used afterwards.
    func close()
    /// The text the page shows; nil when it has none.
    func text() async -> String?
    /// Runs one action of the app's automation script on the page, in a world the page's own scripts
    /// cannot reach (ADR-0029), and returns its answer as JSON; nil when the page could not run it. A page
    /// that is not served from this Mac is answered for with a refusal: the script never runs on it.
    /// - Parameters:
    ///   - action: `snapshot`, `click`, `fill`, `press`, `probe`, `pulse` or `console`.
    ///   - arguments: the action's texts; they reach the script as values, never as code.
    func run(_ action: String, arguments: [String: String]) async -> String?
    /// From now on the page's `alert`, `confirm`, `prompt` and file choosers are answered at once instead of
    /// shown: an agent's action would wait for the user otherwise (ADR-0039).
    func beginDriving(acceptsDialogs: Bool)
    /// The user is asked again.
    /// - Returns: what the page asked in the meantime and how it was answered, one line each.
    func endDriving() -> [String]
    /// A picture of the visible part of the page; nil when it is not served from this Mac or has no size.
    func screenshot() async -> BrowserPicture?
}
