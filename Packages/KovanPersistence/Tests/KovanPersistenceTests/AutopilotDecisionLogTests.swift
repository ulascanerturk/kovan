import Foundation
import GRDB
import KovanCore
import Testing

@testable import KovanPersistence

/// Rows for the decision log tests.
enum DecisionFixtures {
    static let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    static func record(
        at time: Date = epoch, group: GroupID = GroupID(), session: SessionID = SessionID(), toolName: String = "Bash",
        verdict: PolicyVerdict = .allow(.listedCommand), decidedBy: AutopilotDecisionRecord.Decider = .assistant,
        outcome: AutopilotDecisionRecord.Outcome = .approved
    ) -> AutopilotDecisionRecord {
        AutopilotDecisionRecord(
            timestamp: time, sessionID: session, groupID: group, agent: .claudeCode, toolName: toolName,
            toolKind: .shell, policyVerdict: verdict, decidedBy: decidedBy, outcome: outcome)
    }
}

@Suite("Autopilot decision log")
struct AutopilotDecisionLogTests {
    private func makeLog() throws -> (GRDBAutopilotDecisionLog, KovanDatabase) {
        let database = try KovanDatabase.inMemory()
        return (GRDBAutopilotDecisionLog(database: database), database)
    }

    @Test("the table has exactly the designed columns, in order, and the time index")
    func columns() throws {
        let (_, database) = try makeLog()
        let columns = try database.writer.read { db in try db.columns(in: "autopilot_decision").map(\.name) }
        #expect(columns == AutopilotDecisionColumns.all)
        let foreignKeys = try database.writer.read { db in try db.foreignKeys(on: "autopilot_decision") }
        #expect(foreignKeys.isEmpty)
        let indexes = try database.writer.read { db in try db.indexes(on: "autopilot_decision").map(\.name) }
        #expect(indexes == ["idx_autopilot_decision_ts"])
    }

    @Test("append and read: newest first, every field survives")
    func appendAndRead() async throws {
        let (log, _) = try makeLog()
        let old = DecisionFixtures.record(at: DecisionFixtures.epoch)
        let middle = DecisionFixtures.record(
            at: DecisionFixtures.epoch + 10, verdict: .unrestricted(shadow: .ask(.scriptChanged)))
        let new = DecisionFixtures.record(
            at: DecisionFixtures.epoch + 20, toolName: "Edit", verdict: .ask(.unmatched), decidedBy: .policy,
            outcome: .leftWaiting)
        for record in [middle, old, new] { try await log.append(record) }
        #expect(try await log.count() == 3)
        let read = try await log.records()
        #expect(read == [new, middle, old])
        #expect(
            read[1].shadowRule == .scriptChanged && read[1].shadowAllows == false && read[1].verdict == .unrestricted)
        #expect(read[0].shadowRule == nil && read[0].shadowAllows == nil)
    }

    @Test("rows of one second come back in the order they were written, newest first")
    func sameSecond() async throws {
        let (log, _) = try makeLog()
        let rows = (0..<5).map { DecisionFixtures.record(toolName: "tool-\($0)") }
        for row in rows { try await log.append(row) }
        #expect(try await log.records().map(\.toolName) == ["tool-4", "tool-3", "tool-2", "tool-1", "tool-0"])
    }

    @Test("a tool name is cleaned and cut when stored, even if the record was built by decoding")
    func toolNameStored() async throws {
        let (log, _) = try makeLog()
        var record = DecisionFixtures.record()
        record.toolName = "A\nB" + String(repeating: "x", count: 200)
        try await log.append(record)
        let stored = try #require(try await log.records().first)
        #expect(stored.toolName.count == 80 && !stored.toolName.contains("\n") && stored.toolName.hasPrefix("AB"))
    }

    @Test("deleteAll empties the table")
    func deleteAll() async throws {
        let (log, _) = try makeLog()
        for _ in 0..<3 { try await log.append(DecisionFixtures.record()) }
        try await log.deleteAll()
        #expect(try await log.count() == 0)
        #expect(try await log.records().isEmpty)
    }

    @Test("purge removes only the older rows and returns their number")
    func purge() async throws {
        let (log, _) = try makeLog()
        let cutoff = DecisionFixtures.epoch
        for offset in [-100.0, -1, 0, 1, 100] {
            try await log.append(DecisionFixtures.record(at: cutoff + offset))
        }
        #expect(try await log.purge(olderThan: cutoff) == 2, "the row at the cutoff itself stays")
        #expect(try await log.count() == 3)
        #expect(try await log.records().map(\.timestamp).min() == cutoff)
        #expect(try await log.purge(olderThan: cutoff) == 0)
        let retention = AutopilotDecisionRecord.retention
        #expect(retention == 30 * 24 * 3600)
    }

    @Test("a row of a group and a session that no longer exist still reads and counts")
    func noForeignKeys() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let log = GRDBAutopilotDecisionLog(database: seeded.database)
        let session = Fixtures.session(in: seeded.group.id)
        try await GRDBSessionRepository(database: seeded.database).upsert(session)
        try await log.append(DecisionFixtures.record(group: seeded.group.id, session: session.id))
        try await GRDBSessionRepository(database: seeded.database).delete(session.id)
        try await GRDBWorkspaceRepository(database: seeded.database).deleteGroup(seeded.group.id)
        #expect(try await log.count() == 1)
        #expect(try await log.records().map(\.groupID) == [seeded.group.id])
    }

    @Test(
        "a row with a value this version does not know is skipped on read and still counted",
        arguments: ["rule_id", "verdict", "decided_by", "outcome", "tool_kind", "agent", "shadow_rule_id"])
    func unknownValue(column: String) async throws {
        let (log, database) = try makeLog()
        try await log.append(
            DecisionFixtures.record(at: DecisionFixtures.epoch, verdict: .unrestricted(shadow: .allow(.readInProject))))
        try await log.append(DecisionFixtures.record(at: DecisionFixtures.epoch + 5))
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE autopilot_decision SET \(column) = 'from-a-newer-version' WHERE ts = ?",
                arguments: [DecisionFixtures.epoch.timeIntervalSince1970])
        }
        #expect(try await log.count() == 2)
        #expect(try await log.records().count == 1)
        #expect(
            try await log.purge(olderThan: DecisionFixtures.epoch + 1) == 1, "unreadable rows are purged like the rest")
        #expect(try await log.count() == 1)
    }

    @Test("two appends from concurrent tasks both land")
    func concurrentAppends() async throws {
        let (log, _) = try makeLog()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask { try? await log.append(DecisionFixtures.record(toolName: "t\(index)")) }
            }
        }
        #expect(try await log.count() == 40)
        #expect(Set(try await log.records().map(\.toolName)).count == 40)
    }
}
