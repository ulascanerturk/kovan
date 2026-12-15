import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// `DiagnosticsServicing` over memory: fixed answers, and a scrubber that marks what it saw.
struct FakeDiagnosticsServices: DiagnosticsServicing {
    func versions() -> [DiagnosticReport.Entry] { [.init("Kovan", "9.9.9 (1)")] }
    func tools() async -> [DiagnosticReport.Entry] { [.init("git", "git version 2.0")] }
    func bridge() -> [DiagnosticReport.Entry] { [.init("events accepted", "7")] }
    func performance() -> [DiagnosticReport.Entry] { [.init("memory footprint", "120 MB")] }
    func settings() -> [DiagnosticReport.Entry] { [.init("beta updates", "off")] }

    func log(limit: Int) async -> [DiagnosticReport.LogLine] {
        [
            .init(
                time: Date(timeIntervalSince1970: 1_800_000_000), level: "error", category: "bridge",
                message: "could not read /Users/ada/Library/kovan.sock (limit \(limit))")
        ]
    }

    func hookState(of profile: AccountProfile) -> String { profile.agent == .codex ? "not installed" : "installed" }
    func cliVersion(of profile: AccountProfile) async -> String { profile.agent == .codex ? "not found" : "2.1.347" }

    func scrub(_ text: String) -> String {
        text.replacingOccurrences(of: "/Users/ada", with: "~")
    }
}

@Suite("Diagnostic bundle", .timeLimit(.minutes(1)))
@MainActor
struct DiagnosticsTests {
    private static let privateName = "Gizli Müşteri"
    private static let privateDirectory = URL(fileURLWithPath: "/Users/ada/Projeler/cok-gizli-proje")
    private static let privatePrompt = "müşteri sözleşmesini yeniden yaz"

    /// A window with two accounts, two groups and three sessions, one of them an agent that did things.
    private func populated() async throws -> StoreFixture {
        let fixture = StoreFixture()
        var work = makeTestProfile(Self.privateName)
        work.deviceTools = [.mobile]
        var other = makeTestProfile("İkinci Hesap", agent: .codex)
        other.offersKovanTools = false
        fixture.model.accounts.save(work)
        fixture.model.accounts.save(other)
        let first = fixture.model.newGroup(named: "gizli grup adı")
        let second = fixture.model.newGroup(named: "öteki")
        _ = try await fixture.model.sessions.openShell(in: first, cwd: Self.privateDirectory)
        _ = try await fixture.model.sessions.openShell(in: second, cwd: Self.privateDirectory)
        let agent = try await fixture.model.sessions.openAgent(
            profile: work, model: nil, in: first, cwd: Self.privateDirectory)
        let input = ToolInputSummary(commandPrefix: "cat sozlesme.txt", writtenPaths: [Self.privateDirectory.path])
        fixture.model.sessions.apply(.promptSubmitted(text: Self.privatePrompt), from: .claudeCode, to: agent)
        fixture.model.sessions.apply(.toolWillRun(name: "Bash", input: input), from: .claudeCode, to: agent)
        fixture.model.sessions.apply(.toolDidRun(name: "Bash", ok: true), from: .claudeCode, to: agent)
        fixture.model.sessions.apply(.turnCompleted, from: .claudeCode, to: agent)
        return fixture
    }

    @Test("the events a session takes are kept by kind and tool, numbered by session")
    func eventsAreRecorded() async throws {
        let fixture = try await populated()
        let events = fixture.model.diagnostics.events.events
        #expect(events.map(\.kind) == ["promptSubmitted", "toolWillRun", "toolDidRun", "turnCompleted"])
        #expect(events.map(\.tool) == [nil, "Bash", "Bash", nil])
        #expect(events[2].isOK == true)
        #expect(Set(events.map(\.session)) == [1], "one session, one number")
        #expect(events.allSatisfy { $0.agent == .claudeCode })
    }

    @Test("a bundle says how much there is of everything — and names nothing")
    func report() async throws {
        let fixture = try await populated()
        fixture.model.diagnostics.services = FakeDiagnosticsServices()
        fixture.clock.advance(90)
        let report = await fixture.model.diagnosticReport()

        func value(_ label: String) -> String? { report.application.first { $0.label == label }?.value }
        #expect(value("uptime") == "90 s")
        #expect(value("groups") == "2" && value("sessions") == "3")
        #expect(value("sessions by agent") == "claude-code 1, shell 2")
        #expect(value("browser tabs") == "0" && value("device tabs") == "0")
        #expect(report.accounts.map(\.number) == [1, 2])
        #expect(report.accounts.map(\.agent) == [.claudeCode, .codex])
        #expect(report.accounts.map(\.hooks) == ["installed", "not installed"])
        #expect(report.accounts.map(\.cliVersion) == ["2.1.347", "not found"])
        #expect(report.accounts.map(\.offersKovanTools) == [true, false])
        #expect(report.accounts[0].deviceTools == ["mobile"] && report.accounts[1].deviceTools.isEmpty)
        #expect(report.versions == [.init("Kovan", "9.9.9 (1)")])
        #expect(report.settings.contains(.init("pull requests in the sidebar", "off")))
        #expect(report.settings.last == .init("simulator pane (experimental)", "off"))
        #expect(report.events.count == 4 && report.log.count == 1)
    }

    @Test("the text of a bundle holds no account name, group name, directory, prompt or tool input")
    func textIsClean() async throws {
        let fixture = try await populated()
        fixture.model.diagnostics.services = FakeDiagnosticsServices()
        let text = await fixture.model.diagnosticText()
        for secret in [
            Self.privateName, "İkinci Hesap", "gizli grup", "öteki", "cok-gizli-proje", "Projeler", "/Users/ada",
            Self.privatePrompt, "sozlesme", "cat ",
        ] {
            #expect(!text.contains(secret), "\(secret) reached the bundle")
        }
        #expect(text.contains("- account 1: claude-code · cloud · hooks installed · CLI 2.1.347 · kovan tools on"))
        #expect(text.contains("· session 1 · claude-code · toolDidRun · Bash · ok"))
        #expect(text.contains("could not read ~/"), "the log line went through the scrubber")
        #expect(text.contains("(limit 200)"))
    }

    @Test("without the app's services a bundle still holds what the model knows")
    func withoutServices() async throws {
        let fixture = try await populated()
        let report = await fixture.model.diagnosticReport()
        #expect(report.versions.isEmpty && report.log.isEmpty)
        #expect(report.accounts.map(\.hooks) == ["unknown", "unknown"])
        #expect(report.events.count == 4 && !report.application.isEmpty)
        let text = await fixture.model.diagnosticText()
        #expect(text.contains("## Versions\n\nnone") && !text.contains(Self.privateName))
    }

    @Test("the palette offers the bundle, and asking for it opens the window")
    func entryPoints() {
        let fixture = StoreFixture()
        var opened = 0
        fixture.model.diagnostics.onOpen = { opened += 1 }
        let items = CommandItemSource(app: fixture.model).items()
        #expect(items.contains { $0.action == .command(.createDiagnostics) })
        fixture.model.openDiagnostics()
        #expect(opened == 1)
    }
}
