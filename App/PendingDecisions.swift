import KovanCore
import KovanUI
import os

/// The approval requests whose hooks wait for an answer, one per session, each bound to the id Kovan gave the
/// request when it was received. An answer names the request it is meant for and is refused when the hook that
/// waits belongs to another one: the card, the autopilot and the timers all hold ids, and none of them may
/// answer a request they did not see.
struct PendingDecisions<Entry: Sendable>: Sendable {
    /// What looking up a waiting request found.
    enum Lookup: Sendable {
        /// Nothing waits for the session.
        case none
        /// Something waits, for another request.
        case otherRequest
        /// The entry of the request; it has been taken out of the table.
        case taken(Entry)
    }

    private let table = OSAllocatedUnfairLock(initialState: [SessionID: (request: String, entry: Entry)]())

    /// Records the hook that waits for `request`; returns the one it replaces, which the caller lets go.
    func register(_ entry: Entry, request: String, for session: SessionID) -> Entry? {
        table.withLock { $0.updateValue((request, entry), forKey: session)?.entry }
    }

    /// Takes the waiting hook out when it belongs to `request`.
    func take(for session: SessionID, request: String) -> Lookup {
        table.withLock { table in
            guard let waiting = table[session] else { return .none }
            guard waiting.request == request else { return .otherRequest }
            table[session] = nil
            return .taken(waiting.entry)
        }
    }

    /// Takes whatever waits for the session, whatever request it is for (the session ended).
    func takeAny(for session: SessionID) -> Entry? {
        table.withLock { $0.removeValue(forKey: session)?.entry }
    }
}
