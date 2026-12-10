import Foundation
import GRDB
import KovanCore
import Testing

@testable import KovanPersistence

@Suite("Debounced session writes")
struct DebounceTests {
    @Test("N updates inside the window coalesce into one batch with the latest values")
    func coalesces() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let debounced = DebouncedSessionRepository(
            base: GRDBSessionRepository(database: seeded.database), interval: .seconds(60))
        var session = Fixtures.session(in: seeded.group.id)
        for index in 0..<20 {
            session.title = "update-\(index)"
            try await debounced.upsert(session)
        }
        #expect(await debounced.pendingCount == 1)
        #expect(await debounced.batchesWritten == 0)
        #expect(try await Fixtures.count(seeded.database, "session") == 0)

        try await debounced.flush()
        #expect(await debounced.batchesWritten == 1)
        #expect(await debounced.pendingCount == 0)
        let stored = try await GRDBSessionRepository(database: seeded.database).loadSessions()
        #expect(stored.map(\.title) == ["update-19"])
    }

    @Test("flush persists pending sessions and a second flush writes nothing")
    func flushPersists() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let debounced = DebouncedSessionRepository(
            base: GRDBSessionRepository(database: seeded.database), interval: .seconds(60))
        for index in 0..<3 { try await debounced.upsert(Fixtures.session(in: seeded.group.id, sortIndex: index)) }
        try await debounced.flush()
        try await debounced.flush()
        #expect(try await Fixtures.count(seeded.database, "session") == 3)
        #expect(await debounced.batchesWritten == 1)
    }

    @Test("the timer writes the batch by itself after the interval")
    func timerFires() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let debounced = DebouncedSessionRepository(
            base: GRDBSessionRepository(database: seeded.database), interval: .milliseconds(40))
        try await debounced.upsert(Fixtures.session(in: seeded.group.id))
        try await debounced.upsert(Fixtures.session(in: seeded.group.id))
        for _ in 0..<100 where await debounced.batchesWritten == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await debounced.batchesWritten == 1)
        #expect(try await Fixtures.count(seeded.database, "session") == 2)
    }

    @Test("reads see pending writes and delete drops a pending upsert")
    func readYourWrites() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let debounced = DebouncedSessionRepository(
            base: GRDBSessionRepository(database: seeded.database), interval: .seconds(60))
        let kept = Fixtures.session(in: seeded.group.id, title: "kept")
        let dropped = Fixtures.session(in: seeded.group.id, title: "dropped", sortIndex: 1)
        try await debounced.upsert(kept)
        try await debounced.upsert(dropped)
        try await debounced.delete(dropped.id)
        #expect(try await debounced.loadSessions().map(\.title) == ["kept"])
    }

    @Test("a pending session whose group vanished does not block the others")
    func failureIsolation() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let debounced = DebouncedSessionRepository(
            base: GRDBSessionRepository(database: seeded.database), interval: .seconds(60))
        try await debounced.upsert(Fixtures.session(in: GroupID(), title: "orphan"))
        try await debounced.upsert(Fixtures.session(in: seeded.group.id, title: "fine"))
        await #expect(throws: DatabaseError.self) { try await debounced.flush() }
        #expect(try await GRDBSessionRepository(database: seeded.database).loadSessions().map(\.title) == ["fine"])
    }

    @Test("pending data survives a reopen once flushed")
    func reopenAfterFlush() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("kovan.sqlite")
        let database = try KovanDatabase(fileURL: url)
        let workspaces = GRDBWorkspaceRepository(database: database)
        let workspace = try await workspaces.loadDefaultWorkspace()
        let group = TabGroup(id: GroupID(), name: "g")
        try await workspaces.saveGroup(group, in: workspace.id)
        let debounced = DebouncedSessionRepository(
            base: GRDBSessionRepository(database: database), interval: .seconds(60))
        let session = Fixtures.session(in: group.id)
        try await debounced.upsert(session)
        try await debounced.flush()
        try database.close()

        let reopened = try KovanDatabase(fileURL: url)
        #expect(try await GRDBSessionRepository(database: reopened).loadSessions() == [session])
        #expect(try await GRDBWorkspaceRepository(database: reopened).loadDefaultWorkspace() == workspace)
    }
}

@Suite("Agent event retention")
struct RetentionTests {
    private func makeLog(
        _ seeded: Fixtures.Seeded, limit: Int = AgentEventRetention.maxEventsPerSession,
        sanitizer: @escaping @Sendable (String) -> String = { $0 }
    ) -> GRDBAgentEventLog {
        GRDBAgentEventLog(database: seeded.database, sanitizer: sanitizer, retentionLimit: limit)
    }

    private func record(_ session: SessionID, _ index: Int, summary: String? = nil, payload: String? = nil)
        -> AgentEventRecord
    {
        AgentEventRecord(
            sessionID: session, timestamp: Fixtures.epoch.addingTimeInterval(Double(index)), kind: "toolDidRun",
            toolName: "Bash", summary: summary ?? "event \(index)", debugPayloadJSON: payload)
    }

    @Test("keeps the newest 500 events per session, oldest dropped first")
    func keepsLastFiveHundred() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let session = Fixtures.session(in: seeded.group.id)
        let other = Fixtures.session(in: seeded.group.id, sortIndex: 1)
        let sessions = GRDBSessionRepository(database: seeded.database)
        try await sessions.upsert(session)
        try await sessions.upsert(other)
        let log = makeLog(seeded)
        for index in 0..<510 { try await log.append(record(session.id, index)) }
        for index in 0..<3 { try await log.append(record(other.id, index)) }

        let kept = try await log.recent(for: session.id, limit: 1000)
        #expect(kept.count == 500)
        #expect(kept.first?.summary == "event 10")
        #expect(kept.last?.summary == "event 509")
        #expect(try await log.recent(for: other.id, limit: 1000).count == 3)
    }

    @Test("recent returns the latest events oldest first and honours the limit")
    func recentOrder() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let session = Fixtures.session(in: seeded.group.id)
        try await GRDBSessionRepository(database: seeded.database).upsert(session)
        let log = makeLog(seeded)
        for index in 0..<5 { try await log.append(record(session.id, index)) }
        #expect(try await log.recent(for: session.id, limit: 2).map(\.summary) == ["event 3", "event 4"])
    }

    @Test("prune applies a lowered limit")
    func pruneExplicit() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let session = Fixtures.session(in: seeded.group.id)
        try await GRDBSessionRepository(database: seeded.database).upsert(session)
        let log = makeLog(seeded, limit: 4)
        for index in 0..<10 { try await log.append(record(session.id, index)) }
        try await log.prune(session: session.id)
        #expect(try await log.recent(for: session.id, limit: 100).map(\.summary) == (6..<10).map { "event \($0)" })
    }

    @Test("summary is masked first, then cut to 120 characters")
    func summarySanitized() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let session = Fixtures.session(in: seeded.group.id)
        try await GRDBSessionRepository(database: seeded.database).upsert(session)
        let log = makeLog(seeded, sanitizer: { $0.replacingOccurrences(of: "SECRET", with: "[masked]") })
        try await log.append(record(session.id, 0, summary: "SECRET " + String(repeating: "x", count: 300)))
        let summary = try #require(try await log.recent(for: session.id, limit: 1).first?.summary)
        #expect(summary.count == 120)
        #expect(summary.hasPrefix("[masked] x"))
        #expect(!summary.contains("SECRET"))
    }

    @Test("payload is dropped unless debug mode is on, and expires after 24 hours")
    func debugPayload() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let session = Fixtures.session(in: seeded.group.id)
        try await GRDBSessionRepository(database: seeded.database).upsert(session)
        let log = makeLog(seeded)

        try await log.append(record(session.id, 0, payload: "{\"a\":1}"))
        try await log.setDebugMode(enabled: true, now: Fixtures.epoch)
        try await log.append(record(session.id, 1, payload: "{\"a\":2}"))
        try await log.append(record(session.id, 86_399, payload: "{\"a\":3}"))
        let during = try await log.recent(for: session.id, limit: 10).map(\.debugPayloadJSON)
        #expect(during == [nil, "{\"a\":2}", "{\"a\":3}"])

        // At the 24 hour mark debug mode ends itself: the new payload is dropped and stored ones are cleared.
        try await log.append(record(session.id, 86_400, payload: "{\"a\":4}"))
        let after = try await log.recent(for: session.id, limit: 10).map(\.debugPayloadJSON)
        #expect(after == [nil, nil, nil, nil])
    }

    @Test("switching debug mode off clears stored payloads")
    func debugOffClears() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let session = Fixtures.session(in: seeded.group.id)
        try await GRDBSessionRepository(database: seeded.database).upsert(session)
        let log = makeLog(seeded)
        try await log.setDebugMode(enabled: true, now: Fixtures.epoch)
        try await log.append(record(session.id, 1, payload: "{}"))
        try await log.setDebugMode(enabled: false, now: Fixtures.epoch)
        #expect(try await log.recent(for: session.id, limit: 10).map(\.debugPayloadJSON) == [nil])
    }
}
