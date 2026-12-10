import Foundation
import GRDB
import KovanCore

/// `AgentEventLog` over the `agent_event` table.
///
/// Retention: the newest ``AgentEventRetention/maxEventsPerSession`` rows per session survive. Summaries are
/// masked by the injected `sanitizer` first and cut to 120 characters afterwards (cutting first could leave a
/// key fragment the masker no longer recognises). Payloads are stored only while debug mode is on; debug mode
/// lives in memory, so a restart switches it off.
public actor GRDBAgentEventLog: AgentEventLog {
    private let writer: any DatabaseWriter
    private let sanitizer: @Sendable (String) -> String
    private let retentionLimit: Int
    private var debugModeEndsAt: Date?

    /// Creates the log.
    ///
    /// - Parameters:
    ///   - database: The database to write to.
    ///   - sanitizer: The masking filter applied to every summary, normally `LogMasker.mask` from
    ///     `KovanSecurity`. It is required so that no caller can forget it.
    ///   - retentionLimit: Events kept per session; defaults to the design value of 500.
    public init(
        database: KovanDatabase,
        sanitizer: @escaping @Sendable (String) -> String,
        retentionLimit: Int = AgentEventRetention.maxEventsPerSession
    ) {
        self.writer = database.writer
        self.sanitizer = sanitizer
        self.retentionLimit = max(1, retentionLimit)
    }

    /// Appends an event and prunes its session.
    public func append(_ event: AgentEventRecord) async throws {
        let summary = event.summary.map { Self.shorten(sanitizer($0)) }
        let expired = debugModeEndsAt.map { event.timestamp >= $0 } ?? false
        if expired { debugModeEndsAt = nil }
        let keepPayload = debugModeEndsAt != nil
        let payload = keepPayload ? event.debugPayloadJSON : nil
        let limit = retentionLimit
        try await writer.write { db in
            if expired { try db.execute(sql: "UPDATE agent_event SET payload_json = NULL") }
            try db.execute(
                sql: """
                    INSERT INTO agent_event (session_id, ts, kind, tool_name, summary, payload_json)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    event.sessionID.raw.uuidString, RowCoding.seconds(event.timestamp), event.kind, event.toolName,
                    summary, payload,
                ])
            try Self.prune(session: event.sessionID, limit: limit, db)
        }
    }

    /// Returns the most recent events of a session, oldest first.
    public func recent(for session: SessionID, limit: Int) async throws -> [AgentEventRecord] {
        try await writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM agent_event WHERE session_id = ? ORDER BY id DESC LIMIT ?",
                arguments: [session.raw.uuidString, max(0, limit)])
            return rows.reversed().map { row in
                AgentEventRecord(
                    id: row["id"],
                    sessionID: session,
                    timestamp: RowCoding.date(row["ts"]),
                    kind: row["kind"],
                    toolName: row["tool_name"],
                    summary: row["summary"],
                    debugPayloadJSON: row["payload_json"]
                )
            }
        }
    }

    /// Applies the retention policy to one session.
    public func prune(session: SessionID) async throws {
        let limit = retentionLimit
        try await writer.write { db in try Self.prune(session: session, limit: limit, db) }
    }

    /// Turns debug mode on until `now` plus 24 hours, or off (which clears stored payloads).
    public func setDebugMode(enabled: Bool, now: Date) async throws {
        debugModeEndsAt = enabled ? now.addingTimeInterval(AgentEventRetention.debugModeDuration) : nil
        guard !enabled else { return }
        try await writer.write { db in try db.execute(sql: "UPDATE agent_event SET payload_json = NULL") }
    }

    private static func shorten(_ text: String) -> String {
        let limit = AgentEventRecord.maxSummaryLength
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    private static func prune(session: SessionID, limit: Int, _ db: Database) throws {
        let key = session.raw.uuidString
        try db.execute(
            sql: """
                DELETE FROM agent_event WHERE session_id = ?
                AND id NOT IN (SELECT id FROM agent_event WHERE session_id = ? ORDER BY id DESC LIMIT ?)
                """,
            arguments: [key, key, limit])
    }
}
