import Foundation
import KovanCore

/// What the diagnostic bundle needs from below the UI (design §23.1, ADR-0009): `App/` implements it over
/// the system, the adapters and the event bridge. Nothing here returns a prompt, a path or a secret.
public protocol DiagnosticsServicing: Sendable {
    /// Kovan's version, the system's and the machine's model.
    func versions() -> [DiagnosticReport.Entry]
    /// The tools Kovan uses (`git`, `gh`, `adb`, …): found or not, and their versions.
    func tools() async -> [DiagnosticReport.Entry]
    /// The event bridge's counters.
    func bridge() -> [DiagnosticReport.Entry]
    /// Memory, threads and how long the last sessions took to start.
    func performance() -> [DiagnosticReport.Entry]
    /// The settings that are no secret.
    func settings() -> [DiagnosticReport.Entry]
    /// The last lines of Kovan's own log of this launch, oldest first.
    func log(limit: Int) async -> [DiagnosticReport.LogLine]
    /// Whether Kovan's hooks are in a profile's CLI configuration: `installed`,
    /// `installed (approvals on the card)`, `out of date`, `not installed` or `unknown`.
    func hookState(of profile: AccountProfile) -> String
    /// What a profile's CLI answers to `--version`, or why it did not.
    func cliVersion(of profile: AccountProfile) async -> String
    /// Takes secrets and what names the user out of a line.
    func scrub(_ text: String) -> String
}

/// What the app keeps for a diagnostic bundle (design §23.1): the last events of this launch, without
/// their text, and the numbers sessions go by in a bundle.
@MainActor
public final class DiagnosticsCenter {
    /// How many log lines a bundle holds.
    public static let logLines = 200

    /// Reads what the UI cannot; set by the app. Without it a bundle holds what the model knows.
    public var services: (any DiagnosticsServicing)?
    /// Opens the window that shows a bundle; set by the app.
    public var onOpen: (@MainActor () -> Void)?

    private(set) var events = DiagnosticEventLog()
    private var sessionNumbers: [SessionID: Int] = [:]
    /// When the app started keeping events: the bundle's "uptime".
    var startedAt: Date?

    /// Creates an empty center.
    public init() {}

    /// The number a session goes by in a bundle: 1 for the first one seen, and so on. A session's title
    /// and directory are never in a bundle.
    func number(of session: SessionID) -> Int {
        if let number = sessionNumbers[session] { return number }
        let number = sessionNumbers.count + 1
        sessionNumbers[session] = number
        return number
    }

    /// Notes an event: its kind, a tool's name and whether the tool succeeded. Nothing else is kept.
    func record(_ event: AgentEvent, agent: AgentKind, session: SessionID, at time: Date) {
        events.record(DiagnosticEvent(event, agent: agent, session: number(of: session), at: time))
    }
}

/// The diagnostic bundle (design §23.1): what Help → "Create Diagnostic Bundle…" shows.
extension AppModel {
    /// Starts keeping the events for a bundle; the model calls it once when it is created.
    func wireDiagnostics() {
        diagnostics.startedAt = sessions.dependencies.now()
        sessions.onAgentEvent = { [weak self] event, agent, session in
            guard let self else { return }
            self.diagnostics.record(event, agent: agent, session: session, at: self.sessions.dependencies.now())
        }
    }

    /// Opens the window that shows a diagnostic bundle (Help menu, palette).
    public func openDiagnostics() {
        diagnostics.onOpen?()
    }

    /// The bundle as the text the user reads, copies or saves; scrubbed line by line.
    public func diagnosticText() async -> String {
        let report = await diagnosticReport()
        let services = diagnostics.services
        return DiagnosticReportRenderer.markdown(report) { services?.scrub($0) ?? $0 }
    }

    /// Gathers a bundle: what the model knows — in counts, never in names — and what the app's services
    /// read from the system.
    public func diagnosticReport() async -> DiagnosticReport {
        let now = sessions.dependencies.now()
        var report = DiagnosticReport(generatedAt: now)
        report.application = applicationEntries(at: now)
        report.events = diagnostics.events.events
        report.autopilotDecisions = await decisionCounts()
        let profiles = accounts.accounts
        guard let services = diagnostics.services else {
            report.accounts = profiles.enumerated().map { index, profile in
                account(profile, number: index + 1, hooks: "unknown", cliVersion: "unknown")
            }
            return report
        }
        report.versions = services.versions()
        report.bridge = services.bridge()
        report.performance = services.performance()
        report.settings =
            services.settings() + [
                .init("pull requests in the sidebar", showsPullRequests ? "on" : "off"),
                .init("simulator pane (experimental)", embedsSimulators ? "on" : "off"),
            ]
        report.tools = await services.tools()
        for (index, profile) in profiles.enumerated() {
            let version = await services.cliVersion(of: profile)
            report.accounts.append(
                account(profile, number: index + 1, hooks: services.hookState(of: profile), cliVersion: version))
        }
        report.log = await services.log(limit: DiagnosticsCenter.logLines)
        return report
    }

    /// A profile as a bundle shows it: without its name, its directory, its models or its server's address.
    /// Of its limits only the names of the windows its CLI reported go in, not how full they are.
    private func account(_ profile: AccountProfile, number: Int, hooks: String, cliVersion: String)
        -> DiagnosticReport.Account
    {
        var account = DiagnosticReport.Account(
            number: number, agent: profile.agent, kind: profile.isLocal ? "local server" : "cloud", hooks: hooks,
            cliVersion: cliVersion, offersKovanTools: profile.offersKovanTools,
            deviceTools: profile.deviceTools.sorted().map(\.rawValue))
        account.limits = accounts.usage[profile.id]?.ordered.map(\.id) ?? []
        return account
    }

    /// The window's content in numbers.
    private func applicationEntries(at now: Date) -> [DiagnosticReport.Entry] {
        let runtimes = Array(sessions.sessions.values)
        func tally(_ names: [String]) -> String {
            let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
            return counts.isEmpty
                ? "none" : counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
        var entries: [DiagnosticReport.Entry] = []
        if let startedAt = diagnostics.startedAt {
            entries.append(.init("uptime", "\(Int(now.timeIntervalSince(startedAt))) s"))
        }
        entries += [
            .init("groups", String(workspace.groups.count)),
            .init("sessions", String(runtimes.count)),
            .init(
                "sessions by agent", tally(runtimes.map { $0.meta.agent == .none ? "shell" : $0.meta.agent.rawValue })),
            .init("sessions by status", tally(runtimes.map(\.meta.status.rawValue))),
            .init("groups with split panes", String(paneLayouts.count)),
            .init("editor tabs", String(editors.documents.count)),
            .init("changes tabs", String(changes.panes.count)),
            .init("browser tabs", String(browser.pages.count)),
            .init("device tabs", String(devices.screens.screens.count)),
            .init("sessions in a linked worktree", String(runtimes.count { $0.context.worktree != nil })),
        ]
        return entries
    }
}
