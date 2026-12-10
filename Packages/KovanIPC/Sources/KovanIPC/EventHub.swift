import KovanCore
import os

/// Bounded per-session event buffers between the socket thread and the consumer.
///
/// The consumer pulls with ``next()``; sessions are served round-robin and the order within a
/// session is preserved. When a session buffer is full the oldest coalescable event is dropped,
/// or the oldest event when none is coalescable; a dropped event that asked for a decision is
/// answered `ask` so its hook does not wait for nothing.
final class EventHub: Sendable {
    private struct Waiter {
        var id: UInt64
        var continuation: CheckedContinuation<BridgeEvent?, Never>
    }

    private struct State {
        var queues: [SessionID: [BridgeEvent]] = [:]
        var ready: [SessionID] = []
        var waiters: [Waiter] = []
        var cancelledEarly: Set<UInt64> = []
        var nextWaiterID: UInt64 = 0
        var finished = false

        mutating func popNext() -> BridgeEvent? {
            guard let session = ready.first else { return nil }
            ready.removeFirst()
            guard var queue = queues[session], !queue.isEmpty else { return popNext() }
            let event = queue.removeFirst()
            if queue.isEmpty {
                queues[session] = nil
            } else {
                queues[session] = queue
                ready.append(session)
            }
            return event
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let limit: Int
    private let coalescable: Set<String>
    private let stats: BridgeStats

    init(limit: Int, coalescable: Set<String>, stats: BridgeStats) {
        self.limit = max(1, limit)
        self.coalescable = coalescable
        self.stats = stats
    }

    private struct Outcome {
        var refused = false
        var handOff: Waiter?
        var dropped: BridgeEvent?
        var droppedCoalescable = false
    }

    /// Adds an event; applies the overflow rule when the session buffer is full.
    func enqueue(_ event: BridgeEvent) {
        let outcome = state.withLock { state -> Outcome in
            var outcome = Outcome()
            if state.finished {
                outcome.refused = true
                return outcome
            }
            if !state.waiters.isEmpty {
                outcome.handOff = state.waiters.removeFirst()
                return outcome
            }
            var queue = state.queues[event.session] ?? []
            if queue.count >= limit {
                let index = queue.firstIndex { coalescable.contains($0.raw.event) }
                outcome.droppedCoalescable = index != nil
                outcome.dropped = queue.remove(at: index ?? 0)
            }
            if queue.isEmpty { state.ready.append(event.session) }
            queue.append(event)
            state.queues[event.session] = queue
            return outcome
        }
        if outcome.refused {
            _ = event.responder?.respond(.ask(reason: "Kovan: bridge stopped"))
            return
        }
        outcome.handOff?.continuation.resume(returning: event)
        if let dropped = outcome.dropped {
            stats.dropped(coalescable: outcome.droppedCoalescable)
            _ = dropped.responder?.respond(.ask(reason: "Kovan: event queue overflow"))
        }
    }

    /// Waits for the next event; `nil` once the hub is finished and drained or the task is cancelled.
    func next() async -> BridgeEvent? {
        let id = state.withLock { state -> UInt64 in
            state.nextWaiterID += 1
            return state.nextWaiterID
        }
        defer { state.withLock { _ = $0.cancelledEarly.remove(id) } }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<BridgeEvent?, Never>) in
                let ready = state.withLock { state -> BridgeEvent?? in
                    if state.cancelledEarly.contains(id) { return .some(nil) }
                    if let event = state.popNext() { return .some(event) }
                    if state.finished { return .some(nil) }
                    state.waiters.append(Waiter(id: id, continuation: continuation))
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        } onCancel: {
            let waiter = state.withLock { state -> Waiter? in
                guard let index = state.waiters.firstIndex(where: { $0.id == id }) else {
                    state.cancelledEarly.insert(id)
                    return nil
                }
                return state.waiters.remove(at: index)
            }
            waiter?.continuation.resume(returning: nil)
        }
    }

    /// Ends the stream: pending events stay readable, then ``next()`` returns `nil`.
    func finish() {
        let waiters = state.withLock { state -> [Waiter] in
            state.finished = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.continuation.resume(returning: nil) }
    }
}
