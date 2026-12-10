import Testing

@testable import KovanCore

@Suite("Alternate screen signal in the reducer")
struct AlternateScreenSignalTests {
    @Test("the alternate screen signal changes nothing and has no side effect", arguments: SessionStatus.allCases)
    func inert(status: SessionStatus) {
        for active in [true, false] {
            let state = Fixtures.state(status)
            let (next, effects) = SessionStateMachine.reduce(
                state, .terminal(.alternateScreen(active)), Fixtures.visible)
            #expect(next == state)
            #expect(effects.isEmpty)
        }
    }
}
