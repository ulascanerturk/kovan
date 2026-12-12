import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

@Suite("kovan control commands", .timeLimit(.minutes(1)))
@MainActor
struct ControlTests {
    /// A directory that exists, so that `new` accepts it.
    private let home = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)

    private func profile(_ name: String, local: Bool = false) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: String(name.prefix(1)), colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/\(name)"),
            localServer: local ? LocalModelServer(kind: .ollama) : nil)
    }

    /// A model with one group, the caller's shell in front, and a second shell beside nothing.
    private struct Setup {
        let fixture: StoreFixture
        let group: GroupID
        let caller: SessionID
        var model: AppModel { fixture.model }
    }

    private func setUp() async throws -> Setup {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "proje")
        let caller = try await fixture.model.sessions.openShell(in: group, cwd: home)
        return Setup(fixture: fixture, group: group, caller: caller)
    }

    @Test("status describes the caller; purpose sets its own purpose and hands it back")
    func statusAndPurpose() async throws {
        let setup = try await setUp()
        setup.model.appVersion = "0.9.0"
        let status = await setup.model.perform(.status, from: setup.caller)
        guard case .done(let values) = status else {
            Issue.record("\(status)")
            return
        }
        #expect(values["session"] == .text(setup.caller.raw.uuidString))
        #expect(values["version"] == .text("0.9.0"))

        let other = try await setup.model.sessions.openShell(in: setup.group, cwd: home)
        _ = await setup.model.perform(.purpose(.test), from: setup.caller)
        #expect(setup.model.sessions.sessions[setup.caller]?.meta.purpose == .test)
        #expect(setup.model.sessions.sessions[setup.caller]?.meta.purposeSource == .manual)
        #expect(setup.model.sessions.sessions[other]?.meta.purpose == .shell, "only the caller")
        _ = await setup.model.perform(.purpose(nil), from: setup.caller)
        #expect(setup.model.sessions.sessions[setup.caller]?.meta.purposeSource == .automatic)

        let gone = await setup.model.perform(.status, from: SessionID())
        #expect(gone == .failed(.unavailable, message: "the session is no longer open"))
    }

    @Test("notify: clean, bounded text in the caller's name; nothing while the user looks at it")
    func notify() async throws {
        let setup = try await setUp()
        var posted: [SystemNotification] = []
        setup.model.onScriptNotification = { posted.append($0) }

        let looking = await setup.model.perform(.notify(title: nil, body: "bitti"), from: setup.caller)
        #expect(looking == .done(["shown": .flag(false)]))
        #expect(posted.isEmpty)

        setup.fixture.appActivity.isActive = false
        let body = "derleme\nbitti\u{1B}[31m " + String(repeating: "x", count: 300)
        let sent = await setup.model.perform(.notify(title: "CI\u{202E}", body: body), from: setup.caller)
        #expect(sent == .done(["shown": .flag(true)]))
        let notification = try #require(posted.first)
        #expect(notification.sessionID == setup.caller)
        #expect(notification.kind == .script)
        #expect(notification.title == "CI")
        #expect(notification.body.hasPrefix("derleme bitti[31m x"))
        #expect(notification.body.count == ControlText.bodyLimit)
        #expect(!notification.body.unicodeScalars.contains { $0.properties.generalCategory == .control })
    }

    @Test("new: a shell in the caller's group and directory; to the front only when the caller is in front")
    func newShell() async throws {
        let setup = try await setUp()
        let model = setup.model
        let front = await model.perform(.newTab(NewTabRequest(workingDirectory: home.path)), from: setup.caller)
        guard case .done(let values) = front, let text = values["session"]?.text, let uuid = UUID(uuidString: text)
        else {
            Issue.record("\(front)")
            return
        }
        let opened = SessionID(raw: uuid)
        #expect(model.sessions.sessions[opened]?.meta.groupID == setup.group)
        #expect(model.sessions.activeSessionID == opened)
        #expect(values["front"] == .flag(true))

        // The caller is no longer in front: the next tab stays behind.
        let behind = await model.perform(.newTab(NewTabRequest()), from: setup.caller)
        guard case .done(let more) = behind else {
            Issue.record("\(behind)")
            return
        }
        #expect(more["front"] == .flag(false))
        #expect(model.sessions.activeSessionID == opened)

        model.sessions.focus(setup.caller)
        _ = await model.perform(.newTab(NewTabRequest(background: true)), from: setup.caller)
        #expect(model.sessions.activeSessionID == setup.caller, "--background")

        let missing = await model.perform(
            .newTab(NewTabRequest(workingDirectory: "/no/such/kovan/dir")), from: setup.caller)
        #expect(missing == .failed(.noSuchDirectory, message: "no such directory: /no/such/kovan/dir"))
    }

    @Test("new --split: a pane beside the caller, focused when the caller was in front")
    func split() async throws {
        let setup = try await setUp()
        let model = setup.model
        let outcome = await model.perform(.newTab(NewTabRequest(split: .right)), from: setup.caller)
        guard case .done(let values) = outcome, let text = values["session"]?.text, let uuid = UUID(uuidString: text)
        else {
            Issue.record("\(outcome)")
            return
        }
        let opened = TabRef.session(SessionID(raw: uuid))
        #expect(values["split"] == .flag(true))
        let layout = try #require(model.paneLayouts[setup.group])
        #expect(layout.tabs.contains(.session(setup.caller)) && layout.tabs.contains(opened))
        #expect(layout.focused == opened)

        // In the background, beside the caller on screen, without taking the focus.
        model.sessions.focus(setup.caller)
        let quiet = await model.perform(.newTab(NewTabRequest(split: .down, background: true)), from: setup.caller)
        guard case .done(let more) = quiet else {
            Issue.record("\(quiet)")
            return
        }
        #expect(more["split"] == .flag(true))
        #expect(model.sessions.activeSessionID == setup.caller)
        #expect(model.paneLayouts[setup.group]?.root.count == 3)
    }

    @Test("profiles by folded name or identifier; models by identifier, short name or part of it")
    func profilesAndModels() async throws {
        let setup = try await setUp()
        let model = setup.model
        let company = profile("Şirket")
        let local = profile("Yerel", local: true)
        model.accounts.replaceAll([company, local, profile("İkiz"), profile("ikiz")])
        model.modelCatalog = ModelCatalog([
            .anthropic: [
                CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5"),
                CatalogModel(id: "claude-sonnet-5-5", display: "Claude Sonnet 5.5", short: "Sonnet 5.5"),
            ]
        ])
        if case .found(let found) = model.resolveProfile("sirket") {
            #expect(found.id == company.id)
        } else {
            Issue.record("sirket")
        }
        if case .found(let found) = model.resolveProfile(company.id.raw.uuidString) { #expect(found.id == company.id) }
        if case .refused(let outcome) = model.resolveProfile("ikiz") {
            #expect(outcome == .failed(.ambiguousProfile, message: "more than one profile is called ikiz"))
        } else {
            Issue.record("ikiz")
        }
        if case .refused(.failed(let code, _)) = model.resolveProfile("yok") { #expect(code == .noSuchProfile) }

        #expect(model.resolveModel("claude-sonnet-5-5", for: company)?.id == "claude-sonnet-5-5")
        #expect(model.resolveModel("opus 5.5", for: company)?.id == "claude-opus-5-5")
        #expect(model.resolveModel("sonnet", for: company)?.id == "claude-sonnet-5-5")
        #expect(model.resolveModel("gpt", for: company) == nil)
        #expect(model.resolveModel("qwen3-coder:30b", for: local)?.id == "qwen3-coder:30b")

        let agent = await model.perform(
            .newTab(NewTabRequest(profile: "şirket", model: "opus")), from: setup.caller)
        guard case .done = agent else {
            Issue.record("\(agent)")
            return
        }
        let opened = try #require(setup.model.sessions.activeSession)
        #expect(opened.meta.accountID == company.id)
        #expect(opened.meta.modelID == "claude-opus-5-5")
        let unknown = await model.perform(.newTab(NewTabRequest(profile: "Şirket", model: "gpt")), from: setup.caller)
        #expect(unknown == .failed(.noSuchModel, message: "no model gpt for Şirket"))
    }

    @Test("rate limits per session: five new tabs in 30 s, ten notifications a minute")
    func rateLimits() async throws {
        let setup = try await setUp()
        let model = setup.model
        for _ in 0..<5 {
            let outcome = await model.perform(.newTab(NewTabRequest(background: true)), from: setup.caller)
            guard case .done = outcome else {
                Issue.record("\(outcome)")
                return
            }
        }
        let sixth = await model.perform(.newTab(NewTabRequest(background: true)), from: setup.caller)
        guard case .failed(.rateLimited, _) = sixth else {
            Issue.record("\(sixth)")
            return
        }
        // Another session has its own allowance.
        let other = try #require(model.sessions.sessions.keys.first { $0 != setup.caller })
        let fromOther = await model.perform(.newTab(NewTabRequest(background: true)), from: other)
        guard case .done = fromOther else {
            Issue.record("\(fromOther)")
            return
        }
        setup.fixture.clock.advance(31)
        let later = await model.perform(.newTab(NewTabRequest(background: true)), from: setup.caller)
        guard case .done = later else {
            Issue.record("\(later)")
            return
        }

        for _ in 0..<10 { _ = await model.perform(.notify(title: nil, body: "x"), from: setup.caller) }
        let eleventh = await model.perform(.notify(title: nil, body: "x"), from: setup.caller)
        guard case .failed(.rateLimited, _) = eleventh else {
            Issue.record("\(eleventh)")
            return
        }
        // Status and purpose are not limited.
        for _ in 0..<20 { _ = await model.perform(.status, from: setup.caller) }
        guard case .done = await model.perform(.status, from: setup.caller) else {
            Issue.record("status")
            return
        }
    }

    @Test("untrusted text: control and format characters go, line breaks become spaces")
    func text() {
        #expect(ControlText.clean("a\tb\u{0007}c\u{200B}d\u{2028}e", limit: 50) == "a bcde")
        #expect(ControlText.clean(String(repeating: "ğ", count: 90), limit: 80).count == 80)
        #expect(ControlText.fold(" Şirket İşleri ") == "sirket isleri")
    }
}
