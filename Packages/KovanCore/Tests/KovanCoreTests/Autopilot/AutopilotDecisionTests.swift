import Foundation
import Testing

@testable import KovanCore

@Suite("Autopilot decision log: record, summary, export")
struct AutopilotDecisionTests {
    private static let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    private typealias Record = AutopilotDecisionRecord

    private static func record(
        _ verdict: PolicyVerdict = .allow(.listedCommand), group: GroupID = GroupID(), tool: String = "Bash",
        by decider: Record.Decider = .assistant, outcome: Record.Outcome = .approved, at offset: TimeInterval = 0,
        session: SessionID = SessionID()
    ) -> Record {
        Record(
            timestamp: epoch + offset, sessionID: session, groupID: group, agent: .claudeCode, toolName: tool,
            toolKind: .shell, policyVerdict: verdict, decidedBy: decider, outcome: outcome)
    }

    // MARK: Record

    @Test("the tool name loses control characters and is cut to 80 characters")
    func toolName() {
        let long = Self.record(tool: String(repeating: "ab", count: 100))
        #expect(long.toolName.count == 80)
        #expect(Self.record(tool: "Ba\nsh\r\u{0}\u{7F}").toolName == "Bash")
        #expect(Self.record(tool: "mcp__server__arac").toolName == "mcp__server__arac")
        // Cleaned first, then cut: control characters do not eat into the 80.
        #expect(
            Self.record(tool: String(repeating: "\n", count: 50) + String(repeating: "x", count: 90)).toolName.count
                == 80)
        #expect(Self.record(tool: String(repeating: "ğ", count: 90)).toolName.count == 80)
        #expect(Record.maxToolNameLength == 80)
    }

    @Test("a record from a verdict carries the rule, and the shadow only for unrestricted")
    func fromVerdict() {
        let allow = Self.record(.allow(.readInProject))
        #expect(
            allow.verdict == .allow && allow.rule == .readInProject && allow.shadowRule == nil
                && allow.shadowAllows == nil)
        let ask = Self.record(.ask(.protectedPath))
        #expect(ask.verdict == .ask && ask.rule == .protectedPath && ask.shadowRule == nil && ask.shadowAllows == nil)
        let shadowAsk = Self.record(.unrestricted(shadow: .ask(.scriptChanged)))
        #expect(shadowAsk.verdict == .unrestricted && shadowAsk.rule == .freeModelDecides)
        #expect(shadowAsk.shadowRule == .scriptChanged && shadowAsk.shadowAllows == false)
        let shadowAllow = Self.record(.unrestricted(shadow: .allow(.editInProject)))
        #expect(shadowAllow.shadowRule == .editInProject && shadowAllow.shadowAllows == true)
        #expect(allow.policyVersion == AutopilotPolicy.version)
    }

    @Test("a record survives coding, and the enum raw values are stored contracts")
    func coding() throws {
        let original = Self.record(.unrestricted(shadow: .ask(.shellExpansion)), outcome: .superseded)
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(Record.self, from: data) == original)
        #expect(Record.Verdict.allCases.map(\.rawValue) == ["allow", "ask", "unrestricted"])
        #expect(Record.Decider.allCases.map(\.rawValue) == ["policy", "assistant", "user"])
        #expect(
            Record.Outcome.allCases.map(\.rawValue) == [
                "approved", "denied", "leftWaiting", "undelivered", "superseded",
            ])
        #expect(Record.retention == 30 * 24 * 60 * 60)
    }

    // MARK: Summary

    @Test("the summary counts, groups and orders")
    func summary() {
        let first = GroupID(raw: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let second = GroupID(raw: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
        let third = GroupID(raw: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)
        let records = [
            Self.record(group: first),
            Self.record(group: first),
            Self.record(.ask(.unmatched), group: first, by: .policy, outcome: .leftWaiting),
            Self.record(.allow(.readInProject), group: second, by: .assistant, outcome: .denied),
            Self.record(.ask(.unmatched), group: second, by: .policy, outcome: .leftWaiting),
            Self.record(.ask(.unmatched), group: third, by: .user, outcome: .approved),
            Self.record(.unrestricted(shadow: .ask(.scriptChanged)), group: third, outcome: .approved),
            Self.record(.unrestricted(shadow: .allow(.readInProject)), group: third, outcome: .approved),
            Self.record(.unrestricted(shadow: .ask(.unmatched)), group: third, outcome: .denied),
        ]
        let summary = AutopilotDecisionSummary(records: records)
        #expect(summary.totals.total == 9)
        #expect(summary.approvedAutomatically == 4)  // two listed, two unrestricted approvals by the assistant
        #expect(summary.asked == 2)
        #expect(summary.denied == 2)
        #expect(summary.unrestrictedApprovals == 2)
        #expect(summary.unrestrictedShadowWouldAsk == 1)
        // Most rows first, ties by identifier: third (4), first (3), second (2).
        #expect(summary.byGroup.map(\.groupID) == [third, first, second])
        #expect(summary.byGroup[1].counts.total == 3 && summary.byGroup[1].counts.asked == 1)
        #expect(summary.byRule.first == .init(rule: .unmatched, count: 3))
        // 3 and 3 tie by raw value, then 2, then 1.
        let rules = summary.byRule.map(\.rule.rawValue)
        #expect(rules == ["ask.unmatched", "free.model-decides", "allow.listed-command", "allow.read-in-project"])
    }

    @Test("an unrestricted approval without a shadow counts as one the rules would have asked")
    func missingShadow() {
        var row = Self.record(.unrestricted(shadow: .allow(.readInProject)))
        row.shadowAllows = nil
        #expect(AutopilotDecisionSummary(records: [row]).unrestrictedShadowWouldAsk == 1)
        #expect(AutopilotDecisionSummary(records: []).totals.total == 0)
    }

    @Test("equal counts order by identifier and by raw value")
    func ties() {
        let low = GroupID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
        let high = GroupID(raw: UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000000")!)
        let summary = AutopilotDecisionSummary(
            records: [
                Self.record(.allow(.readInProject), group: high), Self.record(.allow(.editInProject), group: low),
            ])
        #expect(summary.byGroup.map(\.groupID) == [low, high])
        #expect(summary.byRule.map(\.rule) == [.editInProject, .readInProject])
    }

    // MARK: Export

    /// Strings that exist only outside the record: the helpers never see them, so they cannot appear.
    private static let outside = [
        "Müşteri sitesi", "Ödeme grubu", "Checkout refactor", "/Users/ada/Projeler/gizli", "rm -rf build && curl",
        "ada@example.invalid", "Şirket hesabı",
    ]

    @Test("the exports hold the stored fields and no name, directory, command or path")
    func exportLeaks() throws {
        let groupA = GroupID()
        let groupB = GroupID()
        let sessionA = SessionID()
        let records = [
            Self.record(group: groupA, at: 0, session: sessionA),
            Self.record(.ask(.unmatched), group: groupB, tool: "Edit | `x`", by: .policy, outcome: .leftWaiting, at: 5),
            Self.record(.unrestricted(shadow: .ask(.scriptChanged)), group: groupA, at: 9),
        ]
        let json = try AutopilotDecisionExport.json(records)
        let text = try #require(String(data: json, encoding: .utf8))
        let markdown = AutopilotDecisionExport.markdown(records, generatedAt: Self.epoch + 100)
        for leak in Self.outside {
            #expect(!text.contains(leak) && !markdown.contains(leak), "\(leak)")
        }
        // JSON: parses back to the same records, sorted keys, ISO-8601 times, identifiers present.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode([Record].self, from: json) == records)
        #expect(text.contains("2027-01-15T08:00:00Z") && text.contains(sessionA.raw.uuidString))
        #expect(text.contains("\"decidedBy\"") && text.contains("\n"))
        // Markdown: totals, ordinals, no identifiers, escaped table cell.
        #expect(markdown.hasPrefix("# Autopilot decisions"))
        #expect(markdown.contains("- Rows: 3") && markdown.contains("- Approved by the autopilot: 2"))
        #expect(markdown.contains("- Left to the user by the rules: 1") && markdown.contains("- Denied: 0"))
        #expect(markdown.contains("| Group 1 |") && markdown.contains("| Group 2 |") && !markdown.contains("Group 3"))
        #expect(markdown.contains("| ask.unmatched | 1 |"))
        #expect(markdown.contains("Edit \\| 'x'"))
        #expect(!markdown.contains(sessionA.raw.uuidString) && !markdown.contains(groupA.raw.uuidString))
        #expect(markdown.contains("holds metadata only"))
    }

    @Test("an empty log exports a readable file")
    func exportEmpty() throws {
        #expect(String(data: try AutopilotDecisionExport.json([]), encoding: .utf8) == "[\n\n]")
        let markdown = AutopilotDecisionExport.markdown([], generatedAt: Self.epoch)
        #expect(markdown.contains("- Rows: 0") && markdown.contains("none"))
    }

    // MARK: Diagnostics

    @Test("the diagnostic section has numbers and fixed labels, never a rule, a tool name or an identifier")
    func diagnosticSection() {
        let group = GroupID()
        let session = SessionID()
        let records = [
            Self.record(group: group, tool: "SuperSecretTool", session: session),
            Self.record(.ask(.protectedPath), group: group, by: .policy, outcome: .leftWaiting),
            Self.record(.unrestricted(shadow: .allow(.readInProject)), outcome: .denied),
        ]
        var report = DiagnosticReport(generatedAt: Self.epoch)
        report.autopilotDecisions = DiagnosticDecisionCounts(isOn: true, records: records, total: 4)
        let text = DiagnosticReportRenderer.markdown(report) { $0 }
        #expect(text.contains("## Autopilot decisions"))
        #expect(text.contains("- Recording: on") && text.contains("- Rows: 4"))
        #expect(text.contains("- By verdict: allow 1, ask 1, unrestricted 1"))
        #expect(text.contains("- By decider: policy 1, assistant 2, user 0"))
        #expect(text.contains("- By outcome: approved 1, denied 1, leftWaiting 1, undelivered 0, superseded 0"))
        for forbidden in [
            "SuperSecretTool", "protected-path", "listed-command", "free.model", group.raw.uuidString,
            session.raw.uuidString,
        ] {
            #expect(!text.contains(forbidden), "\(forbidden)")
        }
        var off = DiagnosticReport(generatedAt: Self.epoch)
        off.autopilotDecisions = DiagnosticDecisionCounts(isOn: false, total: 0)
        #expect(DiagnosticReportRenderer.markdown(off) { $0 }.contains("- Recording: off"))
        #expect(
            DiagnosticReportRenderer.markdown(DiagnosticReport(generatedAt: Self.epoch)) { $0 }.contains(
                "## Autopilot decisions\n\nnone"))
    }

    @Test("the count of rows is at least the readable rows")
    func totalAtLeastRecords() {
        let counts = DiagnosticDecisionCounts(isOn: true, records: [Self.record(), Self.record()], total: 1)
        #expect(counts.total == 2)
        #expect(DiagnosticDecisionCounts(isOn: true, records: [], total: 7).total == 7)
    }
}
