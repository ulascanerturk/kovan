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
    /// The page tried to leave this Mac by itself; nothing was opened.
    case blocked(URL)
    /// The user clicked a link that leaves this Mac: the default browser should open it.
    case openExternally(URL)
}

/// The surface that shows the page of one browser tab. `BrowserWebHost` is the real one (a `WKWebView`,
/// ADR-0028); tests use a fake.
@MainActor
protocol BrowserDisplaying: AnyObject {
    /// The view to put in the pane.
    var view: NSView { get }
    /// Receives what the surface reports.
    var onEvent: (@MainActor (BrowserDisplayEvent) -> Void)? { get set }
    /// Loads a page of this Mac.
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
    /// cannot reach (ADR-0029), and returns its answer as JSON; nil when the page could not run it.
    /// - Parameters:
    ///   - action: `snapshot`, `click`, `fill` or `probe`.
    ///   - arguments: the action's texts; they reach the script as values, never as code.
    func run(_ action: String, arguments: [String: String]) async -> String?
}
