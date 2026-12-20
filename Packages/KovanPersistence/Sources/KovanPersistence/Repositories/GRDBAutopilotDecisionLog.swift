import Foundation
import GRDB
import KovanCore

/// `AutopilotDecisionLog` over the `autopilot_decision` table (design §8.2).
///
/// Metadata only, by construction of ``AutopilotDecisionRecord``. Reading is tolerant: a row that holds a value this
/// version does not know (a newer version wrote it) is skipped, never an error for the whole read; ``count()``
/// still counts it, and ``purge(olderThan:)`` and ``deleteAll()`` remove it like any other.
public final class GRDBAutopilotDecisionLog: AutopilotDecisionLog {
    private let writer: any DatabaseWriter

    /// Creates the log over a database.
    public init(database: KovanDatabase) {
        self.writer = database.writer
    }

    /// Appends a row. The tool name is cleaned and cut again here, whatever the record was decoded from.
    public func append(_ record: AutopilotDecisionRecord) async throws {
        let toolName = AutopilotDecisionRecord.cleanedToolName(record.toolName)
        try await writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO autopilot_decision (ts, session_id, group_id, agent, tool_name, tool_kind, rule_id,
                      policy_version, verdict, shadow_rule_id, shadow_allows, decided_by, outcome)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    RowCoding.seconds(record.timestamp), record.sessionID.raw.uuidString,
                    record.groupID.raw.uuidString, record.agent.rawValue, toolName, record.toolKind.rawValue,
                    record.rule.rawValue, record.policyVersion, record.verdict.rawValue,
                    record.shadowRule?.rawValue, record.shadowAllows.map { $0 ? 1 : 0 }, record.decidedBy.rawValue,
                    record.outcome.rawValue,
                ])
        }
    }

    /// Every readable row, newest first.
    public func records() async throws -> [AutopilotDecisionRecord] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM autopilot_decision ORDER BY ts DESC, id DESC")
                .compactMap(Self.record)
        }
    }

    /// The number of rows, including the ones this version cannot read.
    public func count() async throws -> Int {
        try await writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM autopilot_decision") ?? 0 }
    }

    /// Deletes every row.
    public func deleteAll() async throws {
        try await writer.write { db in try db.execute(sql: "DELETE FROM autopilot_decision") }
    }

    /// Deletes the rows older than `cutoff`; returns how many.
    public func purge(olderThan cutoff: Date) async throws -> Int {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM autopilot_decision WHERE ts < ?", arguments: [RowCoding.seconds(cutoff)])
            return db.changesCount
        }
    }

    /// The record of a row, or nil when any value in it is unknown to this version.
    private static func record(_ row: Row) -> AutopilotDecisionRecord? {
        guard let session = UUID(uuidString: row["session_id"] as String? ?? ""),
            let group = UUID(uuidString: row["group_id"] as String? ?? ""),
            let agent = AgentKind(rawValue: row["agent"] as String? ?? ""),
            let toolName = row["tool_name"] as String?,
            let toolKind = ToolKind(rawValue: row["tool_kind"] as String? ?? ""),
            let rule = PolicyRule(rawValue: row["rule_id"] as String? ?? ""),
            let policyVersion = row["policy_version"] as Int?,
            let verdict = AutopilotDecisionRecord.Verdict(rawValue: row["verdict"] as String? ?? ""),
            let decidedBy = AutopilotDecisionRecord.Decider(rawValue: row["decided_by"] as String? ?? ""),
            let outcome = AutopilotDecisionRecord.Outcome(rawValue: row["outcome"] as String? ?? ""),
            let seconds = row["ts"] as Double?
        else { return nil }
        var shadowRule: PolicyRule?
        if let text = row["shadow_rule_id"] as String? {
            guard let known = PolicyRule(rawValue: text) else { return nil }
            shadowRule = known
        }
        let shadowAllows = (row["shadow_allows"] as Int?).map { $0 != 0 }
        return AutopilotDecisionRecord(
            timestamp: RowCoding.date(seconds), sessionID: SessionID(raw: session), groupID: GroupID(raw: group),
            agent: agent, toolName: toolName, toolKind: toolKind, rule: rule, policyVersion: policyVersion,
            verdict: verdict, shadowRule: shadowRule, shadowAllows: shadowAllows, decidedBy: decidedBy,
            outcome: outcome)
    }
}
