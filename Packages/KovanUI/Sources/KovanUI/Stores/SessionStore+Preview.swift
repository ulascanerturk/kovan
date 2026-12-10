import Foundation
import KovanCore
import KovanTerminal

extension SessionStore {
    /// Adds a session that has no child process and shows a canned transcript.
    ///
    /// For previews, snapshot tests and the demo workspace only: it lets every window region be
    /// rendered with realistic content without starting agents.
    @discardableResult
    public func addPreviewSession(_ meta: SessionMeta, transcript: String = "") -> SessionRuntime {
        let runtime = makeRuntime(meta)
        if !transcript.isEmpty {
            runtime.engine.feed(Array(transcript.replacingOccurrences(of: "\n", with: "\r\n").utf8))
        }
        return runtime
    }
}

/// A stand-in process of the demo workspace: it accepts input and drops it, and never ends.
final class PreviewProcess: TerminalProcess {
    let processID: Int32 = 0
    var exit: PTYExit? { nil }

    func write(_ bytes: [UInt8]) {}

    func resize(_ size: TerminalSize) {}

    func foregroundProcess() -> ProcessInfoSnapshot? { nil }

    var hasRunningChildren: Bool { false }

    func watchForeground(mode: ForegroundWatchMode) -> any ForegroundWatching { IdleForegroundWatcher() }
}

/// A watcher that never reports anything.
final class IdleForegroundWatcher: ForegroundWatching {
    let changes = AsyncStream<ProcessInfoSnapshot?> { _ in }

    func noteActivity() async {}

    func setMode(_ mode: ForegroundWatchMode) async {}

    func stop() async {}
}

extension SessionRuntime {
    /// Lets a preview session behave as if a process were listening (the composer is enabled).
    func attachPreviewProcess() {
        process = PreviewProcess()
    }
}
