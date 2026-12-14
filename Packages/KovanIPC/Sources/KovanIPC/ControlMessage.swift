import Foundation
import KovanCore
import KovanIPCWire

/// A `control` request (the `kovan` CLI to Kovan), schema version 1 — design §11.5.
public struct ControlRequest: Sendable, Equatable {
    /// The session the caller runs in (`KOVAN_SESSION_ID`).
    public var session: SessionID
    /// The session token (`KOVAN_TOKEN`); compare with ``SessionRegistry``, never log it.
    public var token: String
    /// The command's wire name.
    public var command: String
    /// The command's arguments: text or flags.
    public var arguments: [String: ControlValue]

    /// Creates a request.
    public init(session: SessionID, token: String, command: String, arguments: [String: ControlValue] = [:]) {
        self.session = session
        self.token = token
        self.command = command
        self.arguments = arguments
    }

    /// Serialises the request as one JSON line including the terminator.
    public func encodedLine() -> Data {
        let object: [String: Any] = [
            "v": Wire.schemaVersion, "type": Wire.controlType, "session": session.raw.uuidString, "token": token,
            "command": command, "args": arguments.mapValues(ControlWire.json),
        ]
        return ControlWire.line(object)
    }

    /// Parses one line (without its terminator). Unknown fields are ignored.
    ///
    /// - Throws: ``MessageError`` describing why the line was rejected.
    public static func decode(line: Data) throws(MessageError) -> ControlRequest {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { throw .malformed }
        let version = object["v"] as? Int
        guard version == Wire.schemaVersion else { throw .unsupportedVersion(version) }
        let type = object["type"] as? String
        guard type == Wire.controlType else { throw .unsupportedType(type) }
        guard let sessionText = object["session"] as? String, let uuid = UUID(uuidString: sessionText),
            let token = object["token"] as? String, let command = object["command"] as? String
        else { throw .malformed }
        var arguments: [String: ControlValue] = [:]
        if let raw = object["args"] {
            guard let fields = raw as? [String: Any] else { throw .malformed }
            for (key, value) in fields {
                guard let parsed = ControlWire.value(value) else { throw .malformed }
                arguments[key] = parsed
            }
        }
        return ControlRequest(session: SessionID(raw: uuid), token: token, command: command, arguments: arguments)
    }

    /// The command the request names, or why it cannot be one.
    public func parsedCommand() -> Result<ControlCommand, ControlRejection> {
        ControlCommandParser.parse(command, arguments)
    }
}

/// Why a request's command or arguments were refused before reaching the app.
public struct ControlRejection: Error, Sendable, Equatable {
    /// The error code sent back.
    public var code: ControlError
    /// A short explanation in English, for the CLI's stderr.
    public var message: String

    /// Creates a rejection.
    public init(_ code: ControlError, _ message: String) {
        self.code = code
        self.message = message
    }
}

/// Turns a command name and its arguments into a ``ControlCommand``.
enum ControlCommandParser {
    static func parse(_ name: String, _ arguments: [String: ControlValue]) -> Result<ControlCommand, ControlRejection> {
        do {
            switch name {
            case "new": return .success(.newTab(try newTab(arguments)))
            case "notify":
                guard let body = try text("body", arguments), !body.isEmpty else {
                    throw ControlRejection(.badRequest, "notify needs a message")
                }
                return .success(.notify(title: try text("title", arguments), body: body))
            case "purpose":
                guard let value = try text("purpose", arguments) else {
                    throw ControlRejection(.badRequest, "purpose needs a purpose or auto")
                }
                if value == "auto" { return .success(.purpose(nil)) }
                guard let purpose = Purpose(rawValue: value) else {
                    throw ControlRejection(.badRequest, "unknown purpose \(value)")
                }
                return .success(.purpose(purpose))
            case "status": return .success(.status)
            case "browser": return .success(.browser(try browser(arguments)))
            default: return .failure(ControlRejection(.unknownCommand, "unknown command"))
            }
        } catch let rejection as ControlRejection {
            return .failure(rejection)
        } catch {
            return .failure(ControlRejection(.badRequest, "bad arguments"))
        }
    }

    private static func newTab(_ arguments: [String: ControlValue]) throws -> NewTabRequest {
        var request = NewTabRequest(
            profile: try text("profile", arguments), model: try text("model", arguments),
            workingDirectory: try text("cwd", arguments))
        if let split = try text("split", arguments) {
            guard let direction = SplitDirection(rawValue: split) else {
                throw ControlRejection(.badRequest, "split is right or down")
            }
            request.split = direction
        }
        if let background = arguments["background"] {
            guard let flag = background.flag else { throw ControlRejection(.badRequest, "background is a flag") }
            request.background = flag
        }
        if request.model != nil, request.profile == nil {
            throw ControlRejection(.badRequest, "a model needs a profile")
        }
        return request
    }

    /// The action of a `browser` command (design §11.5, ADR-0029).
    private static func browser(_ arguments: [String: ControlValue]) throws -> BrowserAction {
        switch try text("action", arguments) {
        case "open": return .open(address: try text("address", arguments))
        case "snapshot": return .snapshot
        case "close": return .close
        case "click": return .click(ref: try reference(arguments))
        case "fill":
            // The text is taken as written: spaces count, and an empty text clears the field.
            guard let value = arguments["text"]?.text else { throw ControlRejection(.badRequest, "fill needs a text") }
            guard value.count <= BrowserAction.maximumText else {
                throw ControlRejection(.badRequest, "the text is longer than \(BrowserAction.maximumText) characters")
            }
            var submit = false
            if let flag = arguments["submit"] {
                guard let value = flag.flag else { throw ControlRejection(.badRequest, "submit is a flag") }
                submit = value
            }
            return .fill(ref: try reference(arguments), text: value, submit: submit)
        case "wait": return try wait(arguments)
        case nil: throw ControlRejection(.badRequest, "browser needs an action")
        case let other?: throw ControlRejection(.badRequest, "unknown browser action \(other)")
        }
    }

    private static func reference(_ arguments: [String: ControlValue]) throws -> String {
        guard let ref = try text("ref", arguments), BrowserAction.isReference(ref) else {
            throw ControlRejection(.badRequest, "ref is a reference of a snapshot, like e12")
        }
        return ref
    }

    private static func wait(_ arguments: [String: ControlValue]) throws -> BrowserAction {
        var conditions: [BrowserWaitCondition] = []
        if let value = try text("text", arguments) { conditions.append(.text(value)) }
        if let value = try text("gone", arguments) { conditions.append(.gone(value)) }
        if let value = try text("url", arguments) { conditions.append(.url(value)) }
        guard conditions.count <= 1 else { throw ControlRejection(.badRequest, "wait takes one condition") }
        var timeout = BrowserAction.defaultWait
        if let value = try text("timeout", arguments) {
            guard let seconds = Double(value), seconds.isFinite, seconds > 0 else {
                throw ControlRejection(.badRequest, "timeout is a number of seconds")
            }
            timeout = min(seconds, BrowserAction.maximumWait)
        }
        return .wait(conditions.first ?? .loaded, timeout: timeout)
    }

    /// The text under `key`, trimmed; nil when absent or empty. A value of another kind is refused.
    private static func text(_ key: String, _ arguments: [String: ControlValue]) throws -> String? {
        guard let value = arguments[key] else { return nil }
        guard let text = value.text else { throw ControlRejection(.badRequest, "\(key) is text") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The answer to a control request (`control_result`).
public enum ControlResult {
    /// Serialises an outcome as one JSON line including the terminator.
    public static func encodedLine(_ outcome: ControlOutcome) -> Data {
        var object: [String: Any] = ["v": Wire.schemaVersion, "type": Wire.controlResultType]
        switch outcome {
        case .done(let values):
            object["ok"] = true
            object["result"] = values.mapValues(ControlWire.json)
        case .failed(let code, let message):
            object["ok"] = false
            object["error"] = ["code": code.rawValue, "message": message]
        }
        return ControlWire.line(object)
    }

    /// Parses an answer line; nil when it is not a `control_result` of this schema.
    public static func decode(line: Data) -> ControlOutcome? {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            object["v"] as? Int == Wire.schemaVersion, object["type"] as? String == Wire.controlResultType,
            let ok = object["ok"] as? Bool
        else { return nil }
        if ok {
            let fields = object["result"] as? [String: Any] ?? [:]
            return .done(fields.compactMapValues(ControlWire.value))
        }
        let error = object["error"] as? [String: Any]
        let code = (error?["code"] as? String).flatMap(ControlError.init(rawValue:)) ?? .unavailable
        return .failed(code, message: error?["message"] as? String ?? "")
    }
}

/// JSON helpers shared by requests and results.
enum ControlWire {
    static func json(_ value: ControlValue) -> Any {
        switch value {
        case .text(let text): text
        case .flag(let flag): flag
        }
    }

    /// A string or a boolean; numbers and nested values are not arguments.
    static func value(_ any: Any) -> ControlValue? {
        if let number = any as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return .flag(number.boolValue) }
        if let text = any as? String { return .text(text) }
        return nil
    }

    static func line(_ object: [String: Any]) -> Data {
        var data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        data.append(Wire.lineTerminator)
        return data
    }
}
