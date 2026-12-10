import Darwin
import KovanIPCWire

/// The command line: `kovan-hook <agent> <event> [--chain '<command>'] [--decision-timeout <ms>]`.
///
/// Parsing never fails: unknown flags and surplus arguments are ignored, a bad number means 0.
struct HookOptions {
    var agent: String?
    var event: String?
    var chain: String?
    var decisionTimeoutMillis = 0

    static let maxDecisionTimeoutMillis = 3_600_000

    static func parse(_ arguments: [String]) -> HookOptions {
        var options = HookOptions()
        var positional: [String] = []
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "--chain", index < arguments.count {
                options.chain = arguments[index]
                index += 1
            } else if argument.hasPrefix("--chain=") {
                options.chain = String(argument.dropFirst("--chain=".count))
            } else if argument == "--decision-timeout", index < arguments.count {
                options.decisionTimeoutMillis = parseMillis(arguments[index])
                index += 1
            } else if argument.hasPrefix("--decision-timeout=") {
                options.decisionTimeoutMillis = parseMillis(String(argument.dropFirst("--decision-timeout=".count)))
            } else if !argument.hasPrefix("--") {
                positional.append(argument)
            }
        }
        options.agent = positional.first
        options.event = positional.count > 1 ? positional[1] : nil
        if let chain = options.chain, chain.isEmpty { options.chain = nil }
        return options
    }

    private static func parseMillis(_ text: String) -> Int {
        guard let value = Int(text), value > 0 else { return 0 }
        return min(value, maxDecisionTimeoutMillis)
    }
}

/// What a Kovan session injects into the environment.
struct HookEnvironment {
    var session: String
    var token: String
    var socket: String

    /// `nil` outside a Kovan session (any of the three variables missing or empty).
    static func read() -> HookEnvironment? {
        guard let session = value(Wire.Environment.sessionID), let token = value(Wire.Environment.token),
            let socket = value(Wire.Environment.socket)
        else { return nil }
        return HookEnvironment(session: session, token: token, socket: socket)
    }

    static var debugEnabled: Bool { value(Wire.Environment.debug) == "1" }

    private static func value(_ name: String) -> String? {
        guard let pointer = getenv(name), pointer.pointee != 0 else { return nil }
        return String(cString: pointer)
    }
}
