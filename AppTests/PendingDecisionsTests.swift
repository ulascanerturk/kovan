import Foundation
import KovanCore
import Testing

@testable import Kovan

@Suite("Hooks that wait for an approval")
struct PendingDecisionsTests {
    private let session = SessionID()

    @Test("an answer for another request leaves the waiting hook alone")
    func otherRequest() {
        let table = PendingDecisions<String>()
        _ = table.register("hook-b", request: "b", for: session)

        guard case .otherRequest = table.take(for: session, request: "a") else {
            Issue.record("a request that is not the waiting one took the hook")
            return
        }
        guard case .taken(let entry) = table.take(for: session, request: "b") else {
            Issue.record("the hook of request b was lost")
            return
        }
        #expect(entry == "hook-b")
        guard case .none = table.take(for: session, request: "b") else {
            Issue.record("a hook answers once")
            return
        }
    }

    @Test("a newer request takes the table's place and hands back the older hook")
    func superseded() {
        let table = PendingDecisions<String>()
        #expect(table.register("hook-a", request: "a", for: session) == nil)
        #expect(table.register("hook-b", request: "b", for: session) == "hook-a")

        guard case .otherRequest = table.take(for: session, request: "a") else {
            Issue.record("the older request still found a hook")
            return
        }
    }

    @Test("a session that ended lets go of whatever waited, whatever request it was for")
    func ended() {
        let table = PendingDecisions<String>()
        _ = table.register("hook", request: "x", for: session)
        #expect(table.takeAny(for: session) == "hook")
        #expect(table.takeAny(for: session) == nil)
    }
}
