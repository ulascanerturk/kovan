import Foundation

/// How an agent CLI starts `kovan mcp`, the server that offers the `kovan` commands as tools (ADR-0030).
///
/// One definition for the two places that need it: the launch arguments Kovan gives an agent it starts
/// (``AccountProfile/offersKovanTools``) and the registration `kovan mcp config` prints for an agent the
/// user starts by hand. The command goes through the path the session provides (`KOVAN_CLI`), so it
/// survives the app being moved; outside Kovan it falls back to `kovan` on the search path.
public enum KovanToolsServer {
    /// The name the server is registered under.
    public static let name = "kovan"
    /// The program that is started.
    public static let command = "/bin/sh"
    /// Its arguments.
    public static let arguments = ["-c", #"exec "${KOVAN_CLI:-kovan}" mcp"#]
    /// The session's variables the server needs. A CLI that passes no environment to an MCP server
    /// (Codex) must be told their names.
    public static let environmentVariables = ["KOVAN_CLI", "KOVAN_SESSION_ID", "KOVAN_TOKEN", "KOVAN_SOCKET"]

    /// The arguments as a shell would take them: `-c 'exec "${KOVAN_CLI:-kovan}" mcp'`.
    public static var shellArguments: String {
        arguments.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
    }

    /// The server as Claude Code's `--mcp-config` takes it: one JSON object, on one line.
    public static var claudeConfiguration: String { AgentToolServer.claudeConfiguration([.kovan]) ?? "{}" }

    /// The arguments as a TOML array, for Codex's `mcp_servers.<name>.args`.
    public static var tomlArguments: String { AgentToolServer.Text.list(arguments, separator: ", ") }

    /// The variable names as a TOML array, for Codex's `mcp_servers.<name>.env_vars`.
    public static var tomlEnvironmentVariables: String {
        AgentToolServer.Text.list(environmentVariables, separator: ", ")
    }

    /// The program as a TOML string.
    public static var tomlCommand: String { AgentToolServer.Text.quoted(command) }
}
