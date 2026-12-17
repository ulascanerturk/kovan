import Foundation
import GRDB
import KovanCore
import Testing

@testable import KovanPersistence

@Suite("Repositories: round trip, order and foreign keys")
struct RepositoryTests {
    @Test("workspace round-trips and the default workspace is created once")
    func workspaceRoundTrip() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBWorkspaceRepository(database: database)
        let first = try await repository.loadDefaultWorkspace()
        #expect(first.sidebarWidth == 288 && first.inspectorOpen)
        #expect(try await repository.loadDefaultWorkspace() == first)
        #expect(try await Fixtures.count(database, "workspace") == 1)

        var changed = first
        changed.name = "Work"
        changed.windowFrame = WindowFrame(x: 10, y: 20, width: 1200, height: 800)
        changed.sidebarWidth = 300
        changed.inspectorOpen = false
        changed.activeSessionID = SessionID()
        try await repository.saveWorkspace(changed)
        #expect(try await repository.loadDefaultWorkspace() == changed)
    }

    @Test("tab group round-trips and orders by sortIndex")
    func groupRoundTripAndOrder() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBWorkspaceRepository(database: seeded.database)
        let full = TabGroup(
            id: GroupID(), name: "ödeme-servisi", rootDirectory: URL(fileURLWithPath: "/tmp/pay"),
            colorToken: "group.blue", isCollapsed: true, sortIndex: 5)
        try await repository.saveGroup(full, in: seeded.workspace.id)
        var groups = try await repository.loadGroups(in: seeded.workspace.id)
        #expect(groups == [seeded.group, full])

        try await repository.reorderGroups([full.id, seeded.group.id], in: seeded.workspace.id)
        groups = try await repository.loadGroups(in: seeded.workspace.id)
        #expect(groups.map(\.id) == [full.id, seeded.group.id])
        #expect(groups.map(\.sortIndex) == [0, 1])
    }

    @Test("account round-trips with environment and secret references")
    func accountRoundTrip() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBAccountRepository(database: database)
        let second = Fixtures.account(sortIndex: 1)
        let first = Fixtures.account(sortIndex: 0)
        try await repository.upsert(second)
        try await repository.upsert(first)
        #expect(try await repository.loadAccounts() == [first, second])

        var edited = first
        edited.displayName = "Kişisel"
        edited.planLabel = nil
        try await repository.upsert(edited)
        #expect(try await repository.loadAccounts() == [edited, second])
        #expect(try await Fixtures.count(database, "account_profile") == 2)
    }

    @Test("a local profile round-trips with its model server; a cloud profile stores none")
    func localAccountRoundTrip() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBAccountRepository(database: database)
        var local = Fixtures.account(sortIndex: 0)
        local.provider = .local
        local.secretRefs = [:]
        local.defaultModelID = "qwen-test"
        local.localServer = LocalModelServer(kind: .lmStudio, baseURL: URL(string: "http://127.0.0.1:4321"))
        let cloud = Fixtures.account(sortIndex: 1)
        try await repository.upsert(local)
        try await repository.upsert(cloud)
        #expect(try await repository.loadAccounts() == [local, cloud])

        let stored = try await database.writer.read { db in
            try String?.fetchAll(db, sql: "SELECT local_server_json FROM account_profile ORDER BY sort_index")
        }
        #expect(stored.first??.contains("lm-studio") == true)
        #expect(stored.last == .some(nil))

        // Back to a cloud profile: the column is cleared.
        local.localServer = nil
        try await repository.upsert(local)
        #expect(try await repository.loadAccounts().first?.localServer == nil)
    }

    @Test("the tools switch of a profile is stored: on unless it was turned off")
    func kovanToolsRoundTrip() async throws {
        let repository = GRDBAccountRepository(database: try KovanDatabase.inMemory())
        var account = Fixtures.account(sortIndex: 0)
        #expect(account.offersKovanTools)
        try await repository.upsert(account)
        #expect(try await repository.loadAccounts().first?.offersKovanTools == true)
        account.offersKovanTools = false
        try await repository.upsert(account)
        #expect(try await repository.loadAccounts() == [account])
    }

    @Test("the device tools of a profile are stored by name; a name this version does not know is left out")
    func deviceToolsRoundTrip() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBAccountRepository(database: database)
        var account = Fixtures.account(sortIndex: 0)
        try await repository.upsert(account)
        #expect(try await repository.loadAccounts().first?.deviceTools == [])
        account.deviceTools = [.mobileBuild, .mobile]
        try await repository.upsert(account)
        #expect(try await repository.loadAccounts() == [account])
        let stored = try await database.writer.read { db in
            try String.fetchOne(db, sql: "SELECT device_tools_json FROM account_profile")
        }
        #expect(stored == #"["mobile","mobile-build"]"#)

        try await database.writer.write { db in
            try db.execute(sql: #"UPDATE account_profile SET device_tools_json = '["mobile","gelecek"]'"#)
        }
        #expect(try await repository.loadAccounts().first?.deviceTools == [.mobile])
    }

    @Test("the limits a profile's CLI reported last are kept beside it, survive a profile edit and go with it")
    func usageRoundTrip() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBAccountRepository(database: database)
        var account = Fixtures.account(sortIndex: 0)
        let other = Fixtures.account(sortIndex: 1)
        try await repository.upsert(account)
        try await repository.upsert(other)
        #expect(try await repository.loadUsage().isEmpty)

        let reported = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = AccountUsage(windows: [
            UsageWindow(
                kind: .fiveHour, usedPercent: 30, resetsAt: reported.addingTimeInterval(3600), reportedAt: reported),
            UsageWindow(kind: .sevenDay, usedPercent: 51, scope: "Fable", reportedAt: reported),
        ])
        try await repository.saveUsage(usage, for: account.id)
        #expect(try await repository.loadUsage() == [account.id: usage])

        // Editing the profile does not touch its usage.
        account.displayName = "Yeni ad"
        try await repository.upsert(account)
        #expect(try await repository.loadUsage() == [account.id: usage])

        // A value this version cannot read is skipped, not an error.
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE account_profile SET usage_json = '{bozuk' WHERE id = ?",
                arguments: [other.id.raw.uuidString])
        }
        #expect(try await repository.loadUsage() == [account.id: usage])

        try await repository.saveUsage(nil, for: account.id)
        #expect(try await repository.loadUsage().isEmpty)
        // A profile that is gone is left alone.
        try await repository.saveUsage(usage, for: AccountID())
        try await repository.delete(account.id)
        #expect(try await repository.loadUsage().isEmpty)
    }

    @Test("a server value this version cannot read leaves a cloud profile instead of failing the load")
    func unreadableLocalServer() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBAccountRepository(database: database)
        let account = Fixtures.account()
        try await repository.upsert(account)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE account_profile SET local_server_json = '{\"kind\":\"llama-cpp\"}'")
        }
        #expect(try await repository.loadAccounts() == [account])
    }

    @Test("account secret references are stored as references, not values")
    func accountStoresReferencesOnly() async throws {
        let database = try KovanDatabase.inMemory()
        let account = Fixtures.account()
        try await GRDBAccountRepository(database: database).upsert(account)
        let json = try await database.writer.read { db in
            try String.fetchOne(db, sql: "SELECT secret_refs_json FROM account_profile")
        }
        #expect(json?.contains("app.kovan.account") == true)
        #expect(json?.contains(account.id.raw.uuidString) == true)
    }

    @Test("session round-trips every field, with and without optional values")
    func sessionRoundTrip() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let accounts = GRDBAccountRepository(database: seeded.database)
        let account = Fixtures.account()
        try await accounts.upsert(account)
        let repository = GRDBSessionRepository(database: seeded.database)

        let minimal = Fixtures.session(in: seeded.group.id, title: "minimal", sortIndex: 1)
        var full = Fixtures.session(in: seeded.group.id, title: "full", sortIndex: 0, account: account.id)
        full.titleIsUserSet = true
        full.gitBranch = "feat/checkout"
        full.launchCommand = ["claude", "--model", "opus"]
        full.modelID = "claude-opus-5-5"
        full.modelDisplayName = "Claude Opus 5.5"
        full.agentSessionID = "abc-123"
        full.remoteHostID = RemoteHostID()
        full.purpose = .review
        full.purposeSource = .manual
        full.status = .awaitingApproval
        full.hasUnreadCompletion = true
        full.context = ContextUsage(usedTokens: 1200, windowTokens: 200_000, usedPercent: 0.6, costUSD: 0.42)
        full.lastActivityAt = Fixtures.epoch.addingTimeInterval(90.5)
        try await repository.upsert(minimal)
        try await repository.upsert(full)

        #expect(try await repository.loadSessions() == [full, minimal])
    }

    @Test("remote machine profiles round-trip every field and load in list order")
    func remoteHostRoundTrip() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBRemoteHostRepository(database: database)
        #expect(try await repository.loadHosts().isEmpty)

        let plain = RemoteHost(displayName: "Yedek", host: "backup", sortIndex: 1)
        var full = RemoteHost(
            displayName: "Üretim API", host: "api.example.com", user: "deploy", port: 2222,
            identityFile: "~/.ssh/id_ed25519", startDirectory: "~/işler/it's", startCommand: "tmux new -A -s main",
            connectsAtLaunch: true, reconnects: true, sortIndex: 0)
        try await repository.upsert(plain)
        try await repository.upsert(full)
        #expect(try await repository.loadHosts() == [full, plain])

        full.displayName = "Üretim"
        full.port = nil
        full.reconnects = false
        try await repository.upsert(full)
        #expect(try await repository.loadHosts() == [full, plain])

        try await repository.delete(plain.id)
        #expect(try await repository.loadHosts() == [full])
    }

    @Test("the remote machine table has no column that could hold a secret")
    func remoteHostHasNoSecretColumn() async throws {
        let database = try KovanDatabase.inMemory()
        let columns = try await database.writer.read { db in try db.columns(in: "remote_host").map(\.name) }
        for word in ["password", "passphrase", "secret", "key_data", "token"] {
            #expect(!columns.contains { $0.contains(word) }, "\(word)")
        }
    }

    @Test("a session keeps the identifier of its remote machine when the profile is deleted")
    func sessionKeepsRemoteHostID() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let hosts = GRDBRemoteHostRepository(database: seeded.database)
        let host = RemoteHost(displayName: "Üretim", host: "prod")
        try await hosts.upsert(host)
        let sessions = GRDBSessionRepository(database: seeded.database)
        var session = Fixtures.session(in: seeded.group.id)
        session.remoteHostID = host.id
        try await sessions.upsert(session)

        try await hosts.delete(host.id)
        #expect(try await sessions.loadSessions() == [session])
    }

    @Test("upserting a session again updates it and keeps its events")
    func upsertKeepsEvents() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBSessionRepository(database: seeded.database)
        var session = Fixtures.session(in: seeded.group.id)
        try await repository.upsert(session)
        let log = GRDBAgentEventLog(database: seeded.database, sanitizer: { $0 })
        try await log.append(AgentEventRecord(sessionID: session.id, timestamp: Fixtures.epoch, kind: "turnCompleted"))

        session.title = "renamed"
        try await repository.upsert(session)
        #expect(try await repository.loadSessions().map(\.title) == ["renamed"])
        #expect(try await Fixtures.count(seeded.database, "agent_event") == 1)
    }

    @Test("sessions load ordered by group, then position")
    func sessionOrdering() async throws {
        let seeded = try await Fixtures.seededDatabase(groupCount: 2)
        let groups = try await GRDBWorkspaceRepository(database: seeded.database).loadGroups(in: seeded.workspace.id)
        let repository = GRDBSessionRepository(database: seeded.database)
        let late = Fixtures.session(in: groups[1].id, title: "g1-0", sortIndex: 0)
        let second = Fixtures.session(in: groups[0].id, title: "g0-1", sortIndex: 1)
        let first = Fixtures.session(in: groups[0].id, title: "g0-0", sortIndex: 0)
        for session in [late, second, first] { try await repository.upsert(session) }
        #expect(try await repository.loadSessions().map(\.title) == ["g0-0", "g0-1", "g1-0"])

        try await repository.reorder([second.id, first.id], in: groups[0].id)
        #expect(try await repository.loadSessions().map(\.title) == ["g0-1", "g0-0", "g1-0"])
    }

    @Test("moving a session renumbers source and target groups")
    func sessionMove() async throws {
        let seeded = try await Fixtures.seededDatabase(groupCount: 2)
        let groups = try await GRDBWorkspaceRepository(database: seeded.database).loadGroups(in: seeded.workspace.id)
        let repository = GRDBSessionRepository(database: seeded.database)
        let one = Fixtures.session(in: groups[0].id, title: "a", sortIndex: 0)
        let two = Fixtures.session(in: groups[0].id, title: "b", sortIndex: 1)
        let three = Fixtures.session(in: groups[1].id, title: "c", sortIndex: 0)
        for session in [one, two, three] { try await repository.upsert(session) }

        try await repository.move(one.id, to: groups[1].id, at: 0)
        let loaded = try await repository.loadSessions()
        #expect(loaded.map(\.title) == ["b", "a", "c"])
        #expect(loaded.map(\.sortIndex) == [0, 0, 1])
        #expect(loaded.map(\.groupID) == [groups[0].id, groups[1].id, groups[1].id])

        try await repository.move(two.id, to: groups[1].id, at: 99)
        #expect(try await repository.loadSessions().map(\.title) == ["a", "c", "b"])

        await #expect(throws: PersistenceError.notFound(entity: "group")) {
            try await repository.move(one.id, to: GroupID(), at: 0)
        }
        await #expect(throws: PersistenceError.notFound(entity: "session")) {
            try await repository.move(SessionID(), to: groups[0].id, at: 0)
        }
    }

    @Test("deleting a group cascades to sessions and their events")
    func cascadeFromGroup() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let sessions = GRDBSessionRepository(database: seeded.database)
        let session = Fixtures.session(in: seeded.group.id)
        try await sessions.upsert(session)
        let log = GRDBAgentEventLog(database: seeded.database, sanitizer: { $0 })
        try await log.append(AgentEventRecord(sessionID: session.id, timestamp: Fixtures.epoch, kind: "x"))

        try await GRDBWorkspaceRepository(database: seeded.database).deleteGroup(seeded.group.id)
        #expect(try await Fixtures.count(seeded.database, "session") == 0)
        #expect(try await Fixtures.count(seeded.database, "agent_event") == 0)
    }

    @Test("deleting a workspace cascades to groups and pane layout")
    func cascadeFromWorkspace() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBWorkspaceRepository(database: seeded.database)
        let tree = Data(#"{"leaf":"x"}"#.utf8)
        try await repository.savePaneLayout(tree, for: seeded.workspace.id)
        #expect(try await repository.loadPaneLayout(for: seeded.workspace.id) == tree)

        try await seeded.database.writer.write { db in
            try db.execute(sql: "DELETE FROM workspace WHERE id = ?", arguments: [seeded.workspace.id.raw.uuidString])
        }
        #expect(try await Fixtures.count(seeded.database, "tab_group") == 0)
        #expect(try await Fixtures.count(seeded.database, "pane_layout") == 0)
    }

    @Test("pane layout replaces and clears")
    func paneLayoutReplaceAndClear() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBWorkspaceRepository(database: seeded.database)
        #expect(try await repository.loadPaneLayout(for: seeded.workspace.id) == nil)
        try await repository.savePaneLayout(Data("one".utf8), for: seeded.workspace.id)
        try await repository.savePaneLayout(Data("two".utf8), for: seeded.workspace.id)
        #expect(try await repository.loadPaneLayout(for: seeded.workspace.id) == Data("two".utf8))
        try await repository.savePaneLayout(nil, for: seeded.workspace.id)
        #expect(try await repository.loadPaneLayout(for: seeded.workspace.id) == nil)
    }

    @Test("deleting an account sets session.account_id to NULL and keeps the session")
    func setNullOnAccountDelete() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let accounts = GRDBAccountRepository(database: seeded.database)
        let account = Fixtures.account()
        try await accounts.upsert(account)
        let sessions = GRDBSessionRepository(database: seeded.database)
        try await sessions.upsert(Fixtures.session(in: seeded.group.id, account: account.id))

        try await accounts.delete(account.id)
        let loaded = try await sessions.loadSessions()
        #expect(loaded.count == 1)
        #expect(loaded.first?.accountID == nil)
    }

    @Test("a session needs an existing group")
    func sessionNeedsGroup() async throws {
        let database = try KovanDatabase.inMemory()
        let repository = GRDBSessionRepository(database: database)
        await #expect(throws: DatabaseError.self) {
            try await repository.upsert(Fixtures.session(in: GroupID()))
        }
    }

    @Test("deleting a session removes it and its events")
    func deleteSession() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBSessionRepository(database: seeded.database)
        let session = Fixtures.session(in: seeded.group.id)
        try await repository.upsert(session)
        let log = GRDBAgentEventLog(database: seeded.database, sanitizer: { $0 })
        try await log.append(AgentEventRecord(sessionID: session.id, timestamp: Fixtures.epoch, kind: "x"))
        try await repository.delete(session.id)
        #expect(try await Fixtures.count(seeded.database, "session") == 0)
        #expect(try await Fixtures.count(seeded.database, "agent_event") == 0)
    }

    @Test("a corrupt enum value is reported, not trapped")
    func corruptValue() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBSessionRepository(database: seeded.database)
        let session = Fixtures.session(in: seeded.group.id)
        try await repository.upsert(session)
        try await seeded.database.writer.write { db in try db.execute(sql: "UPDATE session SET status = 'bogus'") }
        await #expect(throws: PersistenceError.invalidStoredValue(column: "session.status")) {
            try await repository.loadSessions()
        }
    }
}
