import Foundation
import KovanCore

/// How long a ``ForegroundProcessWatcher`` waits before it looks, once there has been activity.
public struct WatchIntervals: Sendable, Equatable {
    /// The delay before a scan while the session is on screen.
    public var active: Duration
    /// The delay before a scan while the session is in the background.
    public var background: Duration

    /// The design values: 500 ms for the active session, 2 s for the others.
    public static let standard = WatchIntervals(active: .milliseconds(500), background: .seconds(2))

    /// Creates a pair of intervals.
    public init(active: Duration, background: Duration) {
        self.active = active
        self.background = background
    }
}

/// How urgently a foreground watcher scans.
public enum ForegroundWatchMode: Sendable, Equatable {
    /// The session is visible: scan after ``WatchIntervals/active``.
    case active
    /// The session is hidden: scan after ``WatchIntervals/background``.
    case background
}

/// What the UI layer needs of a foreground process watcher, without knowing the PTY types.
public protocol ForegroundWatching: AnyObject, Sendable {
    /// Foreground changes: the first element is the foreground at the first scan, afterwards an element
    /// arrives only when it differs from the previous one. `nil` means no foreground process (the shell is
    /// in the foreground, or nothing could be determined). Finishes after ``stop()``. Single consumer.
    var changes: AsyncStream<ProcessInfoSnapshot?> { get }
    /// Reports PTY input or output; schedules a throttled scan unless one is already pending.
    func noteActivity() async
    /// Switches between the active (500 ms) and the background (2 s) interval.
    func setMode(_ mode: ForegroundWatchMode) async
    /// Ends the watch and finishes ``changes``.
    func stop() async
}

/// Reports changes of the foreground process of one PTY, driven by the PTY's own activity.
///
/// Nothing runs while the PTY is quiet: no timer and no task exist until the caller reports input or output
/// with ``noteActivity()``. That starts one delayed scan (500 ms or 2 s, see ``WatchIntervals``); further
/// activity during the delay is folded into it, and activity after a scan schedules the next one. A scan
/// that follows the last activity always happens, so the end of a command (the shell prompt being drawn)
/// is observed. ``stop()`` ends everything.
public actor ForegroundProcessWatcher: ForegroundWatching {
    /// How urgently the session is watched.
    public typealias Mode = ForegroundWatchMode

    /// Foreground changes. The first element is the foreground at the first scan; afterwards an element is
    /// delivered only when the foreground process (pid or name) differs from the previous one. `nil` means no
    /// foreground process could be determined. The stream finishes after ``stop()`` or when the child ended.
    public nonisolated let changes: AsyncStream<ProcessInfoSnapshot?>

    private let continuation: AsyncStream<ProcessInfoSnapshot?>.Continuation
    private let intervals: WatchIntervals
    private let lookup: @Sendable () -> ProcessInfoSnapshot?
    private let isAlive: @Sendable () -> Bool
    private var mode: Mode
    private var pending = false
    private var stopped = false
    private var scanTask: Task<Void, Never>?
    private var last: ProcessInfoSnapshot??

    /// Creates a watcher for `handle`. It does not scan until ``noteActivity()`` is called.
    public init(handle: PTYHandle, mode: Mode = .active, intervals: WatchIntervals = .standard) {
        self.init(
            mode: mode,
            intervals: intervals,
            lookup: { ProcessInspector.foreground(of: handle) },
            isAlive: { handle.exit == nil }
        )
    }

    init(
        mode: Mode,
        intervals: WatchIntervals,
        lookup: @escaping @Sendable () -> ProcessInfoSnapshot?,
        isAlive: @escaping @Sendable () -> Bool
    ) {
        (changes, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(16))
        self.mode = mode
        self.intervals = intervals
        self.lookup = lookup
        self.isAlive = isAlive
    }

    /// Whether a scan is currently scheduled or running. False when idle and after ``stop()``.
    public var isScanning: Bool {
        scanTask != nil
    }

    /// Reports that the PTY had input or output; schedules a scan unless one is already scheduled.
    public func noteActivity() {
        guard !stopped else { return }
        pending = true
        guard scanTask == nil else { return }
        scanTask = Task { await self.run() }
    }

    /// Switches between the active and the background interval; takes effect at the next scan.
    public func setMode(_ newMode: ForegroundWatchMode) {
        mode = newMode
    }

    /// Ends the watch: cancels a scheduled scan and finishes ``changes``. Nothing runs afterwards.
    public func stop() {
        guard !stopped else { return }
        stopped = true
        scanTask?.cancel()
        scanTask = nil
        continuation.finish()
    }

    private func run() async {
        while pending, !stopped {
            let delay = mode == .active ? intervals.active : intervals.background
            do { try await Task.sleep(for: delay) } catch { return }
            guard !stopped else { return }
            pending = false
            scan()
        }
        scanTask = nil
    }

    private func scan() {
        let current = lookup()
        let unchanged = last.map { $0?.pid == current?.pid && $0?.name == current?.name } ?? false
        if !unchanged {
            last = .some(current)
            continuation.yield(current)
        }
        if !isAlive() { stop() }
    }
}
