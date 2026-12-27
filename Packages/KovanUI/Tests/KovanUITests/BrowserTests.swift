import AppKit
import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// `BrowserDisplaying` over memory: remembers what it was asked and reports what the test tells it to.
@MainActor
final class FakeBrowserDisplay: BrowserDisplaying {
    enum Call: Equatable {
        case load(URL)
        case reload, stop, back, forward, focus, close
        case run(String, [String: String])
    }

    let view = NSView()
    var onEvent: (@MainActor (BrowserDisplayEvent) -> Void)?
    var onNewPage: (@MainActor (any BrowserDisplaying) -> Bool)?
    var onOpenInNewPage: (@MainActor (URL) -> Void)?
    var onCloseRequest: (@MainActor () -> Void)?
    /// The storage the surface was made with.
    var storage: BrowserStorage?
    /// What the page asks while it is driven, and whether the driver accepts.
    var dialogs: [String] = []
    private(set) var drives: [Bool] = []
    var picture: BrowserPicture?
    private(set) var calls: [Call] = []
    var pageText: String?

    func load(_ url: URL) { calls.append(.load(url)) }
    func reload() { calls.append(.reload) }
    func stopLoading() { calls.append(.stop) }
    func goBack() { calls.append(.back) }
    func goForward() { calls.append(.forward) }
    func focus() { calls.append(.focus) }
    func close() { calls.append(.close) }
    func text() async -> String? { pageText }

    /// What the automation script answers to each action, as JSON; nil for an action stands for a page
    /// that could not run it.
    var scriptReplies: [String: String] = [:]

    func run(_ action: String, arguments: [String: String]) async -> String? {
        calls.append(.run(action, arguments))
        onRun?(action)
        return scriptReplies[action]
    }

    /// Called when an action runs: a page that does something with it.
    var onRun: (@MainActor (String) -> Void)?

    func beginDriving(acceptsDialogs: Bool) { drives.append(acceptsDialogs) }
    func endDriving() -> [String] { dialogs }
    func screenshot() async -> BrowserPicture? { picture }

    /// The page reports something.
    func send(_ event: BrowserDisplayEvent) { onEvent?(event) }
}

private func url(_ text: String) -> URL {
    URL(string: text) ?? URL(fileURLWithPath: "/")
}

@Suite("Browser addresses")
struct BrowserAddressTests {
    @Test(
        "hosts of this Mac",
        arguments: [
            "localhost", "LOCALHOST", "app.localhost", "localhost.", "127.0.0.1", "127.8.9.10", "::1", "[::1]",
            "0.0.0.0", "::", "0:0:0:0:0:0:0:1",
        ])
    func loopbackHosts(host: String) {
        #expect(BrowserAddress.isLoopbackHost(host))
    }

    @Test(
        "hosts anywhere else",
        arguments: [
            "example.com", "localhost.example.com", "notlocalhost", "128.0.0.1", "192.168.1.5", "10.0.0.1", "127.1",
            "2130706433", "::2", "fe80::1", "", "localhost:3000",
        ])
    func otherHosts(host: String) {
        #expect(!BrowserAddress.isLoopbackHost(host))
    }

    @Test("a web page of this Mac needs http or https and a loopback host; the user part does not count")
    func loopbackURLs() {
        #expect(BrowserAddress.isLoopback(url("http://localhost:3000/a?b#c")))
        #expect(BrowserAddress.isLoopback(url("https://127.0.0.1:8443")))
        #expect(BrowserAddress.isLoopback(url("http://[::1]:8080/")))
        #expect(!BrowserAddress.isLoopback(url("http://localhost@example.com/")))
        #expect(!BrowserAddress.isLoopback(url("http://example.com/#@localhost")))
        #expect(!BrowserAddress.isLoopback(url("file:///etc/hosts")))
        #expect(!BrowserAddress.isLoopback(url("ftp://localhost/")))
        #expect(!BrowserAddress.isLoopback(url("javascript:alert(1)")))
    }

    @Test("the address field takes a port, an address of this Mac, a site or a whole URL — web addresses only")
    func parsing() {
        #expect(BrowserAddress.parse("3000") == url("http://localhost:3000"))
        #expect(BrowserAddress.parse("  5173 ") == url("http://localhost:5173"))
        #expect(BrowserAddress.parse("localhost:5173/x?y=1") == url("http://localhost:5173/x?y=1"))
        #expect(BrowserAddress.parse("127.0.0.1:8080") == url("http://127.0.0.1:8080"))
        #expect(BrowserAddress.parse("https://localhost:8443/a") == url("https://localhost:8443/a"))
        #expect(BrowserAddress.parse("http://0.0.0.0:8000/") == url("http://localhost:8000/"))
        // A site without a scheme is loaded over https; with one, as written.
        #expect(BrowserAddress.parse("example.com") == url("https://example.com"))
        #expect(BrowserAddress.parse("docs.example.com/a?b=1") == url("https://docs.example.com/a?b=1"))
        #expect(BrowserAddress.parse("http://example.com/x") == url("http://example.com/x"))
        for refused in [
            "0", "70000", "", "word", "two words", "localhost 3000", "file:///etc/hosts", "javascript:alert(1)",
            "ftp://example.com", ".com", "example.",
        ] {
            #expect(BrowserAddress.parse(refused) == nil, "\(refused)")
        }
    }

    @Test("an agent's open takes a port or an address of this Mac only")
    func parsingLoopback() {
        #expect(BrowserAddress.parseLoopback("3000") == url("http://localhost:3000"))
        #expect(BrowserAddress.parseLoopback("localhost:5173/x") == url("http://localhost:5173/x"))
        #expect(BrowserAddress.parseLoopback("example.com") == nil)
        #expect(BrowserAddress.parseLoopback("https://example.com") == nil)
        #expect(BrowserAddress.isWebPage(url("https://example.com/a")) && !BrowserAddress.isWebPage(url("file:///x")))
    }

    @Test("a terminal link to a web page goes to the browser pane; any other scheme goes nowhere")
    func destinations() {
        let local = url("http://localhost:3000/")
        let away = url("https://example.com/a")
        #expect(BrowserAddress.destination(for: local) == .browserPane(local))
        #expect(
            BrowserAddress.destination(for: url("http://0.0.0.0:8000")) == .browserPane(url("http://localhost:8000")))
        #expect(BrowserAddress.destination(for: away) == .browserPane(away))
        #expect(BrowserAddress.destination(for: url("file:///etc/hosts")) == .ignored)
        #expect(BrowserAddress.destination(for: url("mailto:a@example.com")) == .ignored)
        #expect(BrowserAddress.destination(for: url("x-custom://localhost/")) == .ignored)
    }

    @Test("the field shows an address without http:// and without a lone slash")
    func display() {
        #expect(BrowserAddress.display(url("http://localhost:3000/")) == "localhost:3000")
        #expect(BrowserAddress.display(url("http://localhost:3000/a/")) == "localhost:3000/a/")
        #expect(BrowserAddress.display(url("https://localhost:8443/")) == "https://localhost:8443")
        #expect(BrowserAddress.hostLabel(url("https://example.com/a")) == "example.com")
        #expect(BrowserAddress.hostLabel(url("http://localhost:3000/a")) == "localhost:3000")
    }

    @Test("the whole page goes to web addresses only; what the page embeds is the page's business")
    func navigationPolicy() {
        typealias Policy = BrowserNavigationPolicy
        #expect(Policy.decide(url: url("http://localhost:3000/next"), isMainFrame: true) == .allow)
        #expect(Policy.decide(url: url("https://example.com/login"), isMainFrame: true) == .allow)
        #expect(Policy.decide(url: url("about:blank"), isMainFrame: true) == .allow)
        #expect(Policy.decide(url: url("file:///etc/hosts"), isMainFrame: true) == .cancel)
        #expect(Policy.decide(url: url("mailto:a@example.com"), isMainFrame: true) == .cancel)
        #expect(Policy.decide(url: url("data:text/html,x"), isMainFrame: true) == .cancel)
        #expect(Policy.decide(url: url("x-custom://run"), isMainFrame: true) == .cancel)
        #expect(Policy.decide(url: nil, isMainFrame: true) == .cancel)
        #expect(Policy.decide(url: url("https://example.com/embed"), isMainFrame: false) == .allow)
        #expect(Policy.decide(url: url("about:srcdoc"), isMainFrame: false) == .allow)
        #expect(Policy.decide(url: url("file:///etc/hosts"), isMainFrame: false) == .cancel)
    }

    @Test("the page keeps the clipboard and undo keys; the other command keys go to the menu; ⌘R reloads")
    func keys() {
        #expect(BrowserKeyPolicy.pageOwns(key: "c", modifiers: .command))
        #expect(BrowserKeyPolicy.pageOwns(key: "z", modifiers: [.command, .shift]))
        #expect(!BrowserKeyPolicy.pageOwns(key: "k", modifiers: .command))
        #expect(!BrowserKeyPolicy.pageOwns(key: "w", modifiers: .command))
        #expect(!BrowserKeyPolicy.pageOwns(key: "b", modifiers: [.command, .option]))
        #expect(BrowserKeyPolicy.isReload(key: "r", modifiers: .command))
        #expect(!BrowserKeyPolicy.isReload(key: "r", modifiers: [.command, .shift]))
    }
}

@Suite("Browser tab", .timeLimit(.minutes(1)))
@MainActor
struct BrowserTests {
    private let home = FileManager.default.temporaryDirectory

    private struct Setup {
        let fixture: StoreFixture
        let group: GroupID
        let shells: [SessionID]
        let displays: DisplayBox
        var model: AppModel { fixture.model }
    }

    /// The fake surfaces the store made, in order.
    @MainActor
    private final class DisplayBox {
        var all: [FakeBrowserDisplay] = []
        var opened: [URL] = []
        var last: FakeBrowserDisplay? { all.last }
    }

    private func setup(shells count: Int = 2) async throws -> Setup {
        let fixture = StoreFixture()
        let displays = DisplayBox()
        fixture.model.browser.makeDisplay = { storage in
            let display = FakeBrowserDisplay()
            display.storage = storage
            displays.all.append(display)
            return display
        }
        fixture.model.browser.openExternally = { displays.opened.append($0) }
        let group = fixture.model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<count { ids.append(try await fixture.model.sessions.openShell(in: group, cwd: home)) }
        if let first = ids.first { fixture.model.sessions.focus(first) }
        return Setup(fixture: fixture, group: group, shells: ids, displays: displays)
    }

    private func isOnScreen(_ id: SessionID, _ model: AppModel) -> Bool {
        guard let session = model.sessions.sessions[id] else { return false }
        return session.isVisible && !session.surface.isRenderingPaused
    }

    // MARK: Opening and closing

    @Test("⌥⌘B opens the browser beside its terminal and leaves the terminal in front; without a port it is empty")
    func opensBeside() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        #expect(model.canToggleBrowser && !model.isBrowserOnScreen)

        model.toggleBrowser()
        let pair: PaneNode<TabRef> = .split(
            axis: .sideBySide, ratio: 0.5, first: .leaf(.session(one)), second: .leaf(.browser(one)))
        #expect(model.visibleLayout?.root == pair)
        #expect(model.frontTab == .session(one), "the keyboard stays in the terminal")
        #expect(model.isBrowserOnScreen && model.isBrowserVisible(one))
        #expect(model.tabs(in: setup.group) == [.session(one), .session(two), .browser(one)])
        #expect(model.groupID(of: .browser(one)) == setup.group)
        #expect(isOnScreen(one, model))
        #expect(model.browser.pages[one]?.url == nil)
        #expect(setup.displays.all.isEmpty, "no web view before there is a page to show")
    }

    @Test("a browser without a page loads the first port its session listens on")
    func loadsDetectedPort() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.sessions.sessions[one]?.context.ports = [5173, 8080]

        model.toggleBrowser()
        #expect(model.browser.pages[one]?.url == url("http://localhost:5173"))
        #expect(setup.displays.last?.calls == [.load(url("http://localhost:5173"))])
    }

    @Test("the same command closes a browser that is on screen: its page is gone")
    func togglesClosed() async throws {
        let setup = try await setup()
        let model = setup.model
        model.sessions.sessions[setup.shells[0]]?.context.ports = [3000]
        model.toggleBrowser()
        model.toggleBrowser()
        #expect(model.browser.pages.isEmpty)
        #expect(model.visibleLayout == nil)
        #expect(model.frontTab == .session(setup.shells[0]))
        #expect(!model.isBrowserOnScreen)
        #expect(setup.displays.last?.calls.last == .close)
    }

    @Test("a browser tab can be the tab in front: the terminal goes behind it, ⌘W closes it and the terminal is back")
    func inFront() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleBrowser()

        model.focus(.browser(one))
        #expect(model.frontTab == .browser(one))
        #expect(model.isTerminalBehind)
        #expect(model.activeGroup?.id == setup.group)
        #expect(model.browserTarget == one)

        model.closePane(.browser(one))
        #expect(model.frontTab == .session(one), "the pane beside it takes the focus")
        model.focus(.browser(one))
        #expect(model.visibleLayout == nil && model.frontTab == .browser(one))
        #expect(!isOnScreen(one, model), "alone in front, the browser hides its terminal")

        model.closeActiveSession()
        #expect(model.browser.pages.isEmpty)
        #expect(model.frontTab == .session(one))
        #expect(isOnScreen(one, model))
    }

    @Test("an editor, a changes tab and a browser tab take the front from one another")
    func oneTabInFront() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.changes.open(for: one)
        model.browser.open(for: one)

        model.focus(.browser(one))
        #expect(model.frontTab == .browser(one))
        model.focus(.changes(one))
        #expect(model.frontTab == .changes(one) && model.browser.activeID == nil)
        model.focus(.browser(one))
        #expect(model.frontTab == .browser(one) && model.changes.activeID == nil)
        model.sessions.focus(one)
        #expect(model.frontTab == .session(one) && model.browser.activeID == nil)
    }

    @Test("a browser tab goes with its session")
    func closesWithSession() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.sessions.sessions[one]?.context.ports = [3000]
        model.toggleBrowser()

        await model.sessions.close(one)
        #expect(model.browser.pages.isEmpty)
        #expect(setup.displays.last?.calls.last == .close)
        #expect(model.visibleLayout == nil)
        #expect(model.frontTab == .session(setup.shells[1]))
    }

    @Test("a browser pane is not stored: the tree closes over it")
    func notStored() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        model.toggleBrowser()
        #expect(model.storedPaneLayout.isEmpty, "a terminal and its browser: nothing worth storing")

        model.splitPane(.stacked)
        #expect(model.visibleLayout?.tabs.count == 3)
        let stored = try #require(model.storedPaneLayout.groups[setup.group])
        #expect(Set(stored.root.leaves) == [StoredPane(session: one), StoredPane(session: two)])
    }

    // MARK: Links

    @Test("a link of this Mac clicked in a terminal opens in that session's browser, beside the terminal")
    func localLink() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]

        model.sessions.handle(.hyperlink(url("http://127.0.0.1:4000/docs")), for: one)
        #expect(model.browser.pages[one]?.url == url("http://127.0.0.1:4000/docs"))
        #expect(setup.displays.last?.calls == [.load(url("http://127.0.0.1:4000/docs"))])
        #expect(model.isBrowserVisible(one))
        #expect(model.frontTab == .session(one))
        #expect(setup.displays.opened.isEmpty)

        // A second link leaves that page alone and gets one of its own; the first again loads it again.
        model.sessions.handle(.hyperlink(url("http://0.0.0.0:4000/")), for: one)
        #expect(setup.displays.all.count == 2)
        #expect(setup.displays.last?.calls == [.load(url("http://localhost:4000/"))])
        #expect(model.browser.pages[one]?.url == url("http://localhost:4000/"))
        model.sessions.handle(.hyperlink(url("http://127.0.0.1:4000/docs")), for: one)
        #expect(setup.displays.all.count == 2 && setup.displays.all[0].calls.count == 2)
        #expect(model.browser.pages[one]?.id.name == "t1")
    }

    @Test("a link to another site opens in the pane too; other schemes go nowhere")
    func otherLinks() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]

        model.sessions.handle(.hyperlink(url("file:///etc/hosts")), for: one)
        model.sessions.handle(.hyperlink(url("x-custom://localhost/run")), for: one)
        #expect(model.browser.pages.isEmpty && model.visibleLayout == nil)

        model.sessions.handle(.hyperlink(url("https://example.com/a")), for: one)
        #expect(model.browser.pages[one]?.url == url("https://example.com/a"))
        #expect(setup.displays.last?.calls == [.load(url("https://example.com/a"))])
        #expect(model.isBrowserVisible(one) && model.frontTab == .session(one))
        #expect(setup.displays.opened.isEmpty, "nothing is handed to the default browser")
        #expect(model.browser.pages[one]?.isLocal == false, "a page that is not this Mac's")
    }

    // MARK: Pages

    @Test("the address field loads web addresses and refuses what is none")
    func submit() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleBrowser()
        let page = try #require(model.browser.pages[one])

        #expect(!model.browser.submit("not an address", in: page))
        #expect(!model.browser.submit("file:///etc/hosts", in: page))
        #expect(!model.browser.load(url("file:///etc/hosts"), in: page))
        #expect(setup.displays.all.isEmpty && model.browser.pages[one]?.url == nil)

        #expect(model.browser.submit("3000", in: page))
        #expect(setup.displays.last?.calls == [.load(url("http://localhost:3000"))])
        #expect(model.browser.pages[one]?.isLoading == true)
        #expect(page.hasContent && page.isLocal)

        #expect(model.browser.submit("example.com/docs", in: page))
        #expect(setup.displays.last?.calls.last == .load(url("https://example.com/docs")))
        #expect(page.hasContent && !page.isLocal)
    }

    @Test("the page follows what its surface reports; a failure keeps the address and can be tried again")
    func events() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleBrowser()
        let page = try #require(model.browser.pages[one])
        model.browser.submit("3000", in: page)
        let display = try #require(setup.displays.last)

        display.send(
            .state(
                BrowserNavigationState(
                    url: url("http://localhost:3000/home"), title: "Ana sayfa", isLoading: false, progress: 1,
                    canGoBack: true, canGoForward: false)))
        #expect(page.url == url("http://localhost:3000/home") && page.title == "Ana sayfa")
        #expect(!page.isLoading && page.canGoBack && !page.canGoForward)
        #expect(model.tabs(in: setup.group).contains(.browser(one)))

        model.browser.goForward(page)
        model.browser.goBack(page)
        #expect(display.calls.suffix(1) == [.back], "forward is not offered, back is")

        model.browser.load(url("http://localhost:9/"), in: page)
        display.send(.failed(.unreachable(url("http://localhost:9/"))))
        // The surface is back at the page before; the tab still names what failed.
        display.send(.state(BrowserNavigationState(url: url("http://localhost:3000/home"), title: "Ana sayfa")))
        // Nor does a load that still counts down take the failure away.
        display.send(.state(BrowserNavigationState(url: url("http://localhost:3000/home"), isLoading: true)))
        #expect(page.failure == .unreachable(url("http://localhost:9/")))
        #expect(page.url == url("http://localhost:9/") && !page.isLoading)
        #expect(await model.browser.text(of: one) == nil, "nothing to read while the page failed")

        model.browser.reload(page)
        #expect(display.calls.last == .load(url("http://localhost:9/")))
        #expect(page.failure == nil)

        // The server comes back and the page before reloads itself: the failure is over.
        display.send(.failed(.unreachable(url("http://localhost:9/"))))
        display.send(.committed)
        display.send(.state(BrowserNavigationState(url: url("http://localhost:3000/home"), title: "Ana sayfa")))
        #expect(page.failure == nil && page.url == url("http://localhost:3000/home"))
    }

    @Test("the default browser opens the page only when the user asks")
    func openInDefaultBrowser() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleBrowser()
        let page = try #require(model.browser.pages[one])
        model.browser.openInDefaultBrowser(page)
        #expect(setup.displays.opened.isEmpty, "no page, nothing to hand over")

        model.browser.submit("3000", in: page)
        #expect(setup.displays.opened.isEmpty)
        model.browser.openInDefaultBrowser(page)
        #expect(setup.displays.opened == [url("http://localhost:3000")])
    }

    // MARK: Several pages (ADR-0039)

    @Test("pages share their session's storage and nobody else's; a name is never used twice")
    func severalPages() async throws {
        let setup = try await setup()
        let store = setup.model.browser
        let (one, two) = (setup.shells[0], setup.shells[1])
        let first = store.open(for: one)
        store.submit("3000", in: first)
        let second = try #require(store.newPage(in: one))
        store.submit("4000", in: second)
        store.submit("3000", in: store.open(for: two))
        let storages = setup.displays.all.compactMap(\.storage)
        #expect(storages.count == 3 && storages[0] === storages[1] && storages[0] !== storages[2])

        #expect(store.pages[one]?.id == second.id, "a new page is shown")
        store.closePage(second)
        #expect(store.pages[one]?.id == first.id && setup.displays.all[1].calls.last == .close)
        #expect(store.newPage(in: one, showing: false)?.id.name == "t3")
        #expect(store.pages[one]?.id == first.id, "one in the background is not")

        while store.hasRoom(one) { store.newPage(in: one) }
        #expect(store.tabs[one]?.pages.count == BrowserStore.maxPages)
        #expect(store.newPage(in: one) == nil)
    }

    @Test("⌘W closes the page on show, with the last one the browser; ⌥⌘B keeps several pages")
    func closingPages() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleBrowser()
        model.newBrowserPage(in: one)
        #expect(model.browser.pages[one]?.wantsAddress == true)

        model.toggleBrowser()
        #expect(!model.isBrowserOnScreen && model.browser.tabs[one]?.pages.count == 2)
        #expect(model.frontTab == .session(one))
        model.toggleBrowser()
        #expect(model.isBrowserOnScreen && model.browser.pages[one]?.id.name == "t2")

        // Alone in front, it is put away behind its terminal.
        model.closePane(.browser(one))
        model.focus(.browser(one))
        model.toggleBrowser()
        #expect(model.frontTab == .session(one) && model.browser.tabs[one]?.pages.count == 2)

        model.focus(.browser(one))
        model.closeActiveSession()
        #expect(model.frontTab == .browser(one) && model.browser.tabs[one]?.pages.map(\.id.name) == ["t1"])
        model.closeActiveSession()
        #expect(model.browser.tabs.isEmpty && model.frontTab == .session(one))
    }

    @Test("a window a page opens becomes a page beside it and gives way to its opener; ⌘-click opens behind")
    func windows() async throws {
        let setup = try await setup()
        let store = setup.model.browser
        let one = setup.shells[0]
        let first = store.open(for: one)
        store.submit("3000", in: first)
        store.newPage(in: one, showing: false)
        let opener = try #require(setup.displays.last)

        let window = FakeBrowserDisplay()
        #expect(opener.onNewPage?(window) == true)
        #expect(store.tabs[one]?.pages.map(\.id.name) == ["t1", "t3", "t2"])
        let popup = try #require(store.pages[one])
        #expect(popup.id.name == "t3" && popup.display === window)
        window.send(.state(BrowserNavigationState(url: url("http://localhost:3000/giris"), title: "Giriş")))
        #expect(popup.title == "Giriş")
        window.onCloseRequest?()
        #expect(store.pages[one]?.id == first.id && window.calls == [.close])

        opener.onOpenInNewPage?(url("https://example.com/"))
        #expect(store.pages[one]?.id == first.id)
        #expect(store.tabs[one]?.pages[1].url == url("https://example.com/"))

        while store.hasRoom(one) { store.newPage(in: one, showing: false) }
        #expect(opener.onNewPage?(FakeBrowserDisplay()) == false, "no room: the page loads the address itself")
        opener.onOpenInNewPage?(url("http://localhost:3000/dolu"))
        #expect(opener.calls.last == .load(url("http://localhost:3000/dolu")))
    }

    // MARK: Palette and assistant

    @Test("the palette offers the browser and says whether it is shown")
    func paletteCommand() async throws {
        let setup = try await setup()
        let model = setup.model
        let titles = { CommandItemSource(app: model).items().map(\.title) }
        #expect(titles().contains(Strings.text("palette.command.showBrowser")))
        model.toggleBrowser()
        #expect(titles().contains(Strings.text("palette.command.hideBrowser")))
    }

    @Test("the assistant reads the page of the browser tab in front")
    func assistantContext() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleBrowser()
        model.browser.submit("3000", in: try #require(model.browser.pages[one]))
        let display = try #require(setup.displays.last)
        display.pageText = "Hoş geldin\nGiriş yap"
        display.send(.state(BrowserNavigationState(url: url("http://localhost:3000/"), title: "Uygulama")))
        model.focus(.browser(one))

        let source = try #require(model.assistantContextSource)
        #expect(source.kind == .browser && source.title == "Uygulama")
        let context = try #require(await model.readAssistantContext(source))
        #expect(context.kind == .browser)
        #expect(context.location == "http://localhost:3000/")
        #expect(context.text == "Hoş geldin\nGiriş yap")
    }
}
