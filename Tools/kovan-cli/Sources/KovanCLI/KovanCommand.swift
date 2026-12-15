import Foundation
import KovanCore
import KovanIPC
import KovanIPCWire

/// The `kovan` program: reads the command line, sends the request, prints the answer (design §11.5).
public enum KovanCommand {
    /// Exit statuses.
    public enum Status {
        /// Done.
        public static let ok: Int32 = 0
        /// Kovan refused the command.
        public static let refused: Int32 = 1
        /// The command line does not make sense.
        public static let usage: Int32 = 2
        /// Not inside a Kovan session, or Kovan does not answer.
        public static let noSession: Int32 = 3
        /// A sandbox around the caller keeps it from Kovan's socket.
        public static let blocked: Int32 = 4
    }

    /// Sends a request and returns the answer; the socket client unless a test gives another.
    public typealias Sender = (ControlRequest, String) throws(ClientError) -> ControlOutcome

    /// Runs one command line and returns the exit status.
    public static func run(
        arguments: [String], environment: [String: String], currentDirectory: String,
        output: (String) -> Void, errors: (String) -> Void,
        readLine: () -> String? = { Swift.readLine(strippingNewline: true) },
        send: Sender = { request, path throws(ClientError) in try ControlClient.send(request, socketPath: path) }
    ) -> Int32 {
        let invocation: Invocation
        do {
            invocation = try InvocationParser.parse(arguments, currentDirectory: currentDirectory)
        } catch {
            errors("kovan: \(error.message)")
            errors(Usage.text(for: error.command))
            return Status.usage
        }
        switch invocation {
        case .help(let command):
            output(Usage.text(for: command))
            return Status.ok
        case .version:
            output("kovan — Kovan control schema \(Wire.schemaVersion)")
            return Status.ok
        case .skill(let name):
            // Printed from the program itself: no session and no socket are needed.
            output(name.flatMap(Skills.text(named:)) ?? Skills.index)
            return Status.ok
        case .mcpConfig(let cli):
            output(MCPServer.registration(for: cli) ?? "")
            return Status.ok
        case .mcpServe:
            // One JSON-RPC message per line until the agent CLI closes the input; nothing else is ever
            // written to standard output.
            let server = MCPServer(environment: environment, currentDirectory: currentDirectory)
            while let line = readLine() {
                if let reply = server.handle(line: line, send: send) { output(reply) }
            }
            return Status.ok
        case .request(let command, let fields, let json):
            guard let sessionText = environment[Wire.Environment.sessionID], let uuid = UUID(uuidString: sessionText),
                let token = environment[Wire.Environment.token], !token.isEmpty,
                let socket = environment[Wire.Environment.socket], !socket.isEmpty
            else {
                errors("kovan: not inside a Kovan session (KOVAN_SESSION_ID, KOVAN_TOKEN and KOVAN_SOCKET are missing)")
                return Status.noSession
            }
            let request = ControlRequest(
                session: SessionID(raw: uuid), token: token, command: command, arguments: fields)
            let outcome: ControlOutcome
            do {
                outcome = try send(request, socket)
            } catch {
                errors("kovan: \(describe(error))")
                return error == .blockedBySandbox ? Status.blocked : Status.noSession
            }
            return report(outcome, of: command, json: json, output: output, errors: errors)
        }
    }

    private static func report(
        _ outcome: ControlOutcome, of command: String, json: Bool, output: (String) -> Void,
        errors: (String) -> Void
    ) -> Int32 {
        if json {
            output(String(bytes: ControlResult.encodedLine(outcome).dropLast(), encoding: .utf8) ?? "{}")
        }
        switch outcome {
        case .done(let values):
            if !json, let line = summary(of: command, values) { output(line) }
            return Status.ok
        case .failed(let code, let message):
            if !json { errors("kovan: \(message.isEmpty ? code.rawValue : message) (\(code.rawValue))") }
            return Status.refused
        }
    }

    /// One line for a person; nil when there is nothing worth saying.
    static func summary(of command: String, _ values: [String: ControlValue]) -> String? {
        switch command {
        case "new":
            let placement = values["split"]?.flag == true ? "in a pane beside this one" : "in a new tab"
            let session = values["session"]?.text.map { " (\($0.prefix(8)))" } ?? ""
            return "opened \(placement)\(session)"
        case "notify":
            return values["shown"]?.flag == false ? "not shown: this session is on screen" : nil
        case "purpose":
            let purpose = values["purpose"]?.text ?? "?"
            return values["automatic"]?.flag == true ? "purpose: automatic (now \(purpose))" : "purpose: \(purpose)"
        case "status":
            let version = values["version"]?.text.flatMap { $0.isEmpty ? nil : $0 } ?? "?"
            let title = values["title"]?.text ?? ""
            let session = values["session"]?.text?.prefix(8) ?? "?"
            return "Kovan \(version) · session \(session) · \(title)"
        case "browser":
            return browserSummary(values)
        default:
            return nil
        }
    }

    /// What a browser action answered, for a person or an agent: the page tree itself for a snapshot.
    static func browserSummary(_ values: [String: ControlValue]) -> String? {
        let page = [values["title"]?.text, values["url"]?.text].compactMap { $0 }.filter { !$0.isEmpty }
        switch values["action"]?.text {
        case "open":
            let state = values["loaded"]?.flag == false ? " (still loading; kovan browser wait)" : ""
            return "opened \(page.joined(separator: " — "))\(state)"
        case "snapshot":
            var lines = ["# \(page.joined(separator: " — "))", values["snapshot"]?.text ?? ""]
            if values["truncated"]?.flag == true { lines.append("# cut: the page has more than fits") }
            return lines.joined(separator: "\n")
        case "click": return "clicked \(values["ref"]?.text ?? "")"
        case "fill": return "filled \(values["ref"]?.text ?? "")"
        case "wait": return "ok"
        case "close": return values["closed"]?.flag == true ? "closed" : "no browser was open"
        default: return nil
        }
    }

    static func describe(_ error: ClientError) -> String {
        switch error {
        case .badSocketPath: "the socket path in KOVAN_SOCKET is not usable"
        case .cannotConnect: "Kovan does not answer on its socket (is this session from an earlier run?)"
        case .blockedBySandbox:
            "the sandbox this command runs in blocks Kovan's socket. Run the same command outside the sandbox "
                + "(an agent asks for approval to run it unsandboxed), then it works"
        case .timedOut: "Kovan did not answer in time"
        case .badReply: "Kovan's answer could not be read"
        }
    }
}

/// The help text.
enum Usage {
    static func text(for command: String?) -> String {
        switch command {
        case "new":
            """
            usage: kovan new [--profile <name>] [--model <model>] [--split right|down] [--cwd <dir>]
                             [--background] [--json]
              Opens a shell tab, or an agent tab of an account profile, in this session's group.
              --split opens it in a pane beside this one; it comes to the front only when this tab is in front.
            """
        case "notify":
            """
            usage: kovan notify <message> [--title <title>] [--json]
              Posts a notification for this session; a click leads back to it.
            """
        case "purpose":
            """
            usage: kovan purpose <code|review|test|debug|docs|deploy|refactor|research|shell|auto> [--json]
              Sets this tab's purpose (its icon), or hands it back to automatic classification.
            """
        case "status":
            """
            usage: kovan status [--json]
              Shows whether this shell is linked to Kovan, and which session it is.
            """
        case "browser", "mcp", "skill":
            agentText(for: command)
        default:
            """
            usage: kovan <command> [options]
              new       open a shell or agent tab, or a pane beside this one
              notify    post a notification for this session
              purpose   set this tab's purpose
              status    show the link to Kovan
              browser   open, read and drive this session's browser pane
              skill     print a skill text for agents
              mcp       serve these commands as MCP tools (kovan mcp config codex|claude)
              help      show the usage of a command
            Works inside a Kovan session only. Exit status: 0 done, 1 refused, 2 usage, 3 no Kovan session,
            4 a sandbox blocks Kovan's socket (run the command outside the sandbox).
            """
        }
    }

    /// The usage of the commands an agent uses: the browser pane, the MCP server and the skill texts.
    private static func agentText(for command: String?) -> String {
        switch command {
        case "browser":
            """
            usage: kovan browser <action> [--json]
              Opens, reads and drives the browser pane of this session. Pages served from this computer only:
              when the pane shows another site, the commands answer (unavailable).
              open [<port|address>]   show the pane beside this terminal and load a page (3000, localhost:5173/x)
              snapshot                print the page as a tree; interactive elements carry [ref=e…]
              click <ref>             click an element of the last snapshot
              fill <ref> <text> [--submit]
                                      fill a field or choose an option; --submit sends its form
              wait [--text <t> | --gone <t> | --url <part>] [--timeout <s>]
                                      wait for a text to show or go, the address to contain a part, or —
                                      with no condition — the page to finish loading (default 5 s, at most 8)
              close                   close the pane; its page and cookies are gone
            References are new with every snapshot: after the page changed, take a snapshot again.
            Passwords are never read. Exit status 1 with (noSuchElement), (noBrowser) or (timeout) tells why.
            Exit status 4: your sandbox blocks Kovan's socket; ask to run the command outside the sandbox.
            """
        case "mcp":
            """
            usage: kovan mcp
                   kovan mcp config codex|claude
              Serves the kovan commands as tools of a Model Context Protocol server on standard input and
              output: browser_open, browser_snapshot, browser_click, browser_fill, browser_wait, browser_close,
              new_tab, notify, set_purpose, status. An agent CLI starts it outside its sandbox, so the tools
              work where `kovan` in a sandboxed shell does not. `config` prints how to register it.
            """
        case "skill":
            """
            usage: kovan skill [browser]
              Prints a skill text (SKILL.md) that teaches an agent a kovan command; without a name, the names.
            """
        default:
            ""
        }
    }
}
