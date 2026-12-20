import Foundation

/// One normalized agent event as the diagnostic bundle keeps it (design §23.1): what kind of event it
/// was and which tool it named — never a prompt, a tool's input, a message or a path.
public struct DiagnosticEvent: Sendable, Equatable {
    /// When the event arrived.
    public var time: Date
    /// The session by its number in the bundle, not by its title or directory.
    public var session: Int
    /// The agent that sent it.
    public var agent: AgentKind
    /// The event's kind, such as `toolWillRun`.
    public var kind: String
    /// The tool's name, for tool events.
    public var tool: String?
    /// Whether the tool succeeded, for `toolDidRun`.
    public var isOK: Bool?

    /// Creates an entry.
    public init(time: Date, session: Int, agent: AgentKind, kind: String, tool: String? = nil, isOK: Bool? = nil) {
        self.time = time
        self.session = session
        self.agent = agent
        self.kind = kind
        self.tool = tool
        self.isOK = isOK
    }

    /// The entry for an event. Everything the event carries beyond its kind, a tool's name and whether
    /// the tool succeeded is left behind here.
    public init(_ event: AgentEvent, agent: AgentKind, session: Int, at time: Date) {
        self.init(time: time, session: session, agent: agent, kind: "")
        switch event {
        case .sessionStarted: kind = "sessionStarted"
        case .sessionEnded: kind = "sessionEnded"
        case .promptSubmitted: kind = "promptSubmitted"
        case .toolWillRun(let name, _, _):
            kind = "toolWillRun"
            tool = Self.toolName(name)
        case .toolDidRun(let name, let ok, _):
            kind = "toolDidRun"
            tool = Self.toolName(name)
            isOK = ok
        case .approvalRequested: kind = "approvalRequested"
        case .awaitingInput: kind = "awaitingInput"
        case .turnCompleted: kind = "turnCompleted"
        case .turnFailed: kind = "turnFailed"
        case .contextUpdated: kind = "contextUpdated"
        case .modelChanged: kind = "modelChanged"
        case .notification: kind = "notification"
        case .compacting: kind = "compacting"
        case .accountUsageUpdated: kind = "accountUsageUpdated"
        }
    }

    /// A tool's name as the bundle shows it: a name is letters, digits and a few signs, and short. What
    /// does not look like one is not shown — a CLI is free to put anything there.
    static func toolName(_ name: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.:")
        guard !name.isEmpty, name.count <= 80, name.allSatisfy(allowed.contains) else { return nil }
        return name
    }
}

/// The last events of this launch, in memory (design §23.1): the oldest goes when a new one comes.
public struct DiagnosticEventLog: Sendable, Equatable {
    /// How many events are kept.
    public static let capacity = 200

    /// The events, oldest first.
    public private(set) var events: [DiagnosticEvent] = []

    /// Creates an empty log.
    public init() {}

    /// Adds an event.
    public mutating func record(_ event: DiagnosticEvent) {
        events.append(event)
        if events.count > Self.capacity { events.removeFirst(events.count - Self.capacity) }
    }
}

/// What a diagnostic bundle says (design §23.1). Every field is on the list of what may be in a bundle;
/// there is no free-form field but the log lines, which are scrubbed when the bundle is written.
public struct DiagnosticReport: Sendable, Equatable {
    /// A label and its value.
    public struct Entry: Sendable, Equatable {
        /// What the value is of.
        public var label: String
        /// The value, as text.
        public var value: String

        /// Creates an entry.
        public init(_ label: String, _ value: String) {
            self.label = label
            self.value = value
        }
    }

    /// One account profile, without its name and directory.
    public struct Account: Sendable, Equatable {
        /// The profile's number in the bundle.
        public var number: Int
        /// The CLI the profile is for.
        public var agent: AgentKind
        /// `cloud` or `local server`.
        public var kind: String
        /// `installed`, `installed (approvals on the card)`, `out of date`, `not installed` or `unknown`.
        public var hooks: String
        /// What the CLI answered to `--version`, or why it did not.
        public var cliVersion: String
        /// Whether its agents get the `kovan` commands as tools.
        public var offersKovanTools: Bool
        /// The device tools it turned on.
        public var deviceTools: [String]
        /// The limits its CLI reported, by name only (`fiveHour`, `sevenDay`, `sevenDay:Opus`): which
        /// windows a CLI sends, not how full they are.
        public var limits: [String] = []

        /// Creates an account entry.
        public init(
            number: Int, agent: AgentKind, kind: String, hooks: String, cliVersion: String, offersKovanTools: Bool,
            deviceTools: [String]
        ) {
            self.number = number
            self.agent = agent
            self.kind = kind
            self.hooks = hooks
            self.cliVersion = cliVersion
            self.offersKovanTools = offersKovanTools
            self.deviceTools = deviceTools
        }
    }

    /// One line of Kovan's own log.
    public struct LogLine: Sendable, Equatable {
        /// When it was written.
        public var time: Date
        /// Its level: `debug`, `info`, `notice`, `error` or `fault`.
        public var level: String
        /// The logger's category.
        public var category: String
        /// The line itself; scrubbed when the bundle is written.
        public var message: String

        /// Creates a log line.
        public init(time: Date, level: String, category: String, message: String) {
            self.time = time
            self.level = level
            self.category = category
            self.message = message
        }
    }

    /// When the bundle was made.
    public var generatedAt: Date
    /// Kovan's version, the system's and the machine's model.
    public var versions: [Entry] = []
    /// The window's content in numbers: groups, sessions, tabs.
    public var application: [Entry] = []
    /// The account profiles, without their names and directories.
    public var accounts: [Account] = []
    /// The tools Kovan uses: found or not, and their versions.
    public var tools: [Entry] = []
    /// The event bridge's counters.
    public var bridge: [Entry] = []
    /// The last agent events of this launch, without their text.
    public var events: [DiagnosticEvent] = []
    /// Memory, thermal state and how long the last sessions took to start.
    public var performance: [Entry] = []
    /// The settings that are no secret.
    public var settings: [Entry] = []
    /// The autopilot's decision log in numbers; nil when the app has none to report.
    public var autopilotDecisions: DiagnosticDecisionCounts?
    /// The last lines of Kovan's own log of this launch.
    public var log: [LogLine] = []

    /// Creates an empty report.
    public init(generatedAt: Date) {
        self.generatedAt = generatedAt
    }
}

/// Writes a report as the text the user reads, copies or saves (design §23.1): Markdown, in English.
public enum DiagnosticReportRenderer {
    /// The report as text. Every line goes through `scrub` last: secrets, the home directory, the user's
    /// name and e-mail addresses are taken out whatever field they came in with.
    public static func markdown(_ report: DiagnosticReport, scrub: (String) -> String) -> String {
        var lines = ["# Kovan diagnostics", "", "Generated: \(timestamp(report.generatedAt))", ""]
        lines.append(
            "This file holds no prompts, tool inputs, terminal content, environment variables, account names "
                + "or directories. Read it before you share it.")
        section("Versions", report.versions, into: &lines)
        section("Application", report.application, into: &lines)
        lines += ["", "## Accounts", ""]
        if report.accounts.isEmpty { lines.append("none") }
        for account in report.accounts {
            let devices = account.deviceTools.isEmpty ? "none" : account.deviceTools.joined(separator: ", ")
            let limits = account.limits.isEmpty ? "none" : account.limits.joined(separator: ", ")
            lines.append(
                "- account \(account.number): \(account.agent.rawValue) · \(account.kind) · hooks \(account.hooks) · "
                    + "CLI \(account.cliVersion) · kovan tools \(account.offersKovanTools ? "on" : "off") · "
                    + "device tools \(devices) · limits reported \(limits)")
        }
        section("Tools", report.tools, into: &lines)
        section("Event bridge", report.bridge, into: &lines)
        lines += ["", "## Recent events", ""]
        if report.events.isEmpty { lines.append("none") }
        for event in report.events {
            let seconds = Int(report.generatedAt.timeIntervalSince(event.time).rounded())
            var line = "- \(seconds) s ago · session \(event.session) · \(event.agent.rawValue) · \(event.kind)"
            if let tool = event.tool { line += " · \(tool)" }
            if let isOK = event.isOK { line += isOK ? " · ok" : " · failed" }
            lines.append(line)
        }
        section("Performance", report.performance, into: &lines)
        section("Settings", report.settings, into: &lines)
        section("Autopilot decisions", report.autopilotDecisions?.entries ?? [], into: &lines)
        lines += ["", "## Log", ""]
        if report.log.isEmpty { lines.append("none") }
        for entry in report.log {
            let message = entry.message.split(whereSeparator: \.isNewline).joined(separator: " ⏎ ")
            lines.append("- \(timestamp(entry.time)) · \(entry.level) · \(entry.category) · \(message)")
        }
        return lines.map(scrub).joined(separator: "\n") + "\n"
    }

    private static func section(_ title: String, _ entries: [DiagnosticReport.Entry], into lines: inout [String]) {
        lines += ["", "## \(title)", ""]
        if entries.isEmpty { lines.append("none") }
        for entry in entries { lines.append("- \(entry.label): \(entry.value)") }
    }

    /// A time in UTC, the same on every Mac.
    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
