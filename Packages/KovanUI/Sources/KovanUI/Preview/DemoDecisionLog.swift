import Foundation
import KovanCore

/// The decision log of the demo window: rows held in memory, so that a capture of the screen never depends on a
/// database. Nothing is written anywhere.
actor DemoDecisionLog: AutopilotDecisionLog {
    private var rows: [AutopilotDecisionRecord]

    /// A few dozen varied rows over `groups`, and some of a group that no longer exists.
    init(groups: [GroupID], now: Date) {
        let deleted = GroupID(raw: UUID())
        let tools: [(String, ToolKind)] = [
            ("Bash", .shell), ("Edit", .edit), ("Read", .read), ("WebFetch", .network), ("mcp__browser__click", .mcp),
        ]
        var rows: [AutopilotDecisionRecord] = []
        for index in 0..<36 {
            let group = index % 9 == 8 ? deleted : groups[index % max(groups.count, 1)]
            let tool = tools[index % tools.count]
            let when = now.addingTimeInterval(-Double(index) * 5400)
            let session = SessionID(raw: UUID())
            let verdict: PolicyVerdict
            var decidedBy = AutopilotDecisionRecord.Decider.assistant
            var outcome = AutopilotDecisionRecord.Outcome.approved
            switch (tool.1, index % 4) {
            case (.read, _): verdict = .allow(.readInProject)
            case (.edit, 0): verdict = .allow(.editInProject)
            case (.shell, 1): verdict = .allow(.listedCommand)
            case (.network, _):
                verdict = .ask(.networkTool)
                (decidedBy, outcome) = (.policy, .leftWaiting)
            case (.mcp, _):
                verdict = .ask(.mcpTool)
                (decidedBy, outcome) = (.policy, .leftWaiting)
            case (_, 2):
                verdict = .unrestricted(shadow: index % 3 == 0 ? .allow(.listedCommand) : .ask(.unmatched))
            default:
                verdict = .ask(.unmatched)
                (decidedBy, outcome) = index % 2 == 0 ? (.policy, .leftWaiting) : (.user, .denied)
            }
            rows.append(
                AutopilotDecisionRecord(
                    timestamp: when, sessionID: session, groupID: group, agent: index % 5 == 4 ? .codex : .claudeCode,
                    toolName: tool.0, toolKind: tool.1, policyVerdict: verdict, decidedBy: decidedBy,
                    outcome: outcome))
        }
        self.rows = rows
    }

    func append(_ record: AutopilotDecisionRecord) { rows.insert(record, at: 0) }
    func records() -> [AutopilotDecisionRecord] { rows }
    func count() -> Int { rows.count }
    func deleteAll() { rows = [] }
    func purge(olderThan cutoff: Date) -> Int {
        let before = rows.count
        rows.removeAll { $0.timestamp < cutoff }
        return before - rows.count
    }
}
