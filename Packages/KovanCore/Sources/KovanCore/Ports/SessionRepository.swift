import Foundation

/// Storage of session metadata.
///
/// Implemented by `KovanPersistence`. High-frequency callers may be given a debounced implementation;
/// ``flush()`` makes every accepted write durable and is called when the app quits.
public protocol SessionRepository: Sendable {
    /// Returns every session, ordered by the group's `sortIndex`, then the session's `sortIndex`.
    func loadSessions() async throws -> [SessionMeta]

    /// Inserts or updates a session. Its group must exist.
    func upsert(_ session: SessionMeta) async throws

    /// Deletes a session and its events.
    func delete(_ id: SessionID) async throws

    /// Rewrites `sortIndex` of the sessions of a group to match the order of `ids`.
    func reorder(_ ids: [SessionID], in group: GroupID) async throws

    /// Moves a session to a group at a position and renumbers the sessions of both groups.
    func move(_ id: SessionID, to group: GroupID, at index: Int) async throws

    /// Writes every pending change. A no-op for implementations that write immediately.
    func flush() async throws
}
