import Foundation
import KovanCore
import Observation

/// The browser tab of one session (design §15.12): what its page shows and how loading it stands.
@MainActor
@Observable
final class BrowserPage: Identifiable {
    /// The session the tab belongs to; also the tab's identity.
    nonisolated let id: SessionID
    /// The address shown or being loaded; nil while the tab has no page.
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
    /// Why no page is shown, when loading failed.
    var failure: BrowserFailure?
    /// A navigation that left this Mac and was not followed; the pane offers the default browser for it.
    var blocked: URL?
    /// Whether a process of the session read or drove the page with `kovan browser` a moment ago
    /// (ADR-0029); the pane says so.
    var isDriven = false
    @ObservationIgnored var drivenReset: Task<Void, Never>?
    /// The surface that shows the page; made when the page is first loaded or drawn.
    @ObservationIgnored var display: (any BrowserDisplaying)?

    init(id: SessionID) {
        self.id = id
    }
}

/// The browser tabs of the window (design §15.12, ADR-0028): at most one per session, each with a web
/// view and a data store of its own, in memory only. Like editor and changes tabs they are not sessions;
/// a browser tab can be the tab in front or a pane beside others.
@MainActor
@Observable
public final class BrowserStore {
    /// The open browser tabs by their session.
    private(set) var pages: [SessionID: BrowserPage] = [:]
    /// The browser tab in front of the content area, if one is.
    private(set) var activeID: SessionID?
    /// Makes the surface of a tab; tests put a fake here.
    @ObservationIgnored var makeDisplay: @MainActor () -> any BrowserDisplaying = { BrowserWebHost() }
    /// Opens an address in the default browser; set by the app model.
    @ObservationIgnored var openExternally: (@MainActor (URL) -> Void)?
    /// Called when a browser tab came to the front.
    @ObservationIgnored var onActivate: (@MainActor (SessionID) -> Void)?
    /// Called after a browser tab closed.
    @ObservationIgnored var onClosed: (@MainActor (SessionID) -> Void)?
    /// Called when the tab in front closed and nothing took its place: the terminal behind comes back.
    @ObservationIgnored var onFrontReleased: (@MainActor () -> Void)?
    /// Asked when the browser tab in front closed: true when the pane beside it took the focus.
    @ObservationIgnored var focusSuccessor: (@MainActor (SessionID) -> Bool)?
    /// How long the pane keeps saying that an agent drives the page after its last action.
    @ObservationIgnored var drivenPeriod: Duration = .seconds(4)

    /// Creates an empty store.
    public init() {}

    /// The browser tab in front.
    var activePage: BrowserPage? { activeID.flatMap { pages[$0] } }

    // MARK: Tabs

    /// Opens the browser tab of a session without bringing it to the front; one that is open is returned.
    @discardableResult
    func open(for session: SessionID) -> BrowserPage {
        if let page = pages[session] { return page }
        let page = BrowserPage(id: session)
        pages[session] = page
        return page
    }

    /// Brings a session's browser tab to the front.
    func activate(_ session: SessionID) {
        guard pages[session] != nil else { return }
        activeID = session
        onActivate?(session)
    }

    /// Sends the browser tab in front to the background; another tab takes the content area.
    func deactivate() {
        activeID = nil
    }

    /// Closes a session's browser tab; its page, cookies and storage are gone with it.
    func close(_ session: SessionID) {
        guard let page = pages[session] else { return }
        page.display?.close()
        page.display = nil
        page.drivenReset?.cancel()
        pages[session] = nil
        defer { onClosed?(session) }
        guard activeID == session else { return }
        activeID = nil
        if focusSuccessor?(session) == true { return }
        onFrontReleased?()
    }

    /// Closes the tabs whose session is gone.
    func closeOrphans(isAlive: (SessionID) -> Bool) {
        for session in pages.keys where !isAlive(session) { close(session) }
    }

    // MARK: Pages

    /// The surface of a tab; made on first use.
    func display(for page: BrowserPage) -> any BrowserDisplaying {
        if let display = page.display { return display }
        let display = makeDisplay()
        let session = page.id
        display.onEvent = { [weak self] event in self?.receive(event, for: session) }
        page.display = display
        return display
    }

    /// Loads a page of this Mac in a session's tab. An address anywhere else is not loaded.
    /// - Returns: false when the tab is not open or the address is not one of this Mac.
    @discardableResult
    func load(_ url: URL, in session: SessionID) -> Bool {
        guard let page = pages[session], BrowserAddress.isLoopback(url) else { return false }
        let target = BrowserAddress.normalized(url)
        page.url = target
        page.title = ""
        page.failure = nil
        page.blocked = nil
        page.isLoading = true
        page.progress = 0
        display(for: page).load(target)
        return true
    }

    /// Loads what the user typed into the address field: a port or an address of this Mac.
    /// - Returns: false when the text is neither; nothing is loaded then.
    @discardableResult
    func submit(_ text: String, in session: SessionID) -> Bool {
        guard let url = BrowserAddress.parse(text) else { return false }
        return load(url, in: session)
    }

    /// Loads the page again; after a failure, tries its address once more.
    func reload(_ session: SessionID) {
        guard let page = pages[session] else { return }
        switch page.failure {
        case .unreachable(let url), .failed(let url?, _):
            load(url, in: session)
        case .failed(nil, _), nil:
            guard let url = page.url else { return }
            if page.failure != nil {
                load(url, in: session)
            } else {
                page.blocked = nil
                display(for: page).reload()
            }
        }
    }

    /// Stops loading the page.
    func stopLoading(_ session: SessionID) {
        pages[session]?.display?.stopLoading()
    }

    /// Goes to the page before.
    func goBack(_ session: SessionID) {
        guard let page = pages[session], page.canGoBack else { return }
        page.failure = nil
        page.blocked = nil
        page.display?.goBack()
    }

    /// Goes to the page after.
    func goForward(_ session: SessionID) {
        guard let page = pages[session], page.canGoForward else { return }
        page.failure = nil
        page.blocked = nil
        page.display?.goForward()
    }

    /// Hands the tab's page — or the navigation it refused — to the default browser.
    func openInDefaultBrowser(_ session: SessionID, blocked: Bool = false) {
        guard let page = pages[session], let url = blocked ? page.blocked : page.url else { return }
        if blocked { page.blocked = nil }
        openExternally?(url)
    }

    /// Takes the note about a refused navigation away.
    func dismissBlocked(_ session: SessionID) {
        pages[session]?.blocked = nil
    }

    /// Gives a tab's page the keyboard.
    func focus(_ session: SessionID) {
        pages[session]?.display?.focus()
    }

    /// The text a tab's page shows; nil when there is none.
    func text(of session: SessionID) async -> String? {
        guard let page = pages[session], page.url != nil, page.failure == nil else { return nil }
        return await page.display?.text()
    }

    // MARK: Events

    private func receive(_ event: BrowserDisplayEvent, for session: SessionID) {
        guard let page = pages[session] else { return }
        switch event {
        case .committed:
            // A page arrived — one the user asked for, or one the page before fetched by itself (a
            // development server that came back): what failed before is over.
            page.failure = nil
        case .state(let state):
            // While a failure shows, the address stays the one that failed (the surface is back at the
            // page before it).
            if page.failure == nil, let url = state.url, page.url != url { page.url = url }
            if page.title != state.title { page.title = state.title }
            // After a failure the surface may still count down a load that is over.
            let isLoading = state.isLoading && page.failure == nil
            if page.isLoading != isLoading { page.isLoading = isLoading }
            if page.progress != state.progress { page.progress = state.progress }
            if page.canGoBack != state.canGoBack { page.canGoBack = state.canGoBack }
            if page.canGoForward != state.canGoForward { page.canGoForward = state.canGoForward }
        case .failed(let failure):
            page.failure = failure
            page.isLoading = false
        case .blocked(let url):
            page.blocked = url
        case .openExternally(let url):
            openExternally?(url)
        }
    }
}
