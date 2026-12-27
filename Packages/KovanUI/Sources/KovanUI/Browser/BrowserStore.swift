import Foundation
import KovanCore
import Observation

/// Names one page of a session's browser. A number is never used twice in a session, so a name an agent
/// remembers cannot come to mean another page (ADR-0039).
struct BrowserPageID: Hashable, Sendable {
    let session: SessionID
    let number: Int

    /// The name `kovan browser tabs` uses: `t1`.
    var name: String { "t\(number)" }
}

/// One page of a session's browser (design §15.12): what it shows and how loading it stands.
@MainActor
@Observable
final class BrowserPage: Identifiable {
    nonisolated let id: BrowserPageID
    /// The address shown or being loaded; nil while the page is empty.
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
    /// Whether a process of the session read or drove the page with `kovan browser` a moment ago
    /// (ADR-0029); the pane says so.
    var isDriven = false
    @ObservationIgnored var drivenReset: Task<Void, Never>?
    /// Whether an agent's action is under way: a page that opens now is the agent's (ADR-0039).
    @ObservationIgnored var isActing = false
    /// The errors in the page's console the agent was told of.
    @ObservationIgnored var reportedErrors = 0
    /// The page that opened this one, which comes back when it closes.
    @ObservationIgnored var opener: BrowserPageID?
    /// Give the address field the keyboard when the pane shows the page: the user opened it empty.
    @ObservationIgnored var wantsAddress = false
    /// The surface that shows the page; made when the page is first loaded or drawn.
    @ObservationIgnored var display: (any BrowserDisplaying)?

    init(id: BrowserPageID) {
        self.id = id
    }

    /// The session the page belongs to.
    nonisolated var session: SessionID { id.session }

    /// Whether there is a page a script can work on.
    var hasContent: Bool { url != nil && failure == nil }

    /// Whether the page is served from this Mac: the only kind `kovan browser` reads and drives (ADR-0029).
    var isLocal: Bool { hasContent && url.map(BrowserAddress.isLoopback) == true }
}

/// The pages of one session's browser, in the order of their row.
struct BrowserTabs {
    var pages: [BrowserPage] = []
    /// The page the pane shows.
    var shownID: BrowserPageID?
    /// The page the session's agent works on, once it did (ADR-0039).
    var agentID: BrowserPageID?
    var nextNumber = 1
    /// The cookies and storage the pages share.
    let storage: BrowserStorage

    @MainActor
    var shown: BrowserPage? { page(shownID) }

    @MainActor
    func page(_ id: BrowserPageID?) -> BrowserPage? { pages.first { $0.id == id } }
}

/// The browsers of the window (design §15.12, ADR-0028, ADR-0039): at most one per session, with one or more
/// pages that share a data store of the session's, in memory only. Like editor and changes tabs a browser
/// is no session; it can be the tab in front or a pane beside others.
@MainActor
@Observable
public final class BrowserStore {
    /// The most pages of one session: each is a web content process of its own.
    static let maxPages = 12

    /// The open browsers by their session; each has at least one page.
    private(set) var tabs: [SessionID: BrowserTabs] = [:]
    /// The session whose browser is in front of the content area, if one is.
    private(set) var activeID: SessionID?
    /// Makes the surface of a page with its session's storage; tests put a fake here.
    @ObservationIgnored var makeDisplay: @MainActor (BrowserStorage) -> any BrowserDisplaying = {
        BrowserWebHost(storage: $0)
    }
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

    /// The page each session's browser shows.
    var pages: [SessionID: BrowserPage] { tabs.compactMapValues(\.shown) }

    /// The page of the browser in front.
    var activePage: BrowserPage? { activeID.flatMap { tabs[$0]?.shown } }

    /// The page of a name, while it is open.
    func page(_ id: BrowserPageID) -> BrowserPage? { tabs[id.session]?.page(id) }

    // MARK: Browsers

    /// Opens the browser of a session without bringing it to the front; of one that is open the page it
    /// shows is returned.
    @discardableResult
    func open(for session: SessionID) -> BrowserPage {
        if let page = tabs[session]?.shown { return page }
        return addPage(to: session, showing: true)
    }

    /// Brings a session's browser tab to the front.
    func activate(_ session: SessionID) {
        guard tabs[session] != nil else { return }
        activeID = session
        onActivate?(session)
    }

    /// Sends the browser tab in front to the background; another tab takes the content area.
    func deactivate() {
        activeID = nil
    }

    /// Closes a session's browser with all its pages; cookies and storage are gone with it.
    func close(_ session: SessionID) {
        guard let closing = tabs[session] else { return }
        for page in closing.pages { end(page) }
        tabs[session] = nil
        defer { onClosed?(session) }
        guard activeID == session else { return }
        activeID = nil
        if focusSuccessor?(session) == true { return }
        onFrontReleased?()
    }

    /// Closes the browsers whose session is gone.
    func closeOrphans(isAlive: (SessionID) -> Bool) {
        for session in tabs.keys where !isAlive(session) { close(session) }
    }

    // MARK: Pages of a browser

    /// Whether a session's browser takes another page.
    func hasRoom(_ session: SessionID) -> Bool { (tabs[session]?.pages.count ?? 0) < Self.maxPages }

    /// Opens another page in a session's browser.
    /// - Parameters:
    ///   - showing: whether the pane shows it at once.
    ///   - opener: the page it was opened from; it stands right after it.
    ///   - display: the surface, when there is one already (a window another page opened).
    /// - Returns: nil when the browser has no room for another page.
    @discardableResult
    func newPage(
        in session: SessionID, showing: Bool = true, opener: BrowserPage? = nil, display: (any BrowserDisplaying)? = nil
    ) -> BrowserPage? {
        guard hasRoom(session) else { return nil }
        let page = addPage(to: session, showing: showing, after: opener?.id)
        page.opener = opener?.id
        if let display { adopt(display, for: page) }
        return page
    }

    private func addPage(to session: SessionID, showing: Bool, after opener: BrowserPageID? = nil) -> BrowserPage {
        var group = tabs[session] ?? BrowserTabs(storage: BrowserStorage())
        let page = BrowserPage(id: BrowserPageID(session: session, number: group.nextNumber))
        group.nextNumber += 1
        let index = group.pages.firstIndex { $0.id == opener }.map { $0 + 1 } ?? group.pages.endIndex
        group.pages.insert(page, at: index)
        if showing || group.shownID == nil { group.shownID = page.id }
        tabs[session] = group
        return page
    }

    /// Shows a page in its session's pane.
    func show(_ page: BrowserPage) {
        guard tabs[page.session]?.page(page.id) != nil, tabs[page.session]?.shownID != page.id else { return }
        tabs[page.session]?.shownID = page.id
    }

    /// Closes one page; with the last one the browser closes. The page that opened it comes back, else the
    /// one beside it.
    func closePage(_ page: BrowserPage) {
        guard var group = tabs[page.session], let index = group.pages.firstIndex(where: { $0.id == page.id }) else {
            return
        }
        guard group.pages.count > 1 else {
            close(page.session)
            return
        }
        end(page)
        group.pages.remove(at: index)
        let opener = group.page(page.opener)
        if group.shownID == page.id {
            group.shownID = (opener ?? group.pages[min(index, group.pages.count - 1)]).id
        }
        if group.agentID == page.id { group.agentID = opener?.id }
        tabs[page.session] = group
    }

    /// Closes the page a session's browser shows (⌘W, with the browser in front).
    func closeShownPage(of session: SessionID) {
        if let page = tabs[session]?.shown { closePage(page) }
    }

    private func end(_ page: BrowserPage) {
        page.display?.close()
        page.display = nil
        page.drivenReset?.cancel()
    }

    /// Makes a page the one the session's agent works on.
    func setAgentPage(_ page: BrowserPage) {
        guard tabs[page.session]?.agentID != page.id else { return }
        tabs[page.session]?.agentID = page.id
    }

    // MARK: Loading

    /// The surface of a page; made on first use.
    func display(for page: BrowserPage) -> any BrowserDisplaying {
        if let display = page.display { return display }
        let display = makeDisplay(tabs[page.session]?.storage ?? BrowserStorage())
        adopt(display, for: page)
        return display
    }

    /// Ties a surface to its page.
    private func adopt(_ display: any BrowserDisplaying, for page: BrowserPage) {
        display.onEvent = { [weak self, weak page] event in
            guard let page else { return }
            self?.receive(event, for: page)
        }
        display.onNewPage = { [weak self, weak page] window in
            guard let self, let page else { return false }
            return self.adoptWindow(window, from: page)
        }
        display.onOpenInNewPage = { [weak self, weak page] url in
            guard let self, let page else { return }
            // Without room the link is followed where it is.
            self.load(url, in: self.newPage(in: page.session, showing: false, opener: page) ?? page)
        }
        display.onCloseRequest = { [weak self, weak page] in
            if let page { self?.closePage(page) }
        }
        page.display = display
    }

    /// A page opened a window: it becomes a page beside it, shown when its opener is, and the agent's when
    /// the agent's action opened it.
    private func adoptWindow(_ window: any BrowserDisplaying, from opener: BrowserPage) -> Bool {
        let isShown = tabs[opener.session]?.shownID == opener.id
        guard let page = newPage(in: opener.session, showing: isShown, opener: opener, display: window) else {
            return false
        }
        page.isLoading = true
        if opener.isActing { setAgentPage(page) }
        return true
    }

    /// Loads a web page. Anything but an `http(s)` address is not loaded.
    /// - Returns: false when the page is closed or the address is no web page.
    @discardableResult
    func load(_ url: URL, in page: BrowserPage) -> Bool {
        guard self.page(page.id) != nil, BrowserAddress.isWebPage(url) else { return false }
        let target = BrowserAddress.normalized(url)
        page.url = target
        page.title = ""
        page.failure = nil
        page.isLoading = true
        page.progress = 0
        display(for: page).load(target)
        return true
    }

    /// Loads what the user typed into the address field: a port, an address of this Mac or a site.
    /// - Returns: false when the text is no web address; nothing is loaded then.
    @discardableResult
    func submit(_ text: String, in page: BrowserPage) -> Bool {
        guard let url = BrowserAddress.parse(text) else { return false }
        return load(url, in: page)
    }

    /// Loads the page again; after a failure, tries its address once more.
    func reload(_ page: BrowserPage) {
        switch page.failure {
        case .unreachable(let url), .failed(let url?, _):
            load(url, in: page)
        case .failed(nil, _), nil:
            guard let url = page.url else { return }
            if page.failure != nil {
                load(url, in: page)
            } else {
                display(for: page).reload()
            }
        }
    }

    /// Stops loading the page.
    func stopLoading(_ page: BrowserPage) {
        page.display?.stopLoading()
    }

    /// Goes to the page before.
    func goBack(_ page: BrowserPage) {
        guard page.canGoBack else { return }
        page.failure = nil
        page.display?.goBack()
    }

    /// Goes to the page after.
    func goForward(_ page: BrowserPage) {
        guard page.canGoForward else { return }
        page.failure = nil
        page.display?.goForward()
    }

    /// Hands the page to the default browser.
    func openInDefaultBrowser(_ page: BrowserPage) {
        guard let url = page.url else { return }
        openExternally?(url)
    }

    /// Gives the page the keyboard.
    func focus(_ page: BrowserPage) {
        page.display?.focus()
    }

    /// The text the page a session's browser shows has; nil when there is none.
    func text(of session: SessionID) async -> String? {
        guard let page = pages[session], page.hasContent else { return nil }
        return await page.display?.text()
    }

    // MARK: Events

    private func receive(_ event: BrowserDisplayEvent, for page: BrowserPage) {
        switch event {
        case .committed:
            // A page arrived — one the user asked for, or one the page before fetched by itself (a
            // development server that came back): what failed before is over.
            page.failure = nil
            page.reportedErrors = 0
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
        }
    }
}
