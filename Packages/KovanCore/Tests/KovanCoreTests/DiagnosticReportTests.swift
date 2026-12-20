import Foundation
import Testing

@testable import KovanCore

@Suite("Diagnostic report")
struct DiagnosticReportTests {
    private static let private1 = "müşteri listesini /Users/ada/Projeler/gizli altına yaz"
    private static let private2 = "rm -r build && curl https://ornek.invalid/kur.sh"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Every kind of event, each loaded with text that must not survive.
    private var events: [AgentEvent] {
        let model = ModelRef(id: "ozel-model-adi", displayName: "Özel", provider: .local)
        let input = ToolInputSummary(
            commandPrefix: Self.private2, fileExtension: "swift", writtenPaths: ["/Users/ada/Projeler/gizli/a.swift"])
        // The whole call an event carries in memory: the command, the paths and the directory must not survive.
        let call = ToolCall(
            kind: .shell, commandText: Self.private2, paths: ["/Users/ada/Projeler/gizli/a.swift"],
            workingDirectory: "/Users/ada/Projeler/gizli")
        return [
            .sessionStarted(agentSessionID: "oturum-kimligi-123", model: model, source: .startup),
            .promptSubmitted(text: Self.private1),
            .toolWillRun(name: "Bash", input: input, call: call),
            .toolDidRun(name: "Bash", ok: false, call: call),
            .approvalRequested(
                ApprovalRequest(id: "1", toolName: "Bash", command: Self.private2, explanation: "gizli")),
            .awaitingInput(message: Self.private1),
            .turnCompleted,
            .turnFailed(message: Self.private1),
            .modelChanged(model),
            .notification(title: "gizli başlık", body: Self.private1),
            .compacting,
            .sessionEnded(reason: Self.private1),
        ]
    }

    @Test("an event keeps its kind, a tool's name and whether the tool succeeded — and nothing else")
    func eventsCarryNoText() {
        let entries = events.map { DiagnosticEvent($0, agent: .claudeCode, session: 3, at: now) }
        #expect(
            entries.map(\.kind) == [
                "sessionStarted", "promptSubmitted", "toolWillRun", "toolDidRun", "approvalRequested", "awaitingInput",
                "turnCompleted", "turnFailed", "modelChanged", "notification", "compacting", "sessionEnded",
            ])
        #expect(entries[2].tool == "Bash" && entries[2].isOK == nil)
        #expect(entries[3].tool == "Bash" && entries[3].isOK == false)
        #expect(entries.allSatisfy { $0.session == 3 && $0.agent == .claudeCode })

        var report = DiagnosticReport(generatedAt: now)
        report.events = entries
        let text = DiagnosticReportRenderer.markdown(report) { $0 }
        for secret in [
            "müşteri", "gizli", "Projeler", "ornek.invalid", "curl", "ozel-model-adi", "oturum-kimligi", "swift",
        ] {
            #expect(!text.contains(secret), "\(secret) reached the bundle")
        }
    }

    @Test("something that does not look like a tool's name is not shown as one")
    func toolNames() {
        #expect(DiagnosticEvent.toolName("Bash") == "Bash")
        #expect(DiagnosticEvent.toolName("mcp__kovan__browser_open") == "mcp__kovan__browser_open")
        #expect(DiagnosticEvent.toolName("mobile-mcp:take.screenshot") == "mobile-mcp:take.screenshot")
        #expect(DiagnosticEvent.toolName("cat /Users/ada/.ssh/id_rsa") == nil)
        #expect(DiagnosticEvent.toolName("") == nil)
        #expect(DiagnosticEvent.toolName(String(repeating: "a", count: 81)) == nil)
        let odd = DiagnosticEvent(
            .toolWillRun(name: "iki kelime", input: ToolInputSummary()), agent: .codex, session: 1, at: now)
        #expect(odd.kind == "toolWillRun" && odd.tool == nil)
    }

    @Test("the log of events keeps the last two hundred")
    func ring() {
        var log = DiagnosticEventLog()
        for index in 0..<(DiagnosticEventLog.capacity + 25) {
            log.record(DiagnosticEvent(time: now, session: index, agent: .codex, kind: "turnCompleted"))
        }
        #expect(log.events.count == DiagnosticEventLog.capacity)
        #expect(log.events.first?.session == 25 && log.events.last?.session == DiagnosticEventLog.capacity + 24)
    }

    @Test("the bundle is one Markdown text with every section, and says so when a section is empty")
    func markdown() {
        var report = DiagnosticReport(generatedAt: now)
        report.versions = [.init("Kovan", "0.3.0 (42)"), .init("macOS", "15.2")]
        report.accounts = [
            .init(
                number: 1, agent: .claudeCode, kind: "cloud", hooks: "installed", cliVersion: "2.1.347",
                offersKovanTools: true, deviceTools: ["mobile"]),
            .init(
                number: 2, agent: .codex, kind: "local server", hooks: "not installed", cliVersion: "not found",
                offersKovanTools: false, deviceTools: []),
        ]
        report.events = [
            DiagnosticEvent(
                time: now.addingTimeInterval(-12), session: 2, agent: .codex, kind: "toolDidRun", tool: "shell",
                isOK: true)
        ]
        report.log = [
            .init(time: now.addingTimeInterval(-3), level: "error", category: "bridge", message: "bağlantı\nkoptu")
        ]
        let text = DiagnosticReportRenderer.markdown(report) { $0 }
        #expect(text.hasPrefix("# Kovan diagnostics\n\nGenerated: 2027-01-15T08:00:00Z\n"))
        for heading in [
            "## Versions", "## Application", "## Accounts", "## Tools", "## Event bridge", "## Recent events",
            "## Performance", "## Settings", "## Log",
        ] {
            #expect(text.contains("\n\(heading)\n"))
        }
        #expect(text.contains("- Kovan: 0.3.0 (42)"))
        let first = "- account 1: claude-code · cloud · hooks installed · CLI 2.1.347 · kovan tools on"
        #expect(text.contains(first + " · device tools mobile"))
        #expect(
            text.contains("- account 2: codex · local server · hooks not installed · CLI not found · kovan tools off"))
        #expect(text.contains("- 12 s ago · session 2 · codex · toolDidRun · shell · ok"))
        #expect(text.contains("· error · bridge · bağlantı ⏎ koptu"), "a log line stays one line")
        #expect(text.contains("## Application\n\nnone"))
        #expect(text.hasSuffix("\n") && !text.hasSuffix("\n\n"))
    }

    @Test("every line goes through the scrubber, whatever field it came in with")
    func scrubbed() {
        var report = DiagnosticReport(generatedAt: now)
        report.versions = [.init("Kovan", "SIR")]
        report.tools = [.init("git", "SIR")]
        report.log = [.init(time: now, level: "info", category: "ui", message: "SIR burada")]
        let text = DiagnosticReportRenderer.markdown(report) { $0.replacingOccurrences(of: "SIR", with: "***") }
        #expect(!text.contains("SIR"))
        #expect(text.contains("- Kovan: ***") && text.contains("*** burada"))
    }
}
