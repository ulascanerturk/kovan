import Foundation

/// One row of the autopilot's decision log: metadata only (ADR-0036 item 11, design §8.2 `autopilot_decision`).
///
/// There is no field that could carry a command, a path, terminal output, a prompt, the assistant's text, a group,
/// tab or account name, or a directory: only internal identifiers, enum values, the rule's identifier and the tool's
/// name as the CLI reported it (cut to ``maxToolNameLength`` characters). Adding a field here is a design change:
/// the persistence tests compare the table's columns with the design.
public struct AutopilotDecisionRecord: Codable, Sendable, Hashable {
    /// How long a row is kept: 30 days.
    public static let retention: TimeInterval = 30 * 24 * 60 * 60
    /// The longest tool name stored, in characters.
    public static let maxToolNameLength = 80

    /// What the rules said.
    public enum Verdict: String, Codable, Sendable, CaseIterable {
        /// The rules let the autopilot approve.
        case allow
        /// The request stays with the user.
        case ask
        /// The `unrestricted` rule set: the model decided, the rules only report a shadow.
        case unrestricted
    }

    /// Who decided.
    public enum Decider: String, Codable, Sendable, CaseIterable {
        /// The rules, by leaving the request to the user.
        case policy
        /// The assistant, applied because the rules allowed it (or the rule set was `unrestricted`).
        case assistant
        /// The user, on the card.
        case user
    }

    /// What became of the request.
    public enum Outcome: String, Codable, Sendable, CaseIterable {
        /// Approved.
        case approved
        /// Denied.
        case denied
        /// Left waiting for the user.
        case leftWaiting
        /// The decision could not be delivered to the agent.
        case undelivered
        /// A newer request took its place.
        case superseded
    }

    /// When the decision was made.
    public var timestamp: Date
    /// The session, by its internal identifier.
    public var sessionID: SessionID
    /// The tab group, by its internal identifier.
    public var groupID: GroupID
    /// The agent kind.
    public var agent: AgentKind
    /// The tool's name as the CLI reported it, without control characters, at most 80 characters.
    public var toolName: String
    /// The tool's kind.
    public var toolKind: ToolKind
    /// The rule behind the verdict.
    public var rule: PolicyRule
    /// ``AutopilotPolicy/version`` at the time.
    public var policyVersion: Int
    /// What the rules said.
    public var verdict: Verdict
    /// Only for `unrestricted`: the rule `safeDevelopment` would have given.
    public var shadowRule: PolicyRule?
    /// Only for `unrestricted`: whether the shadow was an approval.
    public var shadowAllows: Bool?
    /// Who decided.
    public var decidedBy: Decider
    /// What became of the request.
    public var outcome: Outcome

    /// Creates a record; the tool name is cleaned and cut.
    public init(
        timestamp: Date, sessionID: SessionID, groupID: GroupID, agent: AgentKind, toolName: String,
        toolKind: ToolKind, rule: PolicyRule, policyVersion: Int = AutopilotPolicy.version, verdict: Verdict,
        shadowRule: PolicyRule? = nil, shadowAllows: Bool? = nil, decidedBy: Decider, outcome: Outcome
    ) {
        self.timestamp = timestamp
        self.sessionID = sessionID
        self.groupID = groupID
        self.agent = agent
        self.toolName = Self.cleanedToolName(toolName)
        self.toolKind = toolKind
        self.rule = rule
        self.policyVersion = policyVersion
        self.verdict = verdict
        self.shadowRule = shadowRule
        self.shadowAllows = shadowAllows
        self.decidedBy = decidedBy
        self.outcome = outcome
    }

    /// Creates a record from the evaluator's verdict, so that the verdict, the rule and the shadow cannot be mixed
    /// up: `allow` and `ask` carry their rule and no shadow; `unrestricted` carries `free.model-decides` and the
    /// shadow's rule and whether the shadow allowed.
    public init(
        timestamp: Date, sessionID: SessionID, groupID: GroupID, agent: AgentKind, toolName: String,
        toolKind: ToolKind, policyVerdict: PolicyVerdict, policyVersion: Int = AutopilotPolicy.version,
        decidedBy: Decider, outcome: Outcome
    ) {
        let verdict: Verdict
        var shadowRule: PolicyRule?
        var shadowAllows: Bool?
        switch policyVerdict {
        case .allow: verdict = .allow
        case .ask: verdict = .ask
        case .unrestricted(let shadow):
            verdict = .unrestricted
            shadowRule = shadow.rule
            shadowAllows = shadow.isAllow
        }
        self.init(
            timestamp: timestamp, sessionID: sessionID, groupID: groupID, agent: agent, toolName: toolName,
            toolKind: toolKind, rule: policyVerdict.rule, policyVersion: policyVersion, verdict: verdict,
            shadowRule: shadowRule, shadowAllows: shadowAllows, decidedBy: decidedBy, outcome: outcome)
    }

    /// A tool name as the log stores it: control characters (line breaks included) removed, then cut to
    /// ``maxToolNameLength`` characters.
    public static func cleanedToolName(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars where scalar.properties.generalCategory != .control {
            scalars.append(scalar)
        }
        return String(String(scalars).prefix(maxToolNameLength))
    }
}
