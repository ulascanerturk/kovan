import Foundation
import KovanCore

/// What a command line asks for.
public enum Invocation: Equatable, Sendable {
    /// Send a control request and print its answer.
    case request(command: String, arguments: [String: ControlValue], json: Bool)
    /// Take a picture of the browser's page and write it to a file (`kovan browser screenshot page.jpg`): Kovan
    /// answers with the picture, and this process writes it with the caller's own rights (ADR-0039).
    case screenshot(path: String, json: Bool)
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
        case "browser": return try BrowserInvocation.parse(rest, currentDirectory: currentDirectory)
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
        let directory = options.value("--cwd").map { absolutePath($0, currentDirectory: currentDirectory) }
        fields["cwd"] = .text(
            URL(fileURLWithPath: directory ?? currentDirectory).standardizedFileURL.path)
        if options.flag("--background") { fields["background"] = .flag(true) }
        return .request(command: "new", arguments: fields, json: options.flag("--json"))
    }

    /// A path as typed, against the caller's directory.
    static func absolutePath(_ path: String, currentDirectory: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/")
            ? expanded : URL(fileURLWithPath: currentDirectory).appendingPathComponent(expanded).path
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
