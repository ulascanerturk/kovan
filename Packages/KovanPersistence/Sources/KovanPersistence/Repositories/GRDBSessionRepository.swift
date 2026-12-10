import Foundation
import GRDB
import KovanCore

/// `SessionRepository` that writes to the `session` table immediately.
///
/// For high-frequency updates wrap it in ``DebouncedSessionRepository``.
public struct GRDBSessionRepository: SessionRepository {
    private let writer: any DatabaseWriter

    /// Creates the repository over a database.
    public init(database: KovanDatabase) {
        self.writer = database.writer
    }

    /// Returns every session, ordered by the group's `sortIndex`, then the session's `sortIndex`.
    public func loadSessions() async throws -> [SessionMeta] {
        try await writer.read { db in
            let sql = """
                SELECT s.* FROM session s JOIN tab_group g ON g.id = s.group_id
                ORDER BY g.sort_index, g.id, s.sort_index, s.created_at, s.id
                """
            return try Row.fetchAll(db, sql: sql).map { try SessionMeta(row: $0) }
        }
    }

    /// Inserts or updates a session. Its group must exist.
    public func upsert(_ session: SessionMeta) async throws {
        try await writer.write { db in
            try db.execute(sql: SessionMeta.upsertSQL, arguments: try session.rowArguments())
        }
    }

    /// Writes several sessions in one transaction.
    ///
    /// A session that cannot be written (for example because its group was deleted meanwhile) does not stop the
    /// others; the first such error is thrown after the rest has been committed.
    public func upsertAll(_ sessions: [SessionMeta]) async throws {
        // The error is returned, not thrown, from the transaction: throwing would roll back the good rows too.
        let firstError: (any Error)? = try await writer.write { db in
            var firstError: (any Error)?
            for session in sessions {
                try db.inSavepoint {
                    do {
                        try db.execute(sql: SessionMeta.upsertSQL, arguments: try session.rowArguments())
                        return .commit
                    } catch {
                        firstError = firstError ?? error
                        return .rollback
                    }
                }
            }
            return firstError
        }
        if let firstError { throw firstError }
    }

    /// Deletes a session and its events.
    public func delete(_ id: SessionID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM session WHERE id = ?", arguments: [id.raw.uuidString])
        }
    }

    /// Rewrites `sortIndex` of the sessions of a group to match the order of `ids`.
    public func reorder(_ ids: [SessionID], in group: GroupID) async throws {
        try await writer.write { db in
            for (index, id) in ids.enumerated() {
                try db.execute(
                    sql: "UPDATE session SET sort_index = ? WHERE id = ? AND group_id = ?",
                    arguments: [index, id.raw.uuidString, group.raw.uuidString])
            }
        }
    }

    /// Moves a session to a group at a position and renumbers the sessions of both groups.
    public func move(_ id: SessionID, to group: GroupID, at index: Int) async throws {
        try await writer.write { db in
            let sessionKey = id.raw.uuidString
            let targetKey = group.raw.uuidString
            guard
                let sourceKey = try String.fetchOne(
                    db, sql: "SELECT group_id FROM session WHERE id = ?", arguments: [sessionKey])
            else { throw PersistenceError.notFound(entity: "session") }
            guard
                try Bool.fetchOne(
                    db, sql: "SELECT EXISTS(SELECT 1 FROM tab_group WHERE id = ?)", arguments: [targetKey])
                    == true
            else { throw PersistenceError.notFound(entity: "group") }

            var target = try Self.orderedIDs(in: targetKey, db).filter { $0 != sessionKey }
            target.insert(sessionKey, at: min(max(index, 0), target.count))
            try db.execute(sql: "UPDATE session SET group_id = ? WHERE id = ?", arguments: [targetKey, sessionKey])
            try Self.renumber(target, db)
            if sourceKey != targetKey { try Self.renumber(try Self.orderedIDs(in: sourceKey, db), db) }
        }
    }

    /// Does nothing; this implementation writes immediately.
    public func flush() async throws {}

    private static func orderedIDs(in groupKey: String, _ db: Database) throws -> [String] {
        try String.fetchAll(
            db, sql: "SELECT id FROM session WHERE group_id = ? ORDER BY sort_index, created_at, id",
            arguments: [groupKey])
    }

    private static func renumber(_ ids: [String], _ db: Database) throws {
        for (position, id) in ids.enumerated() {
            try db.execute(sql: "UPDATE session SET sort_index = ? WHERE id = ?", arguments: [position, id])
        }
    }
}
