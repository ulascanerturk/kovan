import Foundation
import GRDB
import KovanCore
import Testing

@testable import KovanPersistence

@Suite("Autopilot columns: rules, keystroke approval, launch directory")
struct AutopilotPersistenceTests {
    @Test("a session's launch directory round-trips and is nil for a session stored without one")
    func launchDirectory() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBSessionRepository(database: seeded.database)
        var session = Fixtures.session(in: seeded.group.id)
        try await repository.upsert(session)
        #expect(try await repository.loadSessions().map(\.launchDirectory) == [nil])
        session.launchDirectory = URL(fileURLWithPath: "/tmp/project/worktree")
        try await repository.upsert(session)
        #expect(try await repository.loadSessions().map(\.launchDirectory) == [session.launchDirectory])
    }

    @Test("a session's project has three stored states: unknown (NULL), deliberately none (''), a path")
    func projectStates() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBSessionRepository(database: seeded.database)
        var session = Fixtures.session(in: seeded.group.id)
        func stored() async throws -> String? {
            try await seeded.database.writer.read { db in
                try String.fetchOne(db, sql: "SELECT launch_dir FROM session")
            }
        }
        func loaded() async throws -> (URL?, Bool) {
            let meta = try #require(try await repository.loadSessions().first)
            return (meta.launchDirectory, meta.hasNoProject)
        }

        // Unknown: a session stored before the directory was kept.
        try await repository.upsert(session)
        #expect(try await stored() == nil)
        #expect(try await loaded() == (nil, false))

        // Deliberately none.
        session.hasNoProject = true
        try await repository.upsert(session)
        #expect(try await stored() == "")
        #expect(try await loaded() == (nil, true))

        // A path; the flag wins over a path that is still in the value.
        session.hasNoProject = false
        session.launchDirectory = URL(fileURLWithPath: "/tmp/project")
        try await repository.upsert(session)
        #expect(try await stored() == "/tmp/project")
        #expect(try await loaded() == (URL(fileURLWithPath: "/tmp/project"), false))
        session.hasNoProject = true
        try await repository.upsert(session)
        #expect(try await stored() == "")
    }

    @Test("a stored project that cannot be read reads as no project, never as a directory")
    func unreadableProject() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBSessionRepository(database: seeded.database)
        try await repository.upsert(Fixtures.session(in: seeded.group.id))
        for value in ["relative/path", "not a path"] {
            try await seeded.database.writer.write { db in
                try db.execute(sql: "UPDATE session SET launch_dir = ?", arguments: [value])
            }
            let meta = try #require(try await repository.loadSessions().first)
            #expect(meta.launchDirectory == nil && meta.hasNoProject, "\(value)")
        }
        try await seeded.database.writer.write { db in
            try db.execute(sql: "UPDATE session SET launch_dir = ?", arguments: [Data([0xFF, 0x00])])
        }
        let meta = try #require(try await repository.loadSessions().first)
        #expect(meta.launchDirectory == nil && meta.hasNoProject)
    }

    @Test("a group's autopilot rules round-trip; the default is stored as NULL")
    func groupAutopilotRules() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let repository = GRDBWorkspaceRepository(database: seeded.database)
        let rules = AutopilotGroupRules(
            ruleSet: .safeDevelopment,
            commands: [
                ApprovedCommand(text: "swift test"),
                ApprovedCommand(
                    text: "sh scripts/gate.sh", scriptDigests: ["scripts/gate.sh": "sha256:abc"],
                    allowsSandboxEscape: true),
            ],
            extraProtectedPaths: ["release", "deploy/key"],
            budget: AutopilotBudget(automaticTurns: 12, minutes: 0))
        var group = seeded.group
        group.autopilotRules = rules
        try await repository.saveGroup(group, in: seeded.workspace.id)
        #expect(try await repository.loadGroups(in: seeded.workspace.id).map(\.autopilotRules) == [rules])

        // Rules written before the budget existed (no such key) load with the default budget.
        try await seeded.database.writer.write { db in
            try db.execute(sql: #"UPDATE tab_group SET autopilot_rules_json = '{"ruleSet":"read"}'"#)
        }
        #expect(
            try await repository.loadGroups(in: seeded.workspace.id).map(\.autopilotRules)
                == [AutopilotGroupRules(ruleSet: .read)])
        #expect(try await repository.loadGroups(in: seeded.workspace.id).first?.autopilotRules.budget == .default)

        group.autopilotRules = .default
        try await repository.saveGroup(group, in: seeded.workspace.id)
        let stored = try await seeded.database.writer.read { db in
            try String?.fetchOne(db, sql: "SELECT autopilot_rules_json FROM tab_group")
        }
        #expect(stored == .some(nil), "the default is written as NULL")
        #expect(try await repository.loadGroups(in: seeded.workspace.id).map(\.autopilotRules) == [.default])
    }

    @Test(
        "unreadable autopilot rules read as ask only, never as something more permissive",
        arguments: ["{not json", "[]", #"{"ruleSet":"everything"}"#, #"{"ruleSet":7}"#, "", "null"])
    func corruptAutopilotRules(json: String) async throws {
        let seeded = try await Fixtures.seededDatabase()
        try await seeded.database.writer.write { db in
            try db.execute(sql: "UPDATE tab_group SET autopilot_rules_json = ?", arguments: [json])
        }
        let repository = GRDBWorkspaceRepository(database: seeded.database)
        #expect(try await repository.loadGroups(in: seeded.workspace.id).map(\.autopilotRules) == [.default])
    }

    @Test("a profile's keystroke approval round-trips and defaults to off")
    func keystrokeApproval() async throws {
        let repository = GRDBAccountRepository(database: try KovanDatabase.inMemory())
        var account = Fixtures.account()
        try await repository.upsert(account)
        #expect(try await repository.loadAccounts().map(\.autopilotKeystrokeApproval) == [false])
        account.autopilotKeystrokeApproval = true
        try await repository.upsert(account)
        #expect(try await repository.loadAccounts().map(\.autopilotKeystrokeApproval) == [true])
    }
}
