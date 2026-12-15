import Foundation
import KovanCore

/// What a command line asks for.
public enum Invocation: Equatable, Sendable {
    /// Send a control request and print its answer.
    case request(command: String, arguments: [String: ControlValue], json: Bool)
    /// Print the usage of every command, or of one.
    case help(String?)
    /// Print the version.
    case version
    /// Print a skill text for agents (`kovan skill browser`), or the names of the skills (nil).
    case skill(String?)
    /// Serve the commands as MCP tools on standard input and output (`kovan mcp`, ADR-0030).
    case mcpServe
    /// Print how to register the MCP server with an agent CLI (`kovan mcp config codex`).
    case mcpConfig(String)
}

/// A command line that does not make sense; printed with the usage, exit status 2.
public struct UsageError: Error, Equatable, Sendable {
    /// What is wrong, in one line.
    public var message: String
    /// The command whose usage to show.
    public var command: String?

    /// Creates an error.
    public init(_ message: String, command: String? = nil) {
        self.message = message
        self.command = command
    }
}

/// Reads the command line (design §11.5).
public enum InvocationParser {
    /// Parses the arguments after the program name; relative directories are resolved against `currentDirectory`.
    public static func parse(_ arguments: [String], currentDirectory: String) throws(UsageError) -> Invocation {
        guard let first = arguments.first else { return .help(nil) }
        let rest = Array(arguments.dropFirst())
        switch first {
        case "-h", "--help", "help": return .help(rest.first)
        case "--version", "version": return .version
        case "new": return try parseNew(rest, currentDirectory: currentDirectory)
        case "notify": return try parseNotify(rest)
        case "purpose": return try parsePurpose(rest)
        case "browser": return try parseBrowser(rest)
        case "mcp":
            if rest.isEmpty { return .mcpServe }
            guard rest.count == 2, rest[0] == "config", MCPServer.registration(for: rest[1]) != nil else {
                throw UsageError("mcp takes no argument, or: config codex|claude", command: "mcp")
            }
            return .mcpConfig(rest[1])
        case "skill":
            guard rest.count <= 1 else { throw UsageError("skill takes one name", command: "skill") }
            if let name = rest.first, Skills.text(named: name) == nil {
                throw UsageError("unknown skill \(name)", command: "skill")
            }
            return .skill(rest.first)
        case "status":
            let options = try Options(rest, command: "status", values: [], flags: ["--json"])
            try options.noPositionals()
            return .request(command: "status", arguments: [:], json: options.flag("--json"))
        default: throw UsageError("unknown command \(first)")
        }
    }

    private static func parseNew(_ arguments: [String], currentDirectory: String) throws(UsageError) -> Invocation {
        let options = try Options(
            arguments, command: "new", values: ["--profile", "--model", "--split", "--cwd"],
            flags: ["--background", "--json"])
        try options.noPositionals()
        var fields: [String: ControlValue] = [:]
        if let profile = options.value("--profile") { fields["profile"] = .text(profile) }
        if let model = options.value("--model") {
            guard fields["profile"] != nil else { throw UsageError("--model needs --profile", command: "new") }
            fields["model"] = .text(model)
        }
        if let split = options.value("--split") {
            guard split == "right" || split == "down" else {
                throw UsageError("--split is right or down", command: "new")
            }
            fields["split"] = .text(split)
        }
        let directory = options.value("--cwd").map { path -> String in
            let expanded = (path as NSString).expandingTildeInPath
            return expanded.hasPrefix("/")
                ? expanded : URL(fileURLWithPath: currentDirectory).appendingPathComponent(expanded).path
        }
        fields["cwd"] = .text(
            URL(fileURLWithPath: directory ?? currentDirectory).standardizedFileURL.path)
        if options.flag("--background") { fields["background"] = .flag(true) }
        return .request(command: "new", arguments: fields, json: options.flag("--json"))
    }

    private static func parseNotify(_ arguments: [String]) throws(UsageError) -> Invocation {
        let options = try Options(arguments, command: "notify", values: ["--title"], flags: ["--json"])
        let body = options.positionals.joined(separator: " ")
        guard !body.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw UsageError("notify needs a message", command: "notify")
        }
        var fields: [String: ControlValue] = ["body": .text(body)]
        if let title = options.value("--title") { fields["title"] = .text(title) }
        return .request(command: "notify", arguments: fields, json: options.flag("--json"))
    }

    /// `kovan browser <action> …` (design §11.5, ADR-0029).
    private static func parseBrowser(_ arguments: [String]) throws(UsageError) -> Invocation {
        let options = try Options(
            arguments, command: "browser", values: ["--text", "--gone", "--url", "--timeout"],
            flags: ["--submit", "--json"])
        guard let action = options.positionals.first else {
            throw UsageError("browser needs an action", command: "browser")
        }
        let words = Array(options.positionals.dropFirst())
        var fields: [String: ControlValue] = ["action": .text(action)]
        func refuse(_ message: String) -> UsageError { UsageError(message, command: "browser") }
        func only(_ allowed: Set<String>) throws(UsageError) {
            for name in ["--text", "--gone", "--url", "--timeout"] where !allowed.contains(name) {
                if options.value(name) != nil { throw refuse("\(name) does not go with \(action)") }
            }
            if options.flag("--submit"), !allowed.contains("--submit") {
                throw refuse("--submit does not go with \(action)")
            }
        }
        switch action {
        case "open":
            try only([])
            guard words.count <= 1 else { throw refuse("open takes one port or address") }
            if let address = words.first { fields["address"] = .text(address) }
        case "snapshot", "close":
            try only([])
            guard words.isEmpty else { throw refuse("unexpected argument \(words[0])") }
        case "click":
            try only([])
            guard words.count == 1, BrowserAction.isReference(words[0]) else {
                throw refuse("click needs a reference of the snapshot, like e12")
            }
            fields["ref"] = .text(words[0])
        case "fill":
            try only(["--submit"])
            guard let ref = words.first, BrowserAction.isReference(ref), words.count >= 2 else {
                throw refuse("fill needs a reference and a text: kovan browser fill e3 \"text\"")
            }
            fields["ref"] = .text(ref)
            fields["text"] = .text(words.dropFirst().joined(separator: " "))
            if options.flag("--submit") { fields["submit"] = .flag(true) }
        case "wait":
            try only(["--text", "--gone", "--url", "--timeout"])
            guard words.isEmpty else { throw refuse("unexpected argument \(words[0])") }
            fields.merge(try waitFields(options)) { _, new in new }
        default:
            throw refuse("unknown browser action \(action)")
        }
        return .request(command: "browser", arguments: fields, json: options.flag("--json"))
    }

    /// The condition and the timeout of `kovan browser wait`.
    private static func waitFields(_ options: Options) throws(UsageError) -> [String: ControlValue] {
        var fields: [String: ControlValue] = [:]
        let conditions = ["--text", "--gone", "--url"].filter { options.value($0) != nil }
        guard conditions.count <= 1 else {
            throw UsageError("wait takes one of --text, --gone, --url", command: "browser")
        }
        if let name = conditions.first, let value = options.value(name) {
            fields[String(name.dropFirst(2))] = .text(value)
        }
        if let timeout = options.value("--timeout") {
            guard let seconds = Double(timeout), seconds > 0 else {
                throw UsageError("--timeout is a number of seconds", command: "browser")
            }
            fields["timeout"] = .text(String(seconds))
        }
        return fields
    }

    private static func parsePurpose(_ arguments: [String]) throws(UsageError) -> Invocation {
        let options = try Options(arguments, command: "purpose", values: [], flags: ["--json"])
        guard options.positionals.count == 1, let purpose = options.positionals.first else {
            throw UsageError("purpose needs one purpose or auto", command: "purpose")
        }
        guard purpose == "auto" || Purpose(rawValue: purpose) != nil else {
            throw UsageError("unknown purpose \(purpose)", command: "purpose")
        }
        return .request(command: "purpose", arguments: ["purpose": .text(purpose)], json: options.flag("--json"))
    }
}

/// `--name value`, `--name=value` and `--flag` options, with the words that are not options.
struct Options {
    private var values: [String: String] = [:]
    private var flags: Set<String> = []
    private(set) var positionals: [String] = []
    private let command: String

    init(_ arguments: [String], command: String, values known: Set<String>, flags knownFlags: Set<String>)
        throws(UsageError)
    {
        self.command = command
        var index = 0
        var onlyPositionals = false
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if onlyPositionals || !argument.hasPrefix("--") || argument == "-" {
                positionals.append(argument)
                continue
            }
            if argument == "--" {
                onlyPositionals = true
                continue
            }
            var name = argument
            var inline: String?
            if let equals = argument.firstIndex(of: "=") {
                name = String(argument[..<equals])
                inline = String(argument[argument.index(after: equals)...])
            }
            if knownFlags.contains(name), inline == nil {
                flags.insert(name)
            } else if known.contains(name) {
                if let inline {
                    values[name] = inline
                } else {
                    guard index < arguments.count else { throw UsageError("\(name) needs a value", command: command) }
                    values[name] = arguments[index]
                    index += 1
                }
            } else {
                throw UsageError("unknown option \(name)", command: command)
            }
        }
    }

    func value(_ name: String) -> String? { values[name] }
    func flag(_ name: String) -> Bool { flags.contains(name) }

    func noPositionals() throws(UsageError) {
        if let extra = positionals.first { throw UsageError("unexpected argument \(extra)", command: command) }
    }
}
