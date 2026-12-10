import Foundation

/// The status of an agent session inferred from when its terminal writes and when the user types
/// (sdd 12.2, "Çıktı etkinliğinden sezgi").
///
/// Agent CLIs animate a "working" indicator while a turn runs, so their terminal writes all the time,
/// and fall silent while they wait. Hooks may never arrive (an untrusted folder, a managed setting, a
/// Codex hook nobody trusted yet), so this is the fallback. Only timestamps are kept, never what was
/// written; the clock comes from the caller. The result goes to the reducer as `.inferred`, where hook
/// events still win.
public struct AgentActivityInference: Sendable, Equatable {
    /// The width of one time slice.
    public static let slice: TimeInterval = 0.5
    /// How many consecutive complete slices with output make the session busy.
    public static let busySlices = 3
    /// How long without any output ends a turn (or the start-up).
    public static let quietPeriod: TimeInterval = 3
    /// Output this soon after a key press is the echo of typing, not work.
    public static let echoWindow: TimeInterval = 0.25

    private var outputSlices: Set<Int64> = []
    private var inputSlices: Set<Int64> = []
    private var lastInputAt: Date?
    /// When the terminal last wrote anything, echo included.
    public private(set) var lastOutputAt: Date?

    /// Creates an inference that has seen nothing yet.
    public init() {}

    /// The terminal wrote something at `date`.
    public mutating func noteOutput(at date: Date) {
        lastOutputAt = date
        if let lastInputAt, date.timeIntervalSince(lastInputAt) <= Self.echoWindow { return }
        outputSlices.insert(Self.index(of: date))
        prune(before: Self.index(of: date))
    }

    /// The user typed or pasted something at `date`.
    public mutating func noteInput(at date: Date) {
        lastInputAt = date
        inputSlices.insert(Self.index(of: date))
        prune(before: Self.index(of: date))
    }

    /// The agent event the activity points at for a session in `status`, or nil when it says nothing new.
    public func evaluate(status: SessionStatus, now: Date) -> AgentEvent? {
        let current = Self.index(of: now)
        let recent = (1...Self.busySlices).map { current - Int64($0) }
        let isBusy = recent.allSatisfy { outputSlices.contains($0) && !inputSlices.contains($0) }
        let isQuiet = lastOutputAt.map { now.timeIntervalSince($0) >= Self.quietPeriod } ?? false
        switch status {
        case .starting:
            if isBusy { return .promptSubmitted(text: "") }
            return isQuiet ? .sessionStarted(agentSessionID: nil, model: nil, source: .startup) : nil
        case .idle, .completed, .failed, .awaitingInput:
            return isBusy ? .promptSubmitted(text: "") : nil
        case .running:
            return isQuiet ? .turnCompleted : nil
        case .awaitingApproval, .exited:
            // An approval is the hooks' to resolve; an ended session takes nothing.
            return nil
        }
    }

    private static func index(of date: Date) -> Int64 {
        Int64((date.timeIntervalSinceReferenceDate / slice).rounded(.down))
    }

    /// Keeps only the slices the next evaluations can look at. Output arrives in many small batches,
    /// so the sets are filtered only once they have grown.
    private mutating func prune(before index: Int64) {
        guard outputSlices.count + inputSlices.count > 16 else { return }
        let oldest = index - Int64(Self.busySlices) - 2
        outputSlices = outputSlices.filter { $0 >= oldest }
        inputSlices = inputSlices.filter { $0 >= oldest }
    }
}
