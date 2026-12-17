import KovanCore
import KovanTerminal
import os

/// Coalesces PTY activity reports: at most one is in flight, however many output batches or key
/// presses arrive. Safe to call from any thread.
final class ActivityRelay: Sendable {
    private let pending = OSAllocatedUnfairLock(initialState: false)
    private let target = OSAllocatedUnfairLock<(any ForegroundWatching)?>(initialState: nil)

    /// Sets the watcher that receives the reports.
    func attach(_ watcher: any ForegroundWatching) {
        target.withLock { $0 = watcher }
    }

    /// Reports that the PTY had input or output.
    func ping() {
        guard let watcher = target.withLock({ $0 }) else { return }
        let first = pending.withLock { flag in
            defer { flag = true }
            return !flag
        }
        guard first else { return }
        Task { [pending] in
            pending.withLock { $0 = false }
            await watcher.noteActivity()
        }
    }
}

extension SessionStore {
    /// Starts the foreground watcher of a freshly started process and keeps `foregroundProcess` current.
    func startWatchingForeground(_ runtime: SessionRuntime, _ process: any TerminalProcess, _ activity: ActivityRelay) {
        let watcher = process.watchForeground(mode: runtime.isVisible ? .active : .background)
        runtime.foregroundWatcher = watcher
        activity.attach(watcher)
        runtime.tasks.append(
            Task { [weak self, weak runtime] in
                for await change in watcher.changes {
                    guard let runtime, runtime.foregroundWatcher === watcher else { continue }
                    let hadCommand = runtime.foregroundProcess != nil
                    // An `ssh` command names the machine the explorer may list; read before the
                    // arguments are dropped.
                    // A remote machine's tab knows its machine from the profile (ADR-0035).
                    if runtime.meta.remoteHostID == nil {
                        self?.noteRemoteTarget(change.flatMap { SSHCommandLine.parse($0.arguments) }, of: runtime)
                    }
                    // The arguments served agent recognition only; they are not kept.
                    runtime.foregroundProcess = change.map {
                        var info = $0
                        info.arguments = []
                        return info
                    }
                    // A command left the foreground and the shell is back at its prompt: a hand-started
                    // agent whose end went unreported (the CLI was killed, the hook missed its budget) is
                    // gone. A first report of "no command" says nothing about an agent already adopted.
                    if hadCommand, change == nil, runtime.meta.accountID == nil, runtime.meta.agent != .none {
                        self?.apply(.sessionEnded(reason: nil), from: runtime.meta.agent, to: runtime.id)
                    }
                }
            }
        )
    }

    /// Ends the foreground watch of a process that has ended.
    func stopWatchingForeground(_ runtime: SessionRuntime) {
        let watcher = runtime.foregroundWatcher
        runtime.foregroundWatcher = nil
        runtime.foregroundProcess = nil
        noteRemoteTarget(nil, of: runtime)
        if let watcher { Task { await watcher.stop() } }
    }

    /// Sends the active session to the background while something else (an editor tab) fills the content
    /// area: it stops drawing and counts as not viewed, so attention marks and notifications apply to it.
    /// ``focus(_:)`` shows it again. A session shown beside the editor in a split stays on screen.
    public func conceal() {
        guard let runtime = activeSession, runtime.isVisible, !shownBeside.contains(runtime.id) else { return }
        runtime.isVisible = false
        setWatchMode(runtime)
        runtime.surface.isRenderingPaused = true
    }

    /// Makes the watcher scan at the pace that matches the visibility of the session.
    func setWatchMode(_ runtime: SessionRuntime) {
        guard let watcher = runtime.foregroundWatcher else { return }
        let mode: ForegroundWatchMode = runtime.isVisible ? .active : .background
        Task { await watcher.setMode(mode) }
    }
}
