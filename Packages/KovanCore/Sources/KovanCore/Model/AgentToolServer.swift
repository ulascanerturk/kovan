import Foundation

/// An MCP server that an agent Kovan starts is given at launch (ADR-0030, ADR-0032).
///
/// Nothing is written into the CLI's configuration: the server is part of the command line of that one
/// session, in the form each CLI takes.
public struct AgentToolServer: Sendable, Equatable {
    /// The name the server is registered under.
    public var name: String
    /// The program the CLI starts.
    public var command: String
    /// Its arguments.
    public var arguments: [String]
    /// Variables set for the server, such as a telemetry switch.
    public var environment: [String: String]
    /// Variables of the session the server must be given; a CLI that passes no environment to an MCP
    /// server (Codex) is told their names.
    public var environmentVariables: [String]

    /// Creates a server definition.
    public init(
        name: String, command: String, arguments: [String], environment: [String: String] = [:],
        environmentVariables: [String] = []
    ) {
        self.name = name
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.environmentVariables = environmentVariables
    }

    /// Kovan's own server: the `kovan` commands as tools (``KovanToolsServer``).
    public static let kovan = AgentToolServer(
        name: KovanToolsServer.name, command: KovanToolsServer.command, arguments: KovanToolsServer.arguments,
        environmentVariables: KovanToolsServer.environmentVariables)

    /// The servers as Claude Code's `--mcp-config` takes them: one JSON object on one line; nil when there
    /// are none, and the flag is left out.
    public static func claudeConfiguration(_ servers: [AgentToolServer]) -> String? {
        guard !servers.isEmpty else { return nil }
        let entries = servers.map { server -> String in
            var fields = [
                "\"command\":\(Text.quoted(server.command))", "\"args\":\(Text.list(server.arguments, separator: ","))",
            ]
            if !server.environment.isEmpty {
                let pairs = server.environment.sorted { $0.key < $1.key }
                    .map { "\(Text.quoted($0.key)):\(Text.quoted($0.value))" }
                fields.append("\"env\":{\(pairs.joined(separator: ","))}")
            }
            return "\(Text.quoted(server.name)):{\(fields.joined(separator: ","))}"
        }
        return "{\"mcpServers\":{\(entries.joined(separator: ","))}}"
    }

    /// The servers as Codex takes them: `-c mcp_servers.<name>.<key>=<TOML value>` overrides.
    public static func codexArguments(_ servers: [AgentToolServer]) -> [String] {
        servers.flatMap { server -> [String] in
            let table = "mcp_servers.\(server.name)"
            var arguments = [
                "-c", "\(table).command=\(Text.quoted(server.command))",
                "-c", "\(table).args=\(Text.list(server.arguments, separator: ", "))",
            ]
            if !server.environmentVariables.isEmpty {
                arguments += ["-c", "\(table).env_vars=\(Text.list(server.environmentVariables, separator: ", "))"]
            }
            if !server.environment.isEmpty {
                let pairs = server.environment.sorted { $0.key < $1.key }
                    .map { "\($0.key) = \(Text.quoted($0.value))" }
                arguments += ["-c", "\(table).env={\(pairs.joined(separator: ", "))}"]
            }
            return arguments
        }
    }

    /// Strings and lists that are valid both as JSON and as TOML.
    enum Text {
        static func list(_ values: [String], separator: String) -> String {
            "[" + values.map(quoted).joined(separator: separator) + "]"
        }

        /// A double-quoted string with `\` and `"` escaped: the same text is a JSON string and a TOML
        /// basic string, as long as it holds no control characters — and these values hold none.
        static func quoted(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                + "\""
        }
    }
}

/// A third-party MCP server for building and driving apps on simulators and emulators that a profile can
/// give its agents (ADR-0032). Off unless the user turned it on: it is someone else's code, fetched and run
/// by `npx` every time an agent starts.
public enum DeviceTool: String, Codable, Sendable, CaseIterable, Comparable {
    /// MobileBuildMCP (formerly XcodeBuildMCP): building and testing with Xcode.
    case mobileBuild = "mobile-build"
    /// mobile-mcp: listing devices, installing and launching apps, screenshots, on iOS simulators and
    /// Android.
    case mobile

    /// The server as its project documents it (read 2026-12-15), with its telemetry switched off.
    public var server: AgentToolServer {
        switch self {
        case .mobileBuild:
            AgentToolServer(
                name: "MobileBuildMCP", command: "npx", arguments: ["-y", "mobilebuildmcp@latest", "mcp"],
                environment: ["MOBILEBUILDMCP_SENTRY_DISABLED": "true"])
        case .mobile:
            AgentToolServer(
                name: "mobile-mcp", command: "npx", arguments: ["-y", "@mobilenext/mobile-mcp@latest"],
                environment: ["MOBILEMCP_DISABLE_TELEMETRY": "1"])
        }
    }

    /// By name: the order the servers are given in is always the same.
    public static func < (left: DeviceTool, right: DeviceTool) -> Bool { left.rawValue < right.rawValue }
}

extension AccountProfile {
    /// The MCP servers an agent started for this profile gets: Kovan's own unless it was turned off, then
    /// the device tools that were turned on, in a fixed order.
    public var launchServers: [AgentToolServer] {
        (offersKovanTools ? [.kovan] : []) + deviceTools.sorted().map(\.server)
    }
}
