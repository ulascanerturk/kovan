import Foundation

/// One summarized, normalized agent event as stored in `agent_event`.
///
/// Prompt text and tool inputs never appear here; `summary` is short and masked.
public struct AgentEventRecord: Sendable, Hashable {
    /// Maximum length of ``summary`` in characters.
    public static let maxSummaryLength = 120

    /// Row identity; `nil` before the record is stored.
    public var id: Int64?
    /// The session the event belongs to.
    public var sessionID: SessionID
    /// Event time.
    public var timestamp: Date
    /// Normalized event kind, for example `toolWillRun`.
    public var kind: String
    /// Tool name, for tool events.
    public var toolName: String?
    /// Shortened, sanitized description.
    public var summary: String?
    /// Raw payload JSON; kept only while debug mode is on.
    public var debugPayloadJSON: String?

    /// Creates a record.
    public init(
        id: Int64? = nil,
        sessionID: SessionID,
        timestamp: Date,
        kind: String,
        toolName: String? = nil,
        summary: String? = nil,
        debugPayloadJSON: String? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.timestamp = timestamp
        self.kind = kind
        self.toolName = toolName
        self.summary = summary
        self.debugPayloadJSON = debugPayloadJSON
    }
}

/// Retention policy of the event log (SDD §8.2 and §18.3).
public enum AgentEventRetention {
    /// Events kept per session; older ones are dropped first (FIFO).
    public static let maxEventsPerSession = 500
    /// How long debug mode (payload storage) stays on before it switches itself off.
    public static let debugModeDuration: TimeInterval = 24 * 60 * 60
}

/// Bounded per-session log of summarized agent events.
public protocol AgentEventLog: Sendable {
    /// Appends an event.
    ///
    /// The summary is sanitized and cut to ``AgentEventRecord/maxSummaryLength`` characters, the debug payload
    /// is dropped unless debug mode is on, and the session is pruned to the retention limit.
    func append(_ event: AgentEventRecord) async throws

    /// Returns the most recent events of a session, oldest first, at most `limit`.
    func recent(for session: SessionID, limit: Int) async throws -> [AgentEventRecord]

    /// Applies the retention policy to one session (also done on every append).
    func prune(session: SessionID) async throws

    /// Turns debug mode on at `now` (it ends after ``AgentEventRetention/debugModeDuration``) or off.
    /// Turning it off clears stored payloads.
    func setDebugMode(enabled: Bool, now: Date) async throws
}
