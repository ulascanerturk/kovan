import Foundation
import KovanCore
import OSLog

/// A `SessionRepository` that batches `upsert` calls into one transaction per window.
///
/// SDD §8.2: UI state changes are written in batches behind a 250 ms debounce and flushed on quit. The window
/// opens with the first pending change and is not extended by later ones, so continuous updates can never starve
/// the write; updates to the same session inside a window coalesce to the latest value. Every other operation
/// first writes what is pending, which keeps reads and reorders consistent with earlier upserts.
public actor DebouncedSessionRepository: SessionRepository {
    /// The debounce window of SDD §8.2.
    public static let defaultInterval: Duration = .milliseconds(250)

    private static let logger = Logger(subsystem: "app.kovan", category: "persistence")

    private let base: GRDBSessionRepository
    private let interval: Duration
    private var pending: [SessionID: SessionMeta] = [:]
    private var timer: Task<Void, Never>?

    /// Number of batch transactions written so far.
    public private(set) var batchesWritten = 0

    /// Creates a debounced repository over an immediate one.
    public init(base: GRDBSessionRepository, interval: Duration = DebouncedSessionRepository.defaultInterval) {
        self.base = base
        self.interval = interval
    }

    /// Number of sessions waiting to be written.
    public var pendingCount: Int { pending.count }

    /// Returns every session after writing pending changes.
    public func loadSessions() async throws -> [SessionMeta] {
        try await flush()
        return try await base.loadSessions()
    }

    /// Queues a session; the latest value per session wins.
    public func upsert(_ session: SessionMeta) async throws {
        pending[session.id] = session
        if timer == nil {
            let interval = interval
            timer = Task { [weak self] in
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self?.timerFired()
            }
        }
    }

    /// Drops a pending change for the session and deletes it immediately.
    public func delete(_ id: SessionID) async throws {
        pending[id] = nil
        try await base.delete(id)
    }

    /// Writes pending changes, then reorders.
    public func reorder(_ ids: [SessionID], in group: GroupID) async throws {
        try await flush()
        try await base.reorder(ids, in: group)
    }

    /// Writes pending changes, then moves.
    public func move(_ id: SessionID, to group: GroupID, at index: Int) async throws {
        try await flush()
        try await base.move(id, to: group, at: index)
    }

    /// Writes every pending change now. Call it when the app quits.
    public func flush() async throws {
        timer?.cancel()
        timer = nil
        guard !pending.isEmpty else { return }
        let batch = Array(pending.values)
        pending = [:]
        batchesWritten += 1
        try await base.upsertAll(batch)
    }

    private func timerFired() async {
        timer = nil
        do {
            try await flush()
        } catch {
            // A failed background batch must not crash the app; the failing row is dropped, the rest is written.
            Self.logger.error("session batch write failed: \(String(describing: error), privacy: .private)")
        }
    }
}
