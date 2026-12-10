import Foundation
import KovanCore
import KovanIPCWire

/// Why a line could not become a ``HookEventMessage``.
public enum MessageError: Error, Equatable, Sendable {
    /// Not valid JSON, or required fields are missing or have the wrong type.
    case malformed
    /// `v` is missing or not the supported schema version.
    case unsupportedVersion(Int?)
    /// `type` is not `hook_event`.
    case unsupportedType(String?)
}

/// A `hook_event` request (`kovan-hook` to Kovan), schema version 1.
///
/// The `payload` is the CLI's stdin JSON kept as the exact bytes found on the wire: it is never
/// decoded and re-encoded. When the CLI sent something that is not a JSON object or array, or
/// the hook had to truncate it, the payload is a JSON string literal instead.
public struct HookEventMessage: Sendable, Equatable {
    /// The session the event belongs to.
    public var session: SessionID
    /// The session token; compare with ``SessionRegistry``, never log it.
    public var token: String
    /// The agent name exactly as the hook sent it (for example `claude`).
    public var agent: String
    /// The CLI's own event name.
    public var event: String
    /// Process ID the hook claims for itself (the server uses the kernel's peer PID instead).
    public var pid: Int32?
    /// Process ID the hook claims for its parent.
    public var ppid: Int32?
    /// Unix time in seconds, as the hook saw it.
    public var timestamp: Double?
    /// Whether the hook waits for a `decision` response.
    public var wantsDecision: Bool
    /// The payload as raw JSON bytes.
    public var payload: Data

    /// Creates a message.
    public init(
        session: SessionID,
        token: String,
        agent: String,
        event: String,
        pid: Int32? = nil,
        ppid: Int32? = nil,
        timestamp: Double? = nil,
        wantsDecision: Bool = false,
        payload: Data = Data("{}".utf8)
    ) {
        self.session = session
        self.token = token
        self.agent = agent
        self.event = event
        self.pid = pid
        self.ppid = ppid
        self.timestamp = timestamp
        self.wantsDecision = wantsDecision
        self.payload = payload
    }

    /// The agent as a domain value: raw values and the short names the hook uses are understood.
    public var agentKind: AgentKind {
        switch agent {
        case "claude", "claude-code": .claudeCode
        case "codex": .codex
        case "gemini", "gemini-cli": .geminiCLI
        default: .generic
        }
    }

    /// Serialises the message as one JSON line including the terminator.
    public func encodedLine() -> Data {
        let request = WireHookRequest(
            session: session.raw.uuidString,
            token: token,
            agent: agent,
            event: event,
            pid: pid ?? 0,
            ppid: ppid ?? 0,
            timestampMillis: Int64(((timestamp ?? 0) * 1000).rounded()),
            wantsDecision: wantsDecision,
            payload: Array(payload)
        )
        return Data(WireEnvelope.hookEventLine(request))
    }

    /// Parses one line (without its terminator). Unknown fields are ignored.
    ///
    /// - Throws: ``MessageError`` describing why the line was rejected.
    public static func decode(line: Data) throws(MessageError) -> HookEventMessage {
        let fields: Fields
        do {
            fields = try JSONDecoder().decode(Fields.self, from: line)
        } catch {
            throw .malformed
        }
        guard fields.version == Wire.schemaVersion else { throw .unsupportedVersion(fields.version) }
        guard fields.type == Wire.hookEventType else { throw .unsupportedType(fields.type) }
        guard let sessionText = fields.session, let uuid = UUID(uuidString: sessionText),
            let token = fields.token, let agent = fields.agent, let event = fields.event
        else { throw .malformed }
        let payload = line.withUnsafeBytes { raw -> Data in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let range = WireJSON.valueRange(forTopLevelKey: "payload", in: bytes) else {
                return Data("null".utf8)
            }
            return Data(bytes[range])
        }
        return HookEventMessage(
            session: SessionID(raw: uuid),
            token: token,
            agent: agent,
            event: event,
            pid: fields.pid,
            ppid: fields.ppid,
            timestamp: fields.ts,
            wantsDecision: fields.wantsDecision ?? false,
            payload: payload
        )
    }

    private struct Fields: Decodable {
        var version: Int?
        var type: String?
        var session: String?
        var token: String?
        var agent: String?
        var event: String?
        var pid: Int32?
        var ppid: Int32?
        var ts: Double?
        var wantsDecision: Bool?

        enum CodingKeys: String, CodingKey {
            case version = "v"
            case type, session, token, agent, event, pid, ppid, ts, wantsDecision
        }
    }
}

extension HookEventMessage: CustomStringConvertible {
    /// Describes the message without its token and payload (prompts and secrets must not reach logs).
    public var description: String {
        "HookEventMessage(session: \(session.raw.uuidString), agent: \(agent), event: \(event))"
    }
}
