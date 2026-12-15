import Testing
import os

@testable import KovanTerminal

/// Sending input must leave the stored input handler as it is: a handler that grows with every key
/// press ends in a stack overflow in a tab that has been used for long enough.
@Suite("Engine channels: input handler")
struct EngineChannelsTests {
    /// Where the stack is when the handler runs.
    private static func stackAddress() -> UInt {
        var marker = 0
        return withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
    }

    @Test("the handler is called at the same stack depth however much input was sent before")
    func handlerDoesNotGrow() {
        let channels = EngineChannels()
        let depths = OSAllocatedUnfairLock(initialState: [UInt]())
        channels.setInputHandler { _ in
            let depth = Self.stackAddress()
            depths.withLock { $0.append(depth) }
        }

        for _ in 0..<2_000 { channels.sendInput([0x61]) }

        let seen = depths.withLock { $0 }
        #expect(seen.count == 2_000)
        #expect(Set(seen).count == 1, "the handler was reached through \(Set(seen).count) different stack depths")
    }

    @Test("a handler that took 100,000 inputs is replaced and released without recursion")
    func longLivedHandlerIsReplaced() {
        let channels = EngineChannels()
        let count = OSAllocatedUnfairLock(initialState: 0)
        channels.setInputHandler { _ in count.withLock { $0 += 1 } }

        for _ in 0..<100_000 { channels.sendInput([0x61]) }
        #expect(count.withLock { $0 } == 100_000)

        // What restarting a session in its tab does.
        let replaced = OSAllocatedUnfairLock(initialState: 0)
        channels.setInputHandler { _ in replaced.withLock { $0 += 1 } }
        channels.sendInput([0x62])
        #expect(replaced.withLock { $0 } == 1)
        #expect(count.withLock { $0 } == 100_000)
    }
}
