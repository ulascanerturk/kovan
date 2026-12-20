import AppKit
import Foundation
import KovanAgents
import KovanCore
import KovanTerminal
import os

@testable import KovanUI

/// A terminal process that records what is written to it.
final class FakeProcess: TerminalProcess {
    let processID: Int32 = 4242
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var exit: PTYExit?
        var written: [UInt8] = []
        var sizes: [TerminalSize] = []
    }

    var exit: PTYExit? { state.withLock { $0.exit } }
    var written: [UInt8] { state.withLock { $0.written } }
    var sizes: [TerminalSize] { state.withLock { $0.sizes } }

    func write(_ bytes: [UInt8]) {
        state.withLock { $0.written.append(contentsOf: bytes) }
    }

    func resize(_ size: TerminalSize) {
        state.withLock { $0.sizes.append(size) }
    }

    func markExited(_ exit: PTYExit) {
        state.withLock { $0.exit = exit }
    }

    let watcher = FakeForegroundWatcher()

    func foregroundProcess() -> ProcessInfoSnapshot? { watcher.current }

    var hasRunningChildren: Bool { watcher.current != nil }

    func watchForeground(mode: ForegroundWatchMode) -> any ForegroundWatching {
        watcher.started(mode)
        return watcher
    }
}

/// A foreground watcher the test drives: it records the mode and the activity reports and replays
/// the foreground the test sets.
final class FakeForegroundWatcher: ForegroundWatching {
    let changes: AsyncStream<ProcessInfoSnapshot?>
    private let continuation: AsyncStream<ProcessInfoSnapshot?>.Continuation
    private let state = OSAllocatedUnfairLock(
        initialState: (current: ProcessInfoSnapshot?.none, modes: [ForegroundWatchMode](), activity: 0, stopped: false))

    init() {
        (changes, continuation) = AsyncStream.makeStream()
    }

    var current: ProcessInfoSnapshot? { state.withLock { $0.current } }
    /// Every mode the watcher was started or switched to, in order.
    var modes: [ForegroundWatchMode] { state.withLock { $0.modes } }
    var activityCount: Int { state.withLock { $0.activity } }
    var isStopped: Bool { state.withLock { $0.stopped } }

    func started(_ mode: ForegroundWatchMode) {
        state.withLock { $0.modes.append(mode) }
    }

    /// Pretends the foreground process changed (nil: the shell is in the foreground again).
    func setForeground(_ info: ProcessInfoSnapshot?) {
        state.withLock { $0.current = info }
        continuation.yield(info)
    }

    func noteActivity() async {
        state.withLock { $0.activity += 1 }
    }

    func setMode(_ mode: ForegroundWatchMode) async {
        state.withLock { $0.modes.append(mode) }
    }

    func stop() async {
        state.withLock { $0.stopped = true }
        continuation.finish()
    }
}

/// A host that starts fake processes and lets a test play their output and exit.
final class FakeHost: TerminalHosting {
    private struct Entry {
        let spec: SpawnSpec
        let process: FakeProcess
        let onOutput: @Sendable ([UInt8]) -> Void
        let onExit: @Sendable (PTYExit) -> Void
    }

    private let entries = OSAllocatedUnfairLock(initialState: [Entry]())
    private let stopped = OSAllocatedUnfairLock(initialState: [Int]())

    var specs: [SpawnSpec] { entries.withLock { $0.map(\.spec) } }
    var processes: [FakeProcess] { entries.withLock { $0.map(\.process) } }
    var stopCount: Int { stopped.withLock { $0.count } }

    func start(
        _ spec: SpawnSpec,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) async throws -> any TerminalProcess {
        let process = FakeProcess()
        entries.withLock { $0.append(Entry(spec: spec, process: process, onOutput: onOutput, onExit: onExit)) }
        return process
    }

    func stop(_ process: any TerminalProcess, grace: Duration) async {
        guard let index = entries.withLock({ $0.firstIndex { $0.process === process } }) else { return }
        stopped.withLock { $0.append(index) }
        exit(index, .signaled(signal: 1))
    }

    func output(_ index: Int, _ text: String) {
        entries.withLock { $0[index] }.onOutput(Array(text.utf8))
    }

    func exit(_ index: Int, _ exit: PTYExit) {
        let entry = entries.withLock { $0[index] }
        entry.process.markExited(exit)
        entry.onExit(exit)
    }
}

/// An engine whose streams are driven by the test.
final class FakeEngine: TerminalEngine {
    let signals: AsyncStream<TerminalSignal>
    let sizeChanges: AsyncStream<TerminalSize>
    private let signalContinuation: AsyncStream<TerminalSignal>.Continuation
    private let sizeContinuation: AsyncStream<TerminalSize>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())
    @MainActor private let fakeSurface: FakeSurface

    private struct State {
        var fed: [UInt8] = []
        var inputHandler: (@Sendable ([UInt8]) -> Void)?
        var bufferLines: [String] = []
    }

    @MainActor
    init() {
        fakeSurface = FakeSurface()
        (signals, signalContinuation) = AsyncStream.makeStream()
        (sizeChanges, sizeContinuation) = AsyncStream.makeStream()
    }

    var fedText: String { String(bytes: state.withLock { $0.fed }, encoding: .utf8) ?? "" }

    func feed(_ bytes: [UInt8]) {
        state.withLock { $0.fed.append(contentsOf: bytes) }
    }

    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void) {
        state.withLock { $0.inputHandler = handler }
    }

    func emit(_ signal: TerminalSignal) {
        signalContinuation.yield(signal)
    }

    func emit(_ size: TerminalSize) {
        sizeContinuation.yield(size)
    }

    func type(_ text: String) {
        state.withLock { $0.inputHandler }?(Array(text.utf8))
    }

    /// Bracketed paste, like the real engine's when the program asked for it.
    @MainActor func encodePaste(_ text: String) -> [UInt8] {
        Array("\u{1b}[200~".utf8) + Array(text.utf8) + Array("\u{1b}[201~".utf8)
    }

    func snapshot(rows: Range<Int>) async -> GridSnapshot {
        GridSnapshot(size: .standard, firstRow: rows.lowerBound, lines: [])
    }

    func bufferText(lastLines: Int) async -> [String] {
        Array(state.withLock { $0.bufferLines }.suffix(max(lastLines, 0)))
    }

    /// Sets what ``bufferText(lastLines:)`` reads, as if the program had printed it.
    func setBuffer(_ lines: [String]) {
        state.withLock { $0.bufferLines = lines }
    }

    @MainActor func makeSurface() -> any TerminalSurface { fakeSurface }
}

@MainActor
final class FakeSurface: TerminalSurface {
    let view = NSView()
    var isRenderingPaused = false
    var appearance: TerminalAppearance?

    func apply(_ appearance: TerminalAppearance) {
        self.appearance = appearance
    }

    /// The find commands the surface was given, in order.
    private(set) var findActions: [TerminalFindAction] = []

    func requestImmediateFrame() {}

    func focus() {}

    func performFind(_ action: TerminalFindAction) {
        findActions.append(action)
    }
}

/// A store wired to fakes, with a clock the test moves.
@MainActor
struct StoreFixture {
    let host = FakeHost()
    let engines = EngineBox()
    let clock = ClockBox()
    let agents = AgentRecorder()
    let appActivity = AppActivityBox()
    /// Holds the waits before reconnect attempts until the test lets them go.
    let reconnectGate = SleepGate()
    let model: AppModel

    /// - Parameter modelSwitch: the adapter's answer to "how does this agent change its model".
    /// - Parameter gitBranch: the branch of a directory, standing in for reading `.git/HEAD`.
    /// - Parameter sendDecision: whether a hook took a decision, standing in for the event bridge.
    /// - Parameter approvalKeystrokes: the keys an agent's CLI takes at its own approval prompt.
    init(
        modelSwitch: @escaping @Sendable (AgentKind, ModelRef) -> ModelSwitchStrategy = { _, _ in .unsupported },
        gitBranch: @escaping @Sendable (URL) -> String? = { _ in nil },
        sendDecision: @escaping @Sendable (SessionID, ApprovalDecision, String) -> DecisionDelivery = { _, _, _ in
            .noWaitingHook
        },
        approvalKeystrokes: @escaping @Sendable (AgentKind, ApprovalDecision) -> [UInt8]? = { _, _ in nil }
    ) {
        let engines = engines
        let clock = clock
        let agents = agents
        let appActivity = appActivity
        let reconnectGate = reconnectGate
        let dependencies = SessionDependencies(
            host: host,
            makeEngine: { engines.make() },
            shellSpec: { _, directory in
                SpawnSpec(executable: "/bin/zsh", argv0: "-zsh", workingDirectory: directory, environment: [:])
            },
            agentSpec: { request in try agents.spec(for: request) },
            processStarted: { session, pid in agents.note(.started(session, pid)) },
            sessionEnded: { session in agents.note(.ended(session)) },
            sendDecision: sendDecision,
            approvalKeystrokes: approvalKeystrokes,
            appearance: TerminalTheme.dark,
            now: { clock.now },
            isAppActive: { appActivity.isActive },
            modelSwitchStrategy: modelSwitch,
            gitBranch: gitBranch,
            reconnectSleep: { await reconnectGate.sleep($0) }
        )
        model = AppModel(
            workspace: WorkspaceStore(),
            sessions: SessionStore(dependencies: dependencies),
            accounts: AccountStore()
        )
    }

    /// Lets the tasks that consume the engine's streams run.
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
final class EngineBox {
    private(set) var engines: [FakeEngine] = []

    func make() -> FakeEngine {
        let engine = FakeEngine()
        engines.append(engine)
        return engine
    }
}

final class ClockBox: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { value.withLock { $0 } }

    func advance(_ seconds: TimeInterval) {
        value.withLock { $0 = $0.addingTimeInterval(seconds) }
    }
}

/// Records what the store asks of the agent launcher and tells it about session lifecycles.
final class AgentRecorder: Sendable {
    enum Note: Equatable {
        case started(SessionID, Int32)
        case ended(SessionID)
    }

    struct Failure: Error, Equatable {}

    private struct State {
        var requests: [AgentLaunchRequest] = []
        var notes: [Note] = []
        var fails = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requests: [AgentLaunchRequest] { state.withLock { $0.requests } }
    var notes: [Note] { state.withLock { $0.notes } }

    func failNextLaunch() {
        state.withLock { $0.fails = true }
    }

    func note(_ note: Note) {
        state.withLock { $0.notes.append(note) }
    }

    func spec(for request: AgentLaunchRequest) throws -> SpawnSpec {
        let fails = state.withLock { state in
            state.requests.append(request)
            return state.fails
        }
        if fails { throw Failure() }
        return SpawnSpec(
            executable: "/bin/zsh", argv0: "-zsh", arguments: ["-i", "-c", "exec claude"],
            workingDirectory: request.workingDirectory, environment: [:])
    }
}

/// Whether the app counts as frontmost; the test flips it to move between the columns of the
/// notification matrix.
@MainActor
final class AppActivityBox {
    var isActive = true
}

/// A notifier that records what the service asked of the operating system.
@MainActor
final class RecordingNotifier: SystemNotifying {
    private(set) var posted: [SystemNotification] = []
    private(set) var dockBadge = 0
    private(set) var soundCount = 0
    var onActivate: (@MainActor (SessionID) -> Void)?

    func post(_ notification: SystemNotification) { posted.append(notification) }
    func setDockBadge(_ count: Int) { dockBadge = count }
    func playAttentionSound() { soundCount += 1 }

    /// The user clicks a notification.
    func click(_ id: SessionID) { onActivate?(id) }
}

/// A wait the test ends: every `sleep` stays asleep until ``release()`` — or until its task is cancelled.
final class SleepGate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (durations: [Duration](), released: 0))

    /// Every wait that was asked for, in order.
    var durations: [Duration] { state.withLock { $0.durations } }

    func sleep(_ duration: Duration) async {
        let index = state.withLock { state in
            state.durations.append(duration)
            return state.durations.count
        }
        while !Task.isCancelled, state.withLock({ $0.released < index }) {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Ends every wait asked for so far.
    func release() {
        state.withLock { $0.released = $0.durations.count }
    }
}
