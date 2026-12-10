import Foundation
import KovanCore
import KovanIPCWire

/// What Kovan tells the CLI about a permission request.
public enum HookDecision: String, Codable, Sendable, CaseIterable {
    /// Let the call run.
    case allow
    /// Refuse the call.
    case deny
    /// Hand the question back to the CLI's own prompt.
    case ask
}

/// How long an `allow` decision applies.
public enum DecisionScope: String, Codable, Sendable, CaseIterable {
    /// This call only.
    case once
    /// The rest of the session.
    case session
}

/// A `decision` response (Kovan to `kovan-hook`), schema version 1.
///
/// `stdout` is an additive optional field: the exact text the agent CLI expects on the hook's
/// stdout for this decision, produced by the adapter. `kovan-hook` writes it verbatim and knows
/// nothing about CLI formats.
public struct DecisionMessage: Codable, Sendable, Equatable {
    /// The schema version.
    public var version: Int
    /// Always `decision`.
    public var type: String
    /// The verdict.
    public var decision: HookDecision
    /// How long it applies.
    public var scope: DecisionScope
    /// A short human-readable reason.
    public var reason: String?
    /// Text for the hook to print on stdout, verbatim.
    public var stdout: String?

    private enum CodingKeys: String, CodingKey {
        case version = "v"
        case type, decision, scope, reason, stdout
    }

    /// Creates a decision.
    public init(
        decision: HookDecision,
        scope: DecisionScope = .once,
        reason: String? = nil,
        stdout: String? = nil
    ) {
        self.version = Wire.schemaVersion
        self.type = Wire.decisionType
        self.decision = decision
        self.scope = scope
        self.reason = reason
        self.stdout = stdout
    }

    /// Creates the decision matching the user's answer on the approval card.
    public init(approval: ApprovalDecision, reason: String? = nil, stdout: String? = nil) {
        switch approval {
        case .allowOnce: self.init(decision: .allow, scope: .once, reason: reason, stdout: stdout)
        case .allowForSession: self.init(decision: .allow, scope: .session, reason: reason, stdout: stdout)
        case .deny: self.init(decision: .deny, scope: .once, reason: reason, stdout: stdout)
        }
    }

    /// The answer used when nobody decided in time: the CLI shows its own prompt.
    public static func ask(reason: String? = nil) -> DecisionMessage {
        DecisionMessage(decision: .ask, scope: .once, reason: reason)
    }

    /// Serialises the message as one JSON line including the terminator.
    public func encodedLine() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(Wire.lineTerminator)
        return data
    }

    /// Parses one line (without its terminator); the version is checked.
    ///
    /// - Throws: ``MessageError`` describing why the line was rejected.
    public static func decode(line: Data) throws(MessageError) -> DecisionMessage {
        let message: DecisionMessage
        do {
            message = try JSONDecoder().decode(DecisionMessage.self, from: line)
        } catch {
            throw .malformed
        }
        guard message.version == Wire.schemaVersion else { throw .unsupportedVersion(message.version) }
        guard message.type == Wire.decisionType else { throw .unsupportedType(message.type) }
        return message
    }
}
