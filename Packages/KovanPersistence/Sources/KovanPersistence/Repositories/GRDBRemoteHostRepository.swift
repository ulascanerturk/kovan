import Foundation
import GRDB
import KovanCore

/// `RemoteHostRepository` over the `remote_host` table (ADR-0035). The table has no secret column.
public struct GRDBRemoteHostRepository: RemoteHostRepository {
    private let writer: any DatabaseWriter

    /// Creates the repository over a database.
    public init(database: KovanDatabase) {
        self.writer = database.writer
    }

    /// Returns every profile ordered by `sortIndex`.
    public func loadHosts() async throws -> [RemoteHost] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM remote_host ORDER BY sort_index, display_name, id")
            return try rows.map { try Self.host(from: $0) }
        }
    }

    /// Inserts or updates a profile.
    public func upsert(_ host: RemoteHost) async throws {
        try await writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO remote_host (id, display_name, host, user, port, identity_file, start_directory,
                      start_command, connects_at_launch, reconnects, sort_index)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET display_name = excluded.display_name, host = excluded.host,
                      user = excluded.user, port = excluded.port, identity_file = excluded.identity_file,
                      start_directory = excluded.start_directory, start_command = excluded.start_command,
                      connects_at_launch = excluded.connects_at_launch, reconnects = excluded.reconnects,
                      sort_index = excluded.sort_index
                    """,
                arguments: [
                    host.id.raw.uuidString, host.displayName, host.host, host.user, host.port, host.identityFile,
                    host.startDirectory, host.startCommand, host.connectsAtLaunch, host.reconnects, host.sortIndex,
                ])
        }
    }

    /// Deletes a profile; sessions opened with it keep its identifier.
    public func delete(_ id: RemoteHostID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM remote_host WHERE id = ?", arguments: [id.raw.uuidString])
        }
    }

    private static func host(from row: Row) throws -> RemoteHost {
        RemoteHost(
            id: RemoteHostID(raw: try RowCoding.uuid(row["id"], column: "remote_host.id")),
            displayName: row["display_name"],
            host: row["host"],
            user: row["user"],
            port: row["port"],
            identityFile: row["identity_file"],
            startDirectory: row["start_directory"],
            startCommand: row["start_command"],
            connectsAtLaunch: row["connects_at_launch"],
            reconnects: row["reconnects"],
            sortIndex: row["sort_index"]
        )
    }
}
