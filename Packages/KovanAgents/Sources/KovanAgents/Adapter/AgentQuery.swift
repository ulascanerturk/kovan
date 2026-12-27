import Foundation

/// A question to an agent CLI that needs no terminal and calls no model (ADR-0038): which models the
/// account can use, how much of its limits is used. The CLI answers from its own account; Kovan reads what
/// it prints and nothing else.
public struct AgentQuery: Sendable {
    /// The command, with the account's environment around it.
    public var plan: AgentLaunchPlan
    /// What is written to the CLI's standard input.
    public var input: Data
    /// Whether a line of standard output is the answer. Standard input stays open until then — a CLI that
    /// takes requests over it ends when it closes. Nil for a command that prints and ends by itself.
    public var isAnswer: (@Sendable (Data) -> Bool)?

    /// Creates a query.
    public init(plan: AgentLaunchPlan, input: Data = Data(), isAnswer: (@Sendable (Data) -> Bool)? = nil) {
        self.plan = plan
        self.input = input
        self.isAnswer = isAnswer
    }

    /// Requests as JSON Lines.
    static func lines(_ requests: [[String: Any]]) -> Data {
        var data = Data()
        for request in requests {
            guard let line = try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]) else {
                continue
            }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        return data
    }

    /// The JSON objects among the lines of an output; anything else a shell or a CLI printed is skipped.
    static func objects(in output: Data) -> [[String: Any]] {
        output.split(separator: UInt8(ascii: "\n")).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any]
        }
    }

    /// A time as the CLIs write it: ISO 8601, with or without fractions of a second.
    static func time(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
