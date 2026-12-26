/// Polls `condition` on the main actor until it holds or `timeout` passes. For work that finishes on
/// its own time (a timer, a debounce, an observation update): a fixed sleep fails on a slow machine,
/// this returns as soon as the work is done. The limit is far above what a loaded CI runner needs: there the
/// tests share a busy main thread, and a field got the keyboard only after more than five seconds.
@MainActor
func eventually(timeout: Duration = .seconds(30), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
