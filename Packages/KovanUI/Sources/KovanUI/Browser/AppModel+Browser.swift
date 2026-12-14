import AppKit
import Foundation
import KovanCore

/// The browser tab of a session (design §15.12): opening it beside its terminal and sending the links
/// of the terminal to the right place.
extension AppModel {
    /// Connects the browser tabs to the other stores; the model calls it once when it is created.
    func wireBrowser() {
        // A browser tab in front takes the place of an editor or a changes tab in front.
        browser.onActivate = { [weak self] _ in
            self?.clearFront(except: .browser)
            self?.syncPanes()
        }
        browser.onClosed = { [weak self] _ in self?.panesChanged() }
        browser.onFrontReleased = { [weak sessions] in
            if let id = sessions?.activeSessionID { sessions?.focus(id) }
        }
        browser.focusSuccessor = { [weak self] session in
            guard let self, let group = self.sessions.sessions[session]?.meta.groupID else { return false }
            return self.takeFocusAfterClose(in: group)
        }
        browser.openExternally = { url in NSWorkspace.shared.open(url) }
        sessions.onLinkActivated = { [weak self] session, url in self?.openLink(url, from: session) }
    }

    /// The session whose browser ⌥⌘B shows: the one of the browser tab in front, else the active one.
    var browserTarget: SessionID? {
        if case .browser(let id) = frontTab { return id }
        return sessions.activeSessionID
    }

    /// Whether ⌥⌘B has a session to work on.
    public var canToggleBrowser: Bool { browserTarget != nil }

    /// Whether a session's browser tab is drawn: in front, or as a pane of the layout on screen.
    func isBrowserVisible(_ session: SessionID) -> Bool {
        browser.pages[session] != nil && (frontTab == .browser(session) || isOnScreen(.browser(session)))
    }

    /// Whether the browser of the session ⌥⌘B works on is on screen.
    public var isBrowserOnScreen: Bool { browserTarget.map(isBrowserVisible) ?? false }

    /// ⌥⌘B, the pane header button: opens the browser of the active terminal in a pane beside it — the
    /// keyboard stays in the terminal — or closes it when it is on screen. A browser without a page loads
    /// the first port the session's processes listen on.
    public func toggleBrowser() {
        guard let session = browserTarget, sessions.sessions[session] != nil else { return }
        if isBrowserVisible(session) {
            browser.close(session)
            return
        }
        showBrowser(of: session)
    }

    /// Opens a page of this Mac in a session's browser tab and shows the tab beside its terminal.
    /// An address anywhere else is not opened.
    func openInBrowser(_ url: URL, for session: SessionID) {
        guard sessions.sessions[session] != nil, BrowserAddress.isLoopback(url) else { return }
        browser.open(for: session)
        browser.load(url, in: session)
        showBrowser(of: session)
    }

    /// A link was clicked in a session's terminal (ADR-0028): a page of this Mac opens in the session's
    /// browser, another web page in the default browser, and no other scheme is opened.
    func openLink(_ url: URL, from session: SessionID) {
        switch BrowserAddress.destination(for: url) {
        case .browserPane(let page): openInBrowser(page, for: session)
        case .external(let page): browser.openExternally?(page)
        case .ignored: break
        }
    }

    /// Puts a session's browser tab on screen: in a pane beside its terminal when the group has room,
    /// else in front as a tab. A tab that is on screen already stays where it is.
    private func showBrowser(of session: SessionID) {
        guard let runtime = sessions.sessions[session] else { return }
        let page = browser.open(for: session)
        if page.url == nil, let port = runtime.context.ports.first {
            browser.load(BrowserAddress.url(forPort: port), in: session)
        }
        let tab = TabRef.browser(session)
        guard !isBrowserVisible(session) else { return }
        let group = runtime.meta.groupID
        if let front = frontTab, groupID(of: front) == group {
            // Beside its terminal when that is on screen, else beside the tab in front.
            let terminal = TabRef.session(session)
            let anchor = front == terminal || visibleLayout?.contains(terminal) == true ? terminal : front
            addPane(tab, beside: anchor, axis: .sideBySide, in: group)
        }
        syncPanes()
        if !isBrowserVisible(session) { focus(tab) }
    }
}
