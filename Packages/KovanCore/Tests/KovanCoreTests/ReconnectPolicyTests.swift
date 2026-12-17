import Testing

@testable import KovanCore

@Suite("Reconnect policy")
struct ReconnectPolicyTests {
    private let policy = ReconnectPolicy.standard

    @Test("only ssh's own error status is a connection to try again")
    func status() {
        #expect(policy.shouldReconnect(exitCode: 255))
        #expect(!policy.shouldReconnect(exitCode: 0))
        #expect(!policy.shouldReconnect(exitCode: 1))
        #expect(!policy.shouldReconnect(exitCode: 130))
        #expect(!policy.shouldReconnect(exitCode: nil))
    }

    @Test("five attempts, after 2, 5, 15, 30 and 60 seconds; then no more")
    func delays() {
        #expect(policy.maxAttempts == 5)
        #expect((1...5).map { policy.delay(beforeAttempt: $0) } == [2, 5, 15, 30, 60])
        #expect(policy.delay(beforeAttempt: 6) == nil)
        #expect(policy.delay(beforeAttempt: 0) == nil)
    }

    @Test("a connection that stayed up for 30 seconds makes the attempts count from one again")
    func stable() {
        #expect(policy.attemptsCarried(3, afterUptime: 29.9) == 3)
        #expect(policy.attemptsCarried(3, afterUptime: 30) == 0)
        #expect(policy.attemptsCarried(0, afterUptime: 1) == 0)
    }
}
