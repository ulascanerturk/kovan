import Foundation
import GRDB
import KovanCore
import Testing

@testable import KovanPersistence

/// Builders and helpers shared by the persistence tests. Nothing here touches a real user location.
enum Fixtures {
    static let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    /// A unique temporary directory for one test; the caller removes it.
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-persistence-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A database with one workspace and one group, ready for sessions.
    struct Seeded {
        let database: KovanDatabase
        let workspace: WorkspaceRecord
        let group: TabGroup
    }

    static func seededDatabase(groupCount: Int = 1) async throws -> Seeded {
        let database = try KovanDatabase.inMemory()
        let workspaces = GRDBWorkspaceRepository(database: database)
        let workspace = try await workspaces.loadDefaultWorkspace()
        var first: TabGroup?
        for index in 0..<groupCount {
            let group = TabGroup(id: GroupID(), name: "group-\(index)", sortIndex: index)
            try await workspaces.saveGroup(group, in: workspace.id)
            first = first ?? group
        }
        return Seeded(database: database, workspace: workspace, group: try #require(first))
    }

    static func session(
        in group: GroupID, title: String = "Checkout refactor", sortIndex: Int = 0, account: AccountID? = nil
    ) -> SessionMeta {
        SessionMeta(
            id: SessionID(),
            groupID: group,
            title: title,
            workingDirectory: URL(fileURLWithPath: "/tmp/project"),
            agent: .claudeCode,
            accountID: account,
            sortIndex: sortIndex,
            createdAt: epoch,
            lastActivityAt: epoch
        )
    }

    static func account(sortIndex: Int = 0) -> AccountProfile {
        let id = AccountID()
        return AccountProfile(
            id: id,
            displayName: "Şirket",
            badgeLetter: "Ş",
            colorToken: "account.teal",
            provider: .anthropic,
            agent: .claudeCode,
            planLabel: "Claude Team",
            configDirectory: URL(fileURLWithPath: "/tmp/profiles/sirket/claude"),
            environment: ["FOO": "bar"],
            secretRefs: ["ANTHROPIC_API_KEY": KeychainRef(service: "app.kovan.account", account: id.raw.uuidString)],
            defaultModelID: "claude-opus-5-5",
            sortIndex: sortIndex
        )
    }

    static func count(_ database: KovanDatabase, _ table: String) async throws -> Int {
        try await database.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") ?? 0 }
    }
}
