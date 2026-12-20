import Foundation
import KovanCore
import Observation

/// State and intents of the autopilot's decision log screen (F7-CORE-02, ADR-0036 item 11): the switch, the numbers,
/// the tables per group and per rule, deleting and exporting. Reading, deleting and writing the export happen off
/// the main actor; nothing is sent anywhere.
@MainActor
@Observable
public final class AutopilotDecisionsScreenModel: OverlayKeyHandling {
    /// The file formats of an export.
    public enum ExportKind: String, Sendable {
        case markdown, json

        /// The file extension.
        public var fileExtension: String { self == .markdown ? "md" : "json" }
    }

    /// What the screen holds of the log.
    public struct Snapshot: Equatable, Sendable {
        /// The numbers of the readable rows.
        public var summary: AutopilotDecisionSummary
        /// The rows of the store, readable or not.
        public var total: Int
        /// The rows this version can read.
        public var readable: Int
        /// Rows of a newer version that this one cannot read.
        public var unreadable: Int { max(0, total - readable) }
    }

    /// Where loading stands.
    public enum Load: Equatable, Sendable {
        /// Reading the log.
        case loading
        /// The numbers.
        case loaded(Snapshot)
        /// The log could not be read.
        case failed
        /// The app has no log (a build that keeps none).
        case unavailable
    }

    /// One row of the per-group table.
    public struct GroupRow: Equatable, Sendable {
        /// The group's name, or nil for a group that was deleted.
        public var name: String?
        /// Its counts.
        public var counts: AutopilotDecisionSummary.Counts
    }

    /// One row of the per-rule table.
    public struct RuleRow: Equatable, Sendable {
        /// The rule.
        public var rule: PolicyRule
        /// How many rows.
        public var count: Int
    }

    /// Where the log stands.
    public private(set) var load: Load = .loading
    /// Whether the question before deleting is shown.
    public private(set) var isConfirmingDelete = false
    /// Whether an export is being written.
    public private(set) var isExporting = false
    /// Whether the last export or deletion failed.
    public private(set) var operationFailed = false
    /// Closes the screen; set by whoever presents it.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?
    /// Asks the user where to save an export (a save panel; nil when cancelled); set by the app.
    @ObservationIgnored public var exportDestination: (@MainActor (_ suggestedName: String, ExportKind) async -> URL?)?
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var generation = 0

    /// Creates the screen model.
    public init(app: AppModel) {
        self.app = app
    }

    // MARK: Reading

    /// Whether decisions are being recorded.
    public var keeps: Bool { app.keepsAutopilotDecisions }

    /// The numbers, when loaded.
    public var snapshot: Snapshot? {
        if case .loaded(let snapshot) = load { snapshot } else { nil }
    }

    /// The per-group table, most rows first; the name is looked up in the workspace now.
    public var groupRows: [GroupRow] {
        (snapshot?.summary.byGroup ?? []).map {
            GroupRow(name: app.workspace.group($0.groupID)?.name, counts: $0.counts)
        }
    }

    /// The per-rule table, most rows first.
    public var ruleRows: [RuleRow] {
        (snapshot?.summary.byRule ?? []).map { RuleRow(rule: $0.rule, count: $0.count) }
    }

    // MARK: Intents

    /// Opens the screen and reads the log.
    @discardableResult
    public func present() -> Task<Void, Never> {
        isConfirmingDelete = false
        operationFailed = false
        return reload()
    }

    /// Reads the log again, off the main actor.
    @discardableResult
    public func reload() -> Task<Void, Never> {
        generation += 1
        let mine = generation
        guard let log = app.decisionLog else {
            load = .unavailable
            return Task {}
        }
        load = .loading
        return Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Snapshot? in
                guard let records = try? await log.records(), let total = try? await log.count() else { return nil }
                return Snapshot(
                    summary: AutopilotDecisionSummary(records: records), total: total, readable: records.count)
            }.value
            guard let self, self.generation == mine else { return }
            load = result.map(Load.loaded) ?? .failed
        }
    }

    /// Turns the recording on or off.
    public func setKeeps(_ keeps: Bool) {
        app.setKeepsAutopilotDecisions(keeps)
    }

    /// Asks for confirmation before the log is emptied.
    public func requestDelete() {
        isConfirmingDelete = true
    }

    /// Drops the question.
    public func cancelDelete() {
        isConfirmingDelete = false
    }

    /// Empties the log after the question was answered.
    @discardableResult
    public func confirmDelete() async -> Bool {
        isConfirmingDelete = false
        guard let log = app.decisionLog else { return false }
        let done = await Task.detached { (try? await log.deleteAll()) != nil }.value
        operationFailed = !done
        await reload().value
        return done
    }

    /// Writes the log as a file the user chooses; the file holds what ``AutopilotDecisionExport`` makes of the rows
    /// and nothing else.
    /// - Returns: whether a file was written; false when the user cancelled or the write failed.
    @discardableResult
    public func export(_ kind: ExportKind) async -> Bool {
        guard let log = app.decisionLog, let destination = exportDestination, !isExporting else { return false }
        let stamp = AutopilotDecisionsScreenModel.stamp(app.autopilot.now())
        guard let url = await destination("autopilot-decisions-\(stamp).\(kind.fileExtension)", kind) else {
            return false
        }
        isExporting = true
        defer { isExporting = false }
        let generated = app.autopilot.now()
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            do {
                let records = try await log.records()
                let data =
                    kind == .json
                    ? try AutopilotDecisionExport.json(records)
                    : Data(AutopilotDecisionExport.markdown(records, generatedAt: generated).utf8)
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
        operationFailed = !written
        return written
    }

    private static func stamp(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: Keys

    /// Handles a key; see ``OverlayKeyHandling``. `esc` drops the question, or closes the screen.
    public func handleKey(_ key: OverlayKey) -> Bool {
        guard key == .escape else { return false }
        if isConfirmingDelete { cancelDelete() } else { dismiss() }
        return true
    }

    /// Closes the screen.
    public func dismiss() {
        generation += 1
        isConfirmingDelete = false
        onDismiss?()
    }
}
