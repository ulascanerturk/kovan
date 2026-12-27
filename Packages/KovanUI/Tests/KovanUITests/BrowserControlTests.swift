import AppKit
import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// `kovan browser` as the app carries it out (design §11.5, ADR-0029), over a fake surface.
@Suite("Browser control", .timeLimit(.minutes(1)))
@MainActor
struct BrowserControlTests {
    private let home = FileManager.default.temporaryDirectory

    private struct Setup {
        let fixture: StoreFixture
        let shells: [SessionID]
        let displays: Displays
        var model: AppModel { fixture.model }
    }

    @MainActor
    private final class Displays {
        var all: [FakeBrowserDisplay] = []
        var opened: [URL] = []
        /// What every new surface answers to the script's actions.
        var replies: [String: String] = [:]
    }

    private func setup() async throws -> Setup {
        let fixture = StoreFixture()
        let displays = Displays()
        fixture.model.browser.makeDisplay = { _ in
            let display = FakeBrowserDisplay()
            display.scriptReplies = displays.replies
            displays.all.append(display)
            return display
        }
        fixture.model.browser.openExternally = { displays.opened.append($0) }
        fixture.model.browser.drivenPeriod = .milliseconds(40)
        let group = fixture.model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<2 { ids.append(try await fixture.model.sessions.openShell(in: group, cwd: home)) }
        fixture.model.sessions.focus(ids[0])
        return Setup(fixture: fixture, shells: ids, displays: displays)
    }

    private func address(_ text: String) -> URL {
        URL(string: text) ?? URL(fileURLWithPath: "/")
    }

    /// Opens a page for a session and lets the fake surface report it loaded.
    private func open(
        _ setup: Setup, _ session: SessionID, title: String = "Uygulama", options: BrowserOptions = BrowserOptions(),
        newTab: Bool = false
    ) async -> ControlOutcome {
        let model = setup.model
        let before = setup.displays.all.count
        let loading = Task { @MainActor in
            _ = await eventually {
                setup.displays.all.count > before || model.browser.agentPage(of: session)?.isLoading == true
            }
            setup.displays.all.last?.send(.committed)
            setup.displays.all.last?.send(
                .state(BrowserNavigationState(url: address("http://localhost:3000/"), title: title, progress: 1)))
        }
        let outcome = await model.perform(.browser(.open(address: "3000", newTab: newTab), options), from: session)
        await loading.value
        return outcome
    }

    private func values(_ outcome: ControlOutcome) -> [String: ControlValue] {
        if case .done(let values) = outcome { return values }
        return [:]
    }

    private func code(_ outcome: ControlOutcome) -> ControlError? {
        if case .failed(let code, _) = outcome { return code }
        return nil
    }

    // MARK: open, close

    @Test("open shows the caller's browser beside its terminal, loads the page and answers when it is there")
    func opens() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        // Long enough to be seen after the answer, short enough to see it end.
        model.browser.drivenPeriod = .milliseconds(500)

        let outcome = await open(setup, one)
        #expect(
            values(outcome) == [
                "action": .text("open"), "url": .text("http://localhost:3000/"), "title": .text("Uygulama"),
                "loaded": .flag(true),
            ])
        #expect(setup.displays.all.first?.calls.first == .load(address("http://localhost:3000")))
        #expect(model.isBrowserVisible(one))
        #expect(model.frontTab == .session(one), "the keyboard stays in the terminal")
        #expect(model.browser.pages[one]?.isDriven == true, "the pane says an agent drives it")
        #expect(await eventually { model.browser.pages[one]?.isDriven == false })
    }

    @Test("open takes addresses of this Mac only; without one and without a port there is nothing to open")
    func openRefusals() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]

        #expect(code(await model.perform(.browser(.open(address: "https://example.com")), from: one)) == .badRequest)
        #expect(code(await model.perform(.browser(.open(address: "file:///etc/hosts")), from: one)) == .badRequest)
        #expect(model.browser.pages.isEmpty && setup.displays.all.isEmpty)
        #expect(code(await model.perform(.browser(.open(address: nil)), from: one)) == .noBrowser)

        // Nobody listens: the caller is told to try again.
        let failing = Task { @MainActor in
            _ = await eventually { model.browser.pages[one]?.display != nil }
            setup.displays.all.last?.send(.failed(.unreachable(address("http://localhost:9/"))))
        }
        let outcome = await model.perform(.browser(.open(address: "9")), from: one)
        await failing.value
        #expect(code(outcome) == .unavailable)
    }

    @Test("every action works on the caller's own tab; another session has no browser to read")
    func ownTabOnly() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        setup.displays.replies["snapshot"] =
            #"{"ok":true,"snapshot":"- text \"x\"","url":"u","title":"t","truncated":false}"#
        _ = await open(setup, one)

        #expect(code(await model.perform(.browser(.snapshot()), from: two)) == .noBrowser)
        #expect(code(await model.perform(.browser(.click(ref: "e1")), from: two)) == .noBrowser)
        #expect(code(await model.perform(.browser(.wait(.loaded, timeout: 0.1)), from: two)) == .noBrowser)
        #expect(
            values(await model.perform(.browser(.close()), from: two)) == [
                "action": .text("close"), "closed": .flag(false),
            ])
        #expect(model.browser.pages[one] != nil, "the other session's tab is untouched")

        #expect(values(await model.perform(.browser(.close()), from: one))["closed"] == .flag(true))
        #expect(model.browser.pages.isEmpty)
        #expect(code(await model.perform(.browser(.snapshot()), from: one)) == .noBrowser)
    }

    @Test("the agent works on pages of this Mac only: on a site the user went to, every action is refused")
    func externalPage() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        setup.displays.replies = [
            "snapshot": #"{"ok":true,"snapshot":"- text \"gizli\"","url":"u","title":"t","truncated":false}"#,
            "click": #"{"ok":true}"#, "fill": #"{"ok":true}"#, "probe": #"{"ok":true,"met":true}"#,
        ]
        // The user opens a site in the pane; the agent did not.
        model.sessions.handle(.hyperlink(address("https://example.com/hesap")), for: one)
        let display = try #require(setup.displays.all.last)
        display.send(.committed)
        display.send(.state(BrowserNavigationState(url: address("https://example.com/hesap"), title: "Hesap")))

        for action: BrowserAction in [
            .snapshot(), .click(ref: "e1"), .fill(ref: "e1", text: "x", submit: false), .wait(.loaded, timeout: 0.2),
            .wait(.text("gizli"), timeout: 0.2), .open(address: nil),
        ] {
            #expect(code(await model.perform(.browser(action), from: one)) == .unavailable, "\(action.name)")
        }
        #expect(!display.calls.contains { if case .run = $0 { true } else { false } }, "the script never ran")
        #expect(code(await model.perform(.browser(.open(address: "https://example.com")), from: one)) == .badRequest)

        // Opening a local page brings the agent back — in a page of its own: the user's site stays.
        let outcome = await open(setup, one)
        #expect(
            model.browser.tabs[one]?.pages.map(\.url) == [
                address("https://example.com/hesap"), address("http://localhost:3000/"),
            ])
        #expect(values(outcome)["url"] == .text("http://localhost:3000/"))
        #expect(values(await model.perform(.browser(.snapshot()), from: one))["snapshot"] == .text("- text \"gizli\""))
    }

    // MARK: snapshot, click, fill

    @Test("snapshot answers the page tree; click and fill pass their texts as values and map what the page refuses")
    func actions() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        setup.displays.replies = [
            "snapshot":
                #"{"ok":true,"snapshot":"- button \"Kaydet\" [ref=e1]","url":"http://localhost:3000/","title":"Ayarlar","truncated":false}"#,
            "click": #"{"ok":true}"#,
            "fill": #"{"ok":false,"code":"noSuchElement","message":"no element e9; take a new snapshot"}"#,
        ]
        _ = await open(setup, one)
        let display = try #require(setup.displays.all.last)

        #expect(
            values(await model.perform(.browser(.snapshot()), from: one)) == [
                "action": .text("snapshot"), "snapshot": .text("- button \"Kaydet\" [ref=e1]"),
                "url": .text("http://localhost:3000/"), "title": .text("Ayarlar"), "truncated": .flag(false),
            ])
        #expect(
            values(await model.perform(.browser(.click(ref: "e1")), from: one))
                == ["action": .text("click"), "ref": .text("e1")])
        #expect(display.calls.contains(.run("click", ["ref": "e1"])))

        let text = "\"); alert(1); (\""
        let refused = await model.perform(.browser(.fill(ref: "e9", text: text, submit: true)), from: one)
        #expect(code(refused) == .noSuchElement)
        #expect(
            display.calls.contains(.run("fill", ["ref": "e9", "text": text, "submit": "1"])), "the text is an argument")

        // A page that cannot run the script, and a failed page.
        display.scriptReplies = [:]
        #expect(code(await model.perform(.browser(.snapshot()), from: one)) == .unavailable)
        display.send(.failed(.unreachable(address("http://localhost:3000/"))))
        #expect(code(await model.perform(.browser(.click(ref: "e1")), from: one)) == .noBrowser)
    }

    @Test("a snapshot longer than the answer holds is cut at a line and says so")
    func boundedSnapshot() {
        let line = "- text \"" + String(repeating: "ş", count: 90) + "\""
        let long = Array(repeating: line, count: 2000).joined(separator: "\n")
        let bounded = BrowserStore.bounded(long)
        #expect(bounded.wasCut && bounded.text.utf8.count <= BrowserStore.maxSnapshotBytes)
        #expect(bounded.text.hasSuffix(line), "cut between lines")
        #expect(BrowserStore.bounded("- text \"kısa\"") == (text: "- text \"kısa\"", wasCut: false))
    }

    // MARK: wait

    @Test("wait answers as soon as the condition holds and gives up with timeout when it does not")
    func waits() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        setup.displays.replies["probe"] = #"{"ok":true,"met":false}"#
        _ = await open(setup, one)
        let display = try #require(setup.displays.all.last)

        let outcome = await model.perform(.browser(.wait(.text("Hoş geldin"), timeout: 0.3)), from: one)
        #expect(code(outcome) == .timeout)
        #expect(display.calls.contains(.run("probe", ["kind": "text", "value": "Hoş geldin"])))

        let arriving = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            display.scriptReplies["probe"] = #"{"ok":true,"met":true}"#
        }
        let met = await model.perform(.browser(.wait(.url("/panel"), timeout: 5)), from: one)
        await arriving.value
        #expect(values(met) == ["action": .text("wait"), "met": .flag(true)])
        #expect(display.calls.contains(.run("probe", ["kind": "url", "value": "/panel"])))
    }

    // MARK: Limits

    @Test("opening is limited apart from the other actions")
    func rateLimits() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        #expect(ControlRateLimiter.limit(for: .browser(.open(address: nil))) == .init(count: 10, window: 30))
        #expect(ControlRateLimiter.limit(for: .browser(.snapshot())) == .init(count: 240, window: 60))
        #expect(
            ControlRateLimiter.key(for: .browser(.open(address: nil)))
                != ControlRateLimiter.key(for: .browser(.close())))

        for _ in 0..<10 { _ = await model.perform(.browser(.open(address: "https://example.com")), from: one) }
        #expect(code(await model.perform(.browser(.open(address: "https://example.com")), from: one)) == .rateLimited)
        #expect(code(await model.perform(.browser(.snapshot()), from: one)) == .noBrowser, "other actions still pass")
    }

    // MARK: ADR-0039

    private static let tree =
        #"{"ok":true,"snapshot":"- text \"x\"","url":"http://localhost:3000/","title":"T","truncated":false}"#
    private static let quiet = #"{"ok":true,"met":true,"changes":3,"errors":0}"#

    @Test("an action can answer with the page as it is afterwards, once the page has come to rest")
    func snapshotAfterwards() async throws {
        let setup = try await setup()
        let one = setup.shells[0]
        setup.displays.replies = ["snapshot": Self.tree, "click": #"{"ok":true}"#, "pulse": Self.quiet]
        let options = BrowserOptions(snapshot: true)
        #expect(values(await open(setup, one, options: options))["snapshot"] == .text("- text \"x\""))

        let display = try #require(setup.displays.all.last)
        // The click changes the page for a while.
        var changes = 3
        display.onRun = { action in
            guard action == "pulse", changes < 6 else { return }
            changes += 1
            display.scriptReplies["pulse"] = #"{"ok":true,"met":true,"changes":\#(changes),"errors":2}"#
        }
        let outcome = values(await setup.model.perform(.browser(.click(ref: "e1"), options), from: one))
        #expect(outcome["snapshot"] == .text("- text \"x\"") && outcome["ref"] == .text("e1"))
        #expect(outcome["errors"] == .text("2 (kovan browser console)"), "new errors are told once")
        #expect(changes == 6, "it was read after the last change")
        let again = values(await setup.model.perform(.browser(.click(ref: "e1")), from: one))
        #expect(again == ["action": .text("click"), "ref": .text("e1")])
    }

    @Test("the agent keeps its page while the user looks at another one, and is told nothing about outside sites")
    func agentsPage() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        setup.displays.replies = ["snapshot": Self.tree, "click": #"{"ok":true}"#]
        _ = await open(setup, one)
        let agents = try #require(setup.displays.all.last)
        model.sessions.handle(.hyperlink(address("https://example.com/hesap?token=1")), for: one)
        setup.displays.all.last?.send(
            .state(BrowserNavigationState(url: address("https://example.com/hesap?token=1"), title: "Gizli")))
        #expect(model.browser.pages[one]?.id.name == "t2")

        #expect(code(await model.perform(.browser(.click(ref: "e1")), from: one)) == nil)
        #expect(agents.calls.contains(.run("click", ["ref": "e1"])))
        #expect(model.browser.pages[one]?.id.name == "t2", "the user's view is left alone")
        #expect(
            values(await model.perform(.browser(.tabs), from: one))["tabs"]
                == .text(
                    "t1 http://localhost:3000/ — Uygulama [current]\nt2 (a site outside this computer) [shown]"))

        #expect(code(await model.perform(.browser(.selectTab("t2")), from: one)) == .unavailable)
        #expect(code(await model.perform(.browser(.close(tab: "t2")), from: one)) == .unavailable)
        #expect(code(await model.perform(.browser(.selectTab("t9")), from: one)) == .noSuchTab)
        #expect(code(await model.perform(.browser(.selectTab("t1")), from: one)) == nil)
        #expect(model.browser.pages[one]?.id.name == "t1", "choosing a tab shows it")

        _ = await open(setup, one, newTab: true)
        #expect(model.browser.agentPage(of: one)?.id.name == "t3")
        #expect(values(await model.perform(.browser(.close()), from: one))["closed"] == .flag(true))
        #expect(model.browser.tabs[one]?.pages.map(\.id.name) == ["t1", "t2"])
    }

    @Test("a tab the agent's click opens becomes its own; what the page asked is reported, not waited for")
    func windowsAndDialogs() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        setup.displays.replies = ["click": #"{"ok":true}"#]
        _ = await open(setup, one)
        let display = try #require(setup.displays.all.last)
        display.dialogs = ["confirm \"Silinsin mi?\" — dismissed"]
        display.onRun = { action in
            guard action == "click" else { return }
            let window = FakeBrowserDisplay()
            _ = display.onNewPage?(window)
            window.send(.state(BrowserNavigationState(url: self.address("http://localhost:3000/yeni"), title: "Yeni")))
        }
        let outcome = values(await model.perform(.browser(.click(ref: "e1")), from: one))
        #expect(outcome["opened"] == .text("t2") && model.browser.agentPage(of: one)?.id.name == "t2")
        #expect(outcome["dialog"] == .text("confirm \"Silinsin mi?\" — dismissed"))
        #expect(display.drives == [false])

        _ = await model.perform(.browser(.selectTab("t1")), from: one)
        display.onRun = nil
        _ = await model.perform(.browser(.click(ref: "e1"), BrowserOptions(acceptsDialogs: true)), from: one)
        #expect(display.drives == [false, true])
        // A window the page opens by itself later is not the agent's.
        #expect(display.onNewPage?(FakeBrowserDisplay()) == true)
        #expect(model.browser.agentPage(of: one)?.id.name == "t1")
    }

    @Test("press, console, screenshot, reload and back work on the agent's page")
    func otherActions() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        setup.displays.replies = [
            "press": #"{"ok":true}"#, "console": #"{"ok":true,"lines":"[error] x","errors":1}"#,
        ]
        _ = await open(setup, one)
        let display = try #require(setup.displays.all.last)
        let key = try #require(BrowserKey("Control+k"))
        #expect(
            values(await model.perform(.browser(.press(key: key, ref: nil)), from: one))
                == ["action": .text("press"), "key": .text("Control+k")])
        #expect(display.calls.contains(.run("press", ["key": "k", "modifiers": "Control", "ref": ""])))
        #expect(values(await model.perform(.browser(.console), from: one))["console"] == .text("[error] x"))

        #expect(code(await model.perform(.browser(.screenshot), from: one)) == .unavailable)
        display.picture = BrowserPicture(jpeg: Data([1, 2, 3]), width: 640, height: 480)
        #expect(
            values(await model.perform(.browser(.screenshot), from: one)) == [
                "action": .text("screenshot"), "image": .text("AQID"), "width": .text("640"), "height": .text("480"),
            ])

        #expect(code(await model.perform(.browser(.back), from: one)) == .unavailable, "nothing to go back to")
        #expect(values(await model.perform(.browser(.reload), from: one))["loaded"] == .flag(true))
        #expect(display.calls.contains(.reload))
    }
}
