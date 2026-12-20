import Foundation
import KovanCore
import Observation

/// One terminal as an autopilot turn of the assistant sees it (ADR-0027, design §15.11).
public struct AutopilotTerminal: Sendable, Equatable {
    /// The short name the assistant uses for the terminal in its actions: `T1`, `T2`, …
    public var ref: String
    /// The tab's title.
    public var title: String
    /// The name of the tab group it is in.
    public var group: String?
    /// An agent's terminal, a plain shell, or a terminal connected to another machine.
    public var kind: AssistantContext.Kind
    /// The agent running in it, or nil for a shell.
    public var agent: AgentKind?
    /// The account the agent runs under.
    public var account: String?
    /// The agent's model.
    public var model: String?
    /// What the session is doing.
    public var status: SessionStatus
    /// Its working directory (`user@host:path` over ssh).
    public var directory: String
    /// Whether it is the tab in front.
    public var isFront: Bool
    /// Whether its group is paused (by the user or by its budget): the terminal is listed with its status only,
    /// without text, approval, verdict or queued-prompt flag, and no action reaches it.
    public var isPaused: Bool
    /// The tool approval the agent waits for.
    public var approval: ApprovalRequest?
    /// What the group's autopilot rules say about ``approval`` now (ADR-0036); nil without an approval or
    /// without a verdict. Information for the assistant: the verdict that counts is computed again when its
    /// `approve` action is applied.
    public var policy: PolicyVerdict?
    /// Whether a prompt waits for the agent's turn to end.
    public var hasQueuedPrompt: Bool
    /// The last lines of the terminal, when this turn reads them.
    public var text: String?
    /// Whether the beginning of ``text`` was cut off.
    public var isTruncated: Bool

    /// Creates a terminal.
    public init(
        ref: String, title: String, group: String? = nil, kind: AssistantContext.Kind = .agentTerminal,
        agent: AgentKind? = nil, account: String? = nil, model: String? = nil, status: SessionStatus,
        directory: String, isFront: Bool = false, isPaused: Bool = false, approval: ApprovalRequest? = nil,
        policy: PolicyVerdict? = nil,
        hasQueuedPrompt: Bool = false, text: String? = nil, isTruncated: Bool = false
    ) {
        self.ref = ref
        self.title = title
        self.group = group
        self.kind = kind
        self.agent = agent
        self.account = account
        self.model = model
        self.status = status
        self.directory = directory
        self.isFront = isFront
        self.isPaused = isPaused
        self.approval = approval
        self.policy = policy
        self.hasQueuedPrompt = hasQueuedPrompt
        self.text = text
        self.isTruncated = isTruncated
    }
}

/// What an autopilot turn carries besides the message: every terminal of the window, what happened in
/// them since the last turn and what became of the assistant's last actions.
public struct AutopilotBrief: Sendable, Equatable {
    /// Every terminal, in sidebar order.
    public var terminals: [AutopilotTerminal]
    /// What happened since the last turn, one line each, for the model.
    public var events: [String]
    /// What became of the actions of the last turn, one line each, for the model.
    public var results: [String]
    /// The user's standing instruction, for a turn Kovan started by itself; nil for the user's own turn.
    public var instruction: String?

    /// Creates a brief.
    public init(
        terminals: [AutopilotTerminal], events: [String] = [], results: [String] = [], instruction: String? = nil
    ) {
        self.terminals = terminals
        self.events = events
        self.results = results
        self.instruction = instruction
    }
}

/// Something in a terminal that wakes the autopilot.
struct AutopilotEvent: Equatable {
    /// What happened.
    enum Kind: Equatable {
        /// The agent waits for a tool approval.
        case approvalRequested
        /// The agent waits for the user's reply.
        case awaitingInput
        /// The agent's turn ended.
        case turnCompleted
        /// The agent's turn failed.
        case turnFailed
        /// The process ended.
        case exited

        /// What it is called in the model's input.
        var report: String {
            switch self {
            case .approvalRequested: "waits for a tool approval"
            case .awaitingInput: "waits for the user's reply"
            case .turnCompleted: "finished its turn and waits at its prompt"
            case .turnFailed: "its turn failed"
            case .exited: "its process ended"
            }
        }

        /// The String Catalog key of the transcript line.
        var noticeKey: String {
            switch self {
            case .approvalRequested: "assistant.autopilot.event.approval"
            case .awaitingInput: "assistant.autopilot.event.input"
            case .turnCompleted: "assistant.autopilot.event.completed"
            case .turnFailed: "assistant.autopilot.event.failed"
            case .exited: "assistant.autopilot.event.exited"
            }
        }
    }

    /// The session it happened in.
    let session: SessionID
    /// What happened.
    let kind: Kind
}

/// One thing the assistant asks Kovan to do in autopilot (design §15.11).
public enum AutopilotAction: Sendable, Equatable {
    /// Approve the tool call the agent in a terminal waits for.
    case approve(terminal: String)
    /// Refuse it.
    case deny(terminal: String)
    /// Type a prompt into the agent of a terminal.
    case send(terminal: String, text: String)
    /// Read more of a terminal in a follow-up turn.
    case read(terminal: String, lines: Int)
}

/// An assistant's answer in autopilot: the text for the user and the actions for Kovan.
public struct AutopilotReply: Sendable, Equatable {
    /// The info string of the fenced block that carries the actions.
    public static let blockTag = "kovan-actions"
    /// The most actions of one reply that are run.
    public static let maxActions = 12
    /// How many lines a `read` asks for when it names none, and the bounds of what it may name.
    public static let defaultReadLines = 300
    /// The fewest and the most lines a `read` gets.
    public static let readLines = 50...1000

    /// The answer without its action blocks.
    public var text: String
    /// The actions, in the order given.
    public var actions: [AutopilotAction]
    /// How many entries were not understood or came after the ``maxActions``-th.
    public var rejected: Int

    /// Creates a reply.
    public init(text: String, actions: [AutopilotAction] = [], rejected: Int = 0) {
        self.text = text
        self.actions = actions
        self.rejected = rejected
    }

    /// Reads an answer: every fenced block tagged ``blockTag`` holds a JSON array of actions (a single
    /// object, or an object with an `actions` array, is read too) and is taken out of the text. A block
    /// that does not parse counts as one rejected entry.
    public static func parse(_ reply: String) -> AutopilotReply {
        var kept: [Substring] = []
        var block: [Substring]?
        var blocks: [String] = []
        for line in reply.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if block != nil {
                if trimmed.hasPrefix("```") {
                    blocks.append(block?.joined(separator: "\n") ?? "")
                    block = nil
                } else {
                    block?.append(line)
                }
            } else if trimmed.hasPrefix("```"),
                trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == blockTag
            {
                block = []
            } else {
                kept.append(line)
            }
        }
        // A block the model did not close still counts.
        if let block { blocks.append(block.joined(separator: "\n")) }

        var result = AutopilotReply(text: tidy(kept.joined(separator: "\n")))
        for body in blocks {
            guard let entries = entries(in: body) else {
                result.rejected += 1
                continue
            }
            for entry in entries {
                guard let action = action(from: entry), result.actions.count < maxActions else {
                    result.rejected += 1
                    continue
                }
                result.actions.append(action)
            }
        }
        return result
    }

    /// The text with the gaps the removed blocks left closed.
    private static func tidy(_ text: String) -> String {
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            if isBlank, lines.last?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { continue }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The objects of a block's JSON, or nil when it is not JSON of a shape that holds actions.
    private static func entries(in body: String) -> [[String: Any]]? {
        guard let value = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return nil }
        if let list = value as? [Any] { return list.map { $0 as? [String: Any] ?? [:] } }
        guard let object = value as? [String: Any] else { return nil }
        if let list = object["actions"] as? [Any] { return list.map { $0 as? [String: Any] ?? [:] } }
        return [object]
    }

    /// One action from its JSON object, or nil when it names no known action or no terminal.
    private static func action(from entry: [String: Any]) -> AutopilotAction? {
        guard let name = (entry["action"] ?? entry["type"]) as? String,
            let terminal = reference(entry["terminal"] ?? entry["ref"])
        else { return nil }
        switch name.lowercased() {
        case "approve", "allow": return .approve(terminal: terminal)
        case "deny", "reject": return .deny(terminal: terminal)
        case "send":
            guard let text = entry["text"] as? String else { return nil }
            return .send(terminal: terminal, text: text)
        case "read":
            let asked = (entry["lines"] as? Int) ?? (entry["lines"] as? String).flatMap { Int($0) }
            let lines = min(max(asked ?? defaultReadLines, readLines.lowerBound), readLines.upperBound)
            return .read(terminal: terminal, lines: lines)
        default: return nil
        }
    }

    /// A terminal's short name as written by the model: `T3`, `t3` or the bare number.
    private static func reference(_ value: Any?) -> String? {
        if let number = value as? Int { return "T\(number)" }
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces).uppercased(), !text.isEmpty else {
            return nil
        }
        let digits = text.hasPrefix("T") ? String(text.dropFirst()) : text
        return Int(digits).map { "T\($0)" }
    }
}

/// Why the autopilot went off (ADR-0027 "duraklatma, durdurma ve bütçe"); each reason has its own line in the
/// transcript.
public enum AutopilotStopReason: String, Sendable {
    /// The user stopped it: the chip, "stop all" (menu, palette, shortcut).
    case userStopped
    /// The window-wide limit of automatic turns was reached.
    case turnLimit
    /// Automatic turns failed several times in a row.
    case repeatedFailures
    /// The assistant was connected to another account.
    case accountChanged
    /// The conversation was cleared.
    case newConversation
}

/// Why the autopilot is paused in a tab group.
public enum AutopilotPauseReason: String, Sendable {
    /// The user paused the group.
    case user
    /// The group's budget of automatic turns is used up.
    case turnBudget
    /// The group's time budget is over.
    case timeBudget
}

/// What the sidebar says about a group while the autopilot is on.
public enum AutopilotGroupStatus: Equatable, Sendable {
    /// The autopilot is paused in the group.
    case paused(AutopilotPauseReason)
    /// A request the rules left to the user still waits in the group.
    case waitingForUser(PolicyRule)
}

/// An approval the rules left to the user: it counts only while its session still waits on that request.
struct HeldApproval: Equatable, Sendable {
    let request: String
    let rule: PolicyRule
}

/// The assistant's autopilot (ADR-0027, design §15.11): while it is on, the assistant reads every
/// terminal, answers the approvals agents wait for and types prompts into them, by the instruction the
/// user gave. Off by default and never stored: each launch starts with it off.
@MainActor
@Observable
public final class AssistantAutopilot {
    /// The most turns Kovan starts by itself after one message of the user.
    public static let maxAutomaticTurns = 100
    /// How many automatic turns may fail in a row before the autopilot turns itself off.
    public static let maxFailures = 3
    /// The longest prompt the assistant may type into an agent, in characters.
    public static let maxPromptLength = 8000

    /// Whether the autopilot is on.
    public internal(set) var isOn = false
    /// The user's last message while it was on: what automatic turns act by. Nil until one was sent.
    public internal(set) var instruction: String?
    /// How many turns Kovan started by itself since the user's last message.
    public internal(set) var automaticTurns = 0
    /// Why it went off the last time; cleared when it is turned on.
    public internal(set) var lastStop: AutopilotStopReason?
    /// The groups it is paused in, and why. A user's pause outlives turning the autopilot off and on within the
    /// launch; a budget pause does not.
    public internal(set) var pauses: [GroupID: AutopilotPauseReason] = [:]
    /// The approvals the rules left to the user, by session.
    var held: [SessionID: HeldApproval] = [:]
    /// The automatic turns that carried an event or a read of a group since the user's last message (or since the
    /// group was resumed).
    @ObservationIgnored var groupTurns: [GroupID: Int] = [:]
    /// When the budget of a group started when that is not the user's last message: the moment it was resumed.
    @ObservationIgnored var groupStarts: [GroupID: Date] = [:]
    /// When the user's last message was sent.
    @ObservationIgnored var messageStart: Date?
    /// The clock the budgets are measured with.
    @ObservationIgnored var now: () -> Date = Date.init

    /// How long events are gathered before a turn runs, so that several at once make one turn.
    @ObservationIgnored var gatherDelay: Duration = .seconds(2)
    /// What happened in the terminals since the last turn.
    @ObservationIgnored var events: [AutopilotEvent] = []
    /// What became of the last actions, for the model's next turn.
    @ObservationIgnored var results: [String] = []
    /// The terminals the assistant asked to read more of, with the lines asked for.
    @ObservationIgnored var reads: [SessionID: Int] = [:]
    /// How many automatic turns failed in a row.
    @ObservationIgnored var failures = 0
    /// Changes whenever the autopilot is turned on or off: an answer of an older generation runs no action.
    @ObservationIgnored var generation = 0
    /// The task that waits to start the next automatic turn.
    @ObservationIgnored var wake: Task<Void, Never>?
    /// The number behind each session's short name; stable for the launch.
    @ObservationIgnored private var numbers: [SessionID: Int] = [:]

    /// Creates an autopilot that is off.
    public init() {}

    /// The short name of a session in the assistant's input and actions.
    func ref(for id: SessionID) -> String {
        if let number = numbers[id] { return "T\(number)" }
        let number = (numbers.values.max() ?? 0) + 1
        numbers[id] = number
        return "T\(number)"
    }

    /// The session a short name stands for.
    func session(for ref: String) -> SessionID? {
        numbers.first { "T\($0.value)" == ref }?.key
    }

    /// The seconds since the budget of a group started.
    func elapsed(in group: GroupID) -> TimeInterval {
        guard let start = groupStarts[group] ?? messageStart else { return 0 }
        return max(0, now().timeIntervalSince(start))
    }

    /// Forgets everything that waited for a turn.
    func clearPending() {
        wake?.cancel()
        wake = nil
        events = []
        results = []
        reads = [:]
        failures = 0
    }
}
