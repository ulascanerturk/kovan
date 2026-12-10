/// Polls `condition` on the main actor until it holds or `timeout` passes. For work that finishes on
/// its own time (a timer, a debounce, an observation update): a fixed sleep fails on a slow machine,
/// this returns as soon as the work is done.
@MainActor
func eventually(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
