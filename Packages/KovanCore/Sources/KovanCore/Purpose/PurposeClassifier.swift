import Foundation

/// The rule-based, local and deterministic purpose classifier of sdd §13.
///
/// It keeps only per-class scores and a few counters. Prompt text is processed in memory and never
/// stored; no network or model is involved. The result changes only through the hysteresis of §13.3:
/// scores decay by ``decay`` on every new prompt, a challenger must lead the current class by ``margin``,
/// and at least ``minEvents`` classified events must have passed since the last change.
///
/// The starting purpose is a default, not a decision: the first automatic change of a session is exempt from
/// the ``minEvents`` condition (the ``margin`` still applies), so that a session opened with "write the tests"
/// shows the Test icon within 2 seconds (sdd §24.1). Every later change waits for ``minEvents``.
public struct PurposeClassifier: Sendable, Equatable {
    /// Factor applied to all scores when a new prompt arrives.
    public static let decay = 0.85
    /// The lead a challenger needs over the current class to replace it.
    public static let margin = 1.5
    /// Classified events required since the last change before the next change.
    public static let minEvents = 2

    /// Accumulated score per class.
    public private(set) var scores: [Purpose: Double]
    /// The class shown on the tab icon.
    public private(set) var current: Purpose
    /// Whether the classifier or the user decides.
    public private(set) var source: PurposeSource
    /// Classified events since the last change (prompts and tool calls).
    public private(set) var eventsSinceChange: Int
    /// The agent in the session; a plain shell is certainly `shell` and never reclassified.
    public private(set) var agent: AgentKind
    private var toolCallCount: Int
    private var wroteFile: Bool
    /// Whether the purpose has been decided (changed automatically, or restored as non-default); until then
    /// the starting purpose is only a default and the first change is exempt from ``minEvents``.
    private var hasDecided: Bool

    /// Creates a classifier at its initial purpose: `code` when an agent is present, `shell` for a plain shell.
    /// - Parameters:
    ///   - agent: the agent in the session.
    ///   - purpose: a stored purpose to resume from; defaults to the initial purpose.
    ///   - source: a stored source to resume from.
    public init(agent: AgentKind, purpose: Purpose? = nil, source: PurposeSource = .automatic) {
        self.agent = agent
        self.current = purpose ?? Self.initialPurpose(for: agent)
        self.source = source
        self.scores = [:]
        self.eventsSinceChange = 0
        self.toolCallCount = 0
        self.wroteFile = false
        self.hasDecided = purpose.map { $0 != Self.initialPurpose(for: agent) } ?? false
    }

    /// The purpose a session starts with: `code` with an agent, `shell` without.
    public static func initialPurpose(for agent: AgentKind) -> Purpose {
        agent == .none ? .shell : .code
    }

    /// Whether the purpose is certain: a plain shell is `shell` and is never reclassified.
    public var isCertain: Bool { agent == .none && source == .automatic }

    // MARK: Inputs

    /// Classifies an agent event. Only `promptSubmitted` and `toolWillRun` carry signal; others are ignored.
    /// - Returns: the new purpose when this event changed it, otherwise nil.
    @discardableResult
    public mutating func ingest(_ event: AgentEvent) -> Purpose? {
        switch event {
        case .promptSubmitted(let text):
            return apply(PurposeSignals.contribution(forPrompt: text), isNewPrompt: true, countsAsEvent: true)
        case .toolWillRun(let name, let input, _):
            let contribution = PurposeSignals.contribution(
                forTool: name, input: input, toolIndex: toolCallCount, wroteBefore: wroteFile)
            toolCallCount += 1
            wroteFile = wroteFile || PurposeSignals.isWriteTool(name)
            return apply(contribution, isNewPrompt: false, countsAsEvent: true)
        default:
            return nil
        }
    }

    /// Classifies the launch command (for example `["codex", "write tests for the parser"]`).
    ///
    /// The executable and option flags are skipped; the remaining words count as keywords. This is not an
    /// event for the hysteresis counter.
    @discardableResult
    public mutating func ingest(launchCommand: [String]) -> Purpose? {
        let words = launchCommand.dropFirst().filter { !$0.hasPrefix("-") }.joined(separator: " ")
        return apply(PurposeSignals.contribution(forPrompt: words), isNewPrompt: false, countsAsEvent: false)
    }

    /// Classifies the git branch by its prefix. This is not an event for the hysteresis counter.
    @discardableResult
    public mutating func ingest(gitBranch: String) -> Purpose? {
        apply(PurposeSignals.contribution(forBranch: gitBranch), isNewPrompt: false, countsAsEvent: false)
    }

    /// The agent in the session changed (an agent was started inside a plain shell, or ended).
    ///
    /// Scores are kept. Leaving the plain shell moves to `code`; falling back to a plain shell moves to `shell`.
    /// A manual choice is never touched.
    /// - Returns: the new purpose when it changed.
    @discardableResult
    public mutating func agentChanged(to newAgent: AgentKind) -> Purpose? {
        let wasShell = agent == .none
        agent = newAgent
        guard source == .automatic, wasShell != (newAgent == .none) else { return nil }
        return move(to: newAgent == .none ? .shell : (topScoring() ?? .code))
    }

    // MARK: Manual override

    /// The user chose a purpose: `source` becomes `.manual` and automatic changes stop. Scores are kept.
    public mutating func choose(_ purpose: Purpose) {
        source = .manual
        current = purpose
        eventsSinceChange = 0
    }

    /// The user returned to automatic: the kept scores are re-evaluated at once, without waiting for margin or events.
    /// - Returns: the new purpose when it changed.
    @discardableResult
    public mutating func returnToAutomatic() -> Purpose? {
        source = .automatic
        let target = agent == .none ? Purpose.shell : (topScoring() ?? Self.initialPurpose(for: agent))
        return move(to: target)
    }

    // MARK: Algorithm

    private mutating func apply(_ contribution: [Purpose: Double], isNewPrompt: Bool, countsAsEvent: Bool) -> Purpose? {
        guard source == .automatic, agent != .none else { return nil }
        if isNewPrompt { scores = scores.mapValues { $0 * Self.decay } }
        for (purpose, weight) in contribution { scores[purpose, default: 0] += weight }
        if countsAsEvent { eventsSinceChange += 1 }

        guard let best = leader(), best != current else { return nil }
        let lead = scores[best, default: 0] - scores[current, default: 0]
        guard lead >= Self.margin, !hasDecided || eventsSinceChange >= Self.minEvents else { return nil }
        hasDecided = true
        return move(to: best)
    }

    /// The class with the highest score; a tie goes to the current class, so only a strictly higher score
    /// can challenge it. Never depends on dictionary ordering.
    private func leader() -> Purpose? {
        var best = current
        for purpose in Purpose.allCases where scores[purpose, default: 0] > scores[best, default: 0] {
            best = purpose
        }
        return best
    }

    /// The class with the highest positive score; a tie goes to the earlier case of ``Purpose``.
    private func topScoring() -> Purpose? {
        var best: Purpose?
        var bestScore = 0.0
        for purpose in Purpose.allCases where scores[purpose, default: 0] > bestScore {
            best = purpose
            bestScore = scores[purpose, default: 0]
        }
        return best
    }

    private mutating func move(to purpose: Purpose) -> Purpose? {
        eventsSinceChange = 0
        guard purpose != current else { return nil }
        current = purpose
        return purpose
    }
}
