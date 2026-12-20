import Foundation
import KovanCore
import Observation

/// The state and intents of the autopilot's rules screen (F7-UI-03, ADR-0036 "kurallar ekranı", design §15.11):
/// the rule set of one tab group, its command list with the state of every file a line points at, and its extra
/// protected paths.
///
/// The group's rules are never copied: every read goes to ``AppModel/workspace`` and every write re-reads the
/// group's current rules, changes one thing and stores the result. The questions the disk must answer (digests of
/// the files of a line, the evaluator's preflight) are asked off the main actor, and an answer that arrives after
/// the group, its rules or the project directory changed is thrown away.
@MainActor
@Observable
public final class AutopilotRulesScreenModel: OverlayKeyHandling {
    /// The group the screen edits; nil while the screen is closed.
    public private(set) var groupID: GroupID?
    /// The command line being typed.
    public var commandDraft = "" { didSet { if commandRefusal != nil { commandRefusal = nil } } }
    /// The extra protected path being typed.
    public var pathDraft = "" { didSet { if pathIssue != nil { pathIssue = nil } } }
    /// The budget's automatic turns as typed. A whole number in range is stored at once; anything else shows
    /// ``turnsBudgetIsInvalid`` and changes nothing.
    public var budgetTurnsDraft = "" { didSet { if !syncingBudget { applyBudget(.turns) } } }
    /// The budget's minutes as typed.
    public var budgetMinutesDraft = "" { didSet { if !syncingBudget { applyBudget(.minutes) } } }
    /// Whether ``budgetTurnsDraft`` is not a whole number from 0 to 1000.
    public private(set) var turnsBudgetIsInvalid = false
    /// Whether ``budgetMinutesDraft`` is not a whole number from 0 to 1440.
    public private(set) var minutesBudgetIsInvalid = false
    @ObservationIgnored private var syncingBudget = false
    /// Why the last attempt to add a command line failed; cleared by the next attempt and by editing the draft.
    public private(set) var commandRefusal: CommandRefusal?
    /// Why the last attempt to add a protected path failed.
    public private(set) var pathIssue: AutopilotRulesEditing.ProtectedPathIssue?
    /// Whether a command line is being checked against the disk.
    public private(set) var isAdding = false
    /// The directory the user picked; ``selectedDirectory`` falls back when it is no longer on offer.
    private var chosenDirectory: URL?
    /// What the file lists below were computed for, and the lists.
    private var loaded: (context: Context, files: [[UInt32]: FilesState])?
    /// The lines whose files are being read again before approval, and those whose approval found a change.
    private var approving: Set<[UInt32]> = []
    private var staleNotices: Set<[UInt32]> = []
    /// Counts the refreshes; only the latest one may store its answer.
    @ObservationIgnored private var refreshGeneration = 0

    /// Closes the screen; set by whoever presents it.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?
    @ObservationIgnored private let app: AppModel

    /// Creates the screen model.
    public init(app: AppModel) {
        self.app = app
    }

    /// What a computed answer depends on: the group, its rules and the project directory.
    private struct Context: Equatable {
        var group: GroupID
        var rules: AutopilotGroupRules
        var directory: String?
    }

    /// Why a command line was not added. The screen shows ``messageKey`` (and ``arguments``) in the user's language.
    public enum CommandRefusal: Equatable, Sendable {
        /// The line itself is not acceptable.
        case line(AutopilotRulesEditing.CommandIssue)
        /// The group has no local agent session with a project, or the disk cannot be asked.
        case noProject
        /// The directory is not a usable project.
        case notAProject
        /// Words of the line point at project files that cannot be recorded.
        case unusableFiles([String])
        /// The evaluator itself would not approve the line: its rule.
        case preflight(PolicyRule)
    }

    /// How the files of a listed line stand, as the screen shows them.
    public enum FilesState: Equatable, Sendable {
        /// Not computed yet (or being computed again).
        case loading
        /// There is no project directory to measure the files against.
        case noProject
        /// The state of every file the line points at; empty when it points at none.
        case files([AutopilotRulesEditing.FileStatus])
    }

    // MARK: Reading

    /// The group being edited, if it still exists.
    public var group: TabGroup? { groupID.flatMap { app.workspace.group($0) } }

    /// Whether the screen is open for a group that still exists; the view closes the screen when it turns false.
    public var groupExists: Bool { group != nil }

    /// The group's rules now.
    public var rules: AutopilotGroupRules { group?.autopilotRules ?? .default }

    /// The project directories the screen offers: where the local agent sessions of the group were started,
    /// without duplicates, in sidebar order.
    public var directories: [URL] {
        guard let groupID else { return [] }
        var seen: Set<String> = []
        var result: [URL] = []
        for session in app.sessions.sessions(in: groupID) {
            guard let directory = Self.projectDirectory(of: session), seen.insert(directory.path).inserted else {
                continue
            }
            result.append(directory)
        }
        return result
    }

    /// The directory the files are measured against: the user's choice while it is still offered, else the one of
    /// the session in front when it qualifies, else the first. Nil without any. Not stored anywhere.
    public var selectedDirectory: URL? {
        let offered = directories
        if let chosenDirectory, offered.contains(where: { $0.path == chosenDirectory.path }) { return chosenDirectory }
        return defaultDirectory(among: offered)
    }

    /// The state of the files of a listed line (by its text).
    public func filesState(of command: ApprovedCommand) -> FilesState {
        guard let loaded, loaded.context == context else { return .loading }
        return loaded.files[command.lineKey] ?? .loading
    }

    /// Whether "approve the new content" is offered for a line: its files are known, one is changed, missing or
    /// unrecorded, and none cannot be checked.
    public func canReapprove(_ command: ApprovedCommand) -> Bool {
        guard case .files(let files) = filesState(of: command), !files.isEmpty else { return false }
        var needsApproval = false
        for file in files {
            switch file.state {
            case .unusable: return false
            case .unchanged: break
            case .changed, .missing, .unrecorded: needsApproval = true
            }
        }
        return needsApproval
    }

    /// Whether the extra protected path covers the whole project.
    public func protectsEverything(_ entry: String) -> Bool {
        AutopilotRulesEditing.protectsEverything(entry)
    }

    // MARK: Opening

    /// Opens the screen for a group and reads its files' state.
    @discardableResult
    public func present(group: GroupID) -> Task<Void, Never> {
        groupID = group
        commandDraft = ""
        pathDraft = ""
        commandRefusal = nil
        pathIssue = nil
        isAdding = false
        loaded = nil
        approving = []
        staleNotices = []
        chosenDirectory = nil
        syncBudgetDrafts()
        chosenDirectory = selectedDirectory
        guard self.group != nil else {
            dismiss()
            return Task {}
        }
        return refresh()
    }

    /// Picks the project directory the files are measured against and asks the disk again.
    @discardableResult
    public func selectDirectory(_ directory: URL) -> Task<Void, Never> {
        chosenDirectory = directory.standardizedFileURL
        staleNotices = []
        commandRefusal = nil
        return refresh()
    }

    /// Asks the disk again for the state of every listed file.
    @discardableResult
    public func refresh() -> Task<Void, Never> {
        guard let groupID else { return Task {} }
        guard group != nil else {
            dismiss()
            return Task {}
        }
        refreshGeneration += 1
        let generation = refreshGeneration
        let asked = Context(group: groupID, rules: rules, directory: selectedDirectory?.path)
        guard let directory = asked.directory, let fileSystem = app.policyFileSystem else {
            loaded = (
                asked, Dictionary(asked.rules.commands.map { ($0.lineKey, FilesState.noProject) }) { first, _ in first }
            )
            return Task {}
        }
        let commands = asked.rules.commands
        return Task { [weak self] in
            let answer = await Task.detached(priority: .userInitiated) {
                commands.map {
                    (
                        $0.lineKey,
                        AutopilotRulesEditing.fileStates(of: $0, sessionDirectory: directory, fileSystem: fileSystem)
                    )
                }
            }.value
            guard let self, generation == refreshGeneration else { return }
            if asked == context {
                let states = answer.map { ($0.0, $0.1.map(FilesState.files) ?? .noProject) }
                loaded = (asked, Dictionary(states) { first, _ in first })
            } else if group != nil {
                // Something changed while the disk was being asked: the answer is no use, ask again.
                refresh()
            } else {
                dismiss()
            }
        }
    }

    /// Asks the disk again only when what is shown was computed for other rules, group or directory.
    public func refreshIfStale() {
        guard groupID != nil else { return }
        guard group != nil else {
            dismiss()
            return
        }
        if loaded?.context != context { refresh() }
    }

    // MARK: Rule set

    /// Sets the rule set of the group; "unrestricted" asks first (see ``AppModel/setAutopilotRuleSet(_:for:)``).
    @discardableResult
    public func setRuleSet(_ ruleSet: AutopilotRuleSet) async -> Bool {
        guard let groupID else { return false }
        let done = await app.setAutopilotRuleSet(ruleSet, for: groupID)
        refreshIfStale()
        return done
    }

    // MARK: Budget

    private enum BudgetField { case turns, minutes }

    /// Shows the group's stored budget in the two fields.
    private func syncBudgetDrafts() {
        syncingBudget = true
        defer { syncingBudget = false }
        budgetTurnsDraft = String(rules.budget.automaticTurns)
        budgetMinutesDraft = String(rules.budget.minutes)
        turnsBudgetIsInvalid = false
        minutesBudgetIsInvalid = false
    }

    /// A whole number in `range`, written with digits only; nil for anything else.
    private static func wholeNumber(_ text: String, in range: ClosedRange<Int>) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 6, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
            let value = Int(trimmed), range.contains(value)
        else { return nil }
        return value
    }

    /// Stores the typed value through the same targeted change as every other edit, or flags the field.
    private func applyBudget(_ field: BudgetField) {
        guard groupID != nil else { return }
        switch field {
        case .turns:
            guard let value = Self.wholeNumber(budgetTurnsDraft, in: AutopilotBudget.turnRange) else {
                turnsBudgetIsInvalid = true
                return
            }
            turnsBudgetIsInvalid = false
            change { $0.budget.automaticTurns = value }
        case .minutes:
            guard let value = Self.wholeNumber(budgetMinutesDraft, in: AutopilotBudget.minuteRange) else {
                minutesBudgetIsInvalid = true
                return
            }
            minutesBudgetIsInvalid = false
            change { $0.budget.minutes = value }
        }
    }

    // MARK: Command list

    /// Adds the typed command line to the list: validates it, finds the files it points at, asks the evaluator
    /// whether it would approve the line and records the digest of every file.
    /// - Returns: whether the line was added; ``commandRefusal`` says why not.
    @discardableResult
    public func addCommand() async -> Bool {
        guard !isAdding, let groupID, group != nil else { return false }
        commandRefusal = nil
        let draft = commandDraft
        if let issue = AutopilotRulesEditing.commandIssue(draft, existing: rules.commands) {
            commandRefusal = .line(issue)
            return false
        }
        guard let directory = selectedDirectory?.path, let fileSystem = app.policyFileSystem else {
            commandRefusal = .noProject
            return false
        }
        isAdding = true
        defer { isAdding = false }
        let text = AutopilotRulesEditing.listedText(draft)
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.examine(text, directory: directory, fileSystem: fileSystem)
        }.value
        // The group or the directory changed while the disk was being asked: the answer belongs to another screen.
        guard self.groupID == groupID, group != nil, selectedDirectory?.path == directory else { return false }
        switch outcome {
        case .refused(let refusal):
            commandRefusal = refusal
            return false
        case .accepted(let command):
            var current = rules
            // Two additions may have raced: look again at the list as it is now.
            if let issue = AutopilotRulesEditing.commandIssue(text, existing: current.commands) {
                commandRefusal = .line(issue)
                return false
            }
            current.commands.append(command)
            app.workspace.setAutopilotRules(current, for: groupID)
            commandDraft = ""
            refresh()
            return true
        }
    }

    private enum Examination: Sendable {
        case refused(CommandRefusal)
        case accepted(ApprovedCommand)
    }

    /// The disk-bound half of adding a line; runs off the main actor.
    private nonisolated static func examine(_ text: String, directory: String, fileSystem: PolicyFileSystem)
        -> Examination
    {
        guard
            let found = AutopilotRulesEditing.files(
                ofCommand: text, sessionDirectory: directory, fileSystem: fileSystem)
        else { return .refused(.notAProject) }
        guard found.unusable.isEmpty else { return .refused(.unusableFiles(found.unusable)) }
        let command = ApprovedCommand(
            text: text, scriptDigests: Dictionary(found.files.map { ($0.path, $0.digest) }) { first, _ in first },
            allowsSandboxEscape: false)
        // The evaluator is the judge: the line must pass exactly the way a real request for it would.
        let verdict = AutopilotPolicy.evaluate(
            .make(kind: .shell, command: text, workingDirectory: directory), toolName: "Bash",
            sessionDirectory: directory, rules: AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [command]),
            escapesSandbox: false, fileSystem: fileSystem)
        guard verdict == .allow(.listedCommand) else { return .refused(.preflight(verdict.rule)) }
        return .accepted(command)
    }

    /// Removes a line of the list.
    public func removeCommand(_ text: String) {
        change { $0.commands.removeAll { Self.same($0.text, text) } }
    }

    /// Turns "also approve outside Codex's sandbox" on or off for a line.
    public func setSandboxEscape(_ allowed: Bool, for text: String) {
        change { rules in
            guard let index = rules.commands.firstIndex(where: { Self.same($0.text, text) }) else { return }
            rules.commands[index].allowsSandboxEscape = allowed
        }
    }

    /// Records the digests the screen shows for a line, if the files still are what the screen shows: an unchanged
    /// file keeps its approved digest, a changed or unrecorded one takes the digest it was shown with, a missing
    /// one is dropped. Before writing, the files are read again off the main actor and compared, file by file, with
    /// what the screen shows; any difference writes nothing, refreshes the rows and sets ``hasStaleNotice(_:)``.
    /// Nothing is written either when the group, its rules or the directory changed while the disk was read.
    /// - Returns: whether the digests were written.
    @discardableResult
    public func reapprove(_ text: String) async -> Bool {
        guard let command = rules.commands.first(where: { Self.same($0.text, text) }), canReapprove(command),
            case .files(let shown) = filesState(of: command), let directory = selectedDirectory?.path,
            let fileSystem = app.policyFileSystem, let asked = context, !approving.contains(command.lineKey)
        else { return false }
        let key = command.lineKey
        approving.insert(key)
        defer { approving.remove(key) }
        let fresh = await Task.detached(priority: .userInitiated) {
            AutopilotRulesEditing.fileStates(of: command, sessionDirectory: directory, fileSystem: fileSystem)
        }.value
        guard groupID != nil, group != nil else { return false }
        guard context == asked else {
            refreshIfStale()
            return false
        }
        guard fresh == shown else {
            staleNotices.insert(key)
            refresh()
            return false
        }
        var digests: [String: String] = [:]
        for file in shown {
            switch file.state {
            case .unchanged: digests[file.path] = file.approved
            case .changed(let current), .unrecorded(let current): digests[file.path] = current
            case .missing, .unusable: break
            }
        }
        staleNotices.remove(key)
        change { rules in
            guard let index = rules.commands.firstIndex(where: { Self.same($0.text, text) }) else { return }
            rules.commands[index].scriptDigests = digests
        }
        return true
    }

    /// Whether a line's files are being read again before its digests are recorded.
    public func isApproving(_ command: ApprovedCommand) -> Bool { approving.contains(command.lineKey) }

    /// Whether the last approval of a line found its files changed while the user was looking.
    public func hasStaleNotice(_ command: ApprovedCommand) -> Bool { staleNotices.contains(command.lineKey) }

    /// Reads every file again at the user's request and forgets the notices about changed files.
    @discardableResult
    public func refreshByUser() -> Task<Void, Never> {
        staleNotices = []
        return refresh()
    }

    /// Whether two stored lines are the same sequence of Unicode scalars (Swift's `==` also equates canonically
    /// equivalent spellings, which the evaluator keeps apart).
    nonisolated static func same(_ left: String, _ right: String) -> Bool {
        left.unicodeScalars.elementsEqual(right.unicodeScalars)
    }

    // MARK: Protected paths

    /// Adds the typed path to the group's extra protected paths.
    /// - Returns: whether it was added; ``pathIssue`` says why not.
    @discardableResult
    public func addProtectedPath() -> Bool {
        guard group != nil else { return false }
        switch AutopilotRulesEditing.protectedPath(pathDraft, existing: rules.extraProtectedPaths) {
        case .failure(let issue):
            pathIssue = issue
            return false
        case .success(let entry):
            pathIssue = nil
            pathDraft = ""
            change { $0.extraProtectedPaths.append(entry) }
            return true
        }
    }

    /// Removes an extra protected path.
    public func removeProtectedPath(_ entry: String) {
        change { $0.extraProtectedPaths.removeAll { $0 == entry } }
    }

    // MARK: Keys

    /// Handles a key; see ``OverlayKeyHandling``. `esc` closes the screen.
    public func handleKey(_ key: OverlayKey) -> Bool {
        guard key == .escape else { return false }
        dismiss()
        return true
    }

    /// Closes the screen.
    public func dismiss() {
        groupID = nil
        loaded = nil
        refreshGeneration += 1
        onDismiss?()
    }

    // MARK: Helpers

    private var context: Context? {
        guard let groupID, group != nil else { return nil }
        return Context(group: groupID, rules: rules, directory: selectedDirectory?.path)
    }

    /// Applies one targeted change to the group's current rules and asks the disk again.
    private func change(_ edit: (inout AutopilotGroupRules) -> Void) {
        guard let groupID else { return }
        guard group != nil else {
            dismiss()
            return
        }
        var current = rules
        edit(&current)
        guard current != rules else { return }
        app.workspace.setAutopilotRules(current, for: groupID)
        refresh()
    }

    private func defaultDirectory(among offered: [URL]) -> URL? {
        if let groupID, let active = app.sessions.activeSessionID, let runtime = app.sessions.sessions[active],
            runtime.meta.groupID == groupID, let directory = Self.projectDirectory(of: runtime),
            offered.contains(where: { $0.path == directory.path })
        {
            return directory
        }
        return offered.first
    }

    /// The project of a local agent session, as a standardised file URL.
    private static func projectDirectory(of session: SessionRuntime) -> URL? {
        guard session.meta.agent != .none, session.meta.remoteHostID == nil, session.remoteTarget == nil,
            let directory = session.launchDirectory
        else { return nil }
        return directory.standardizedFileURL
    }
}

extension AutopilotRulesScreenModel.CommandRefusal {
    /// The String Catalog key of the sentence that says what to change.
    var messageKey: String {
        switch self {
        case .line(let issue): issue.messageKey
        case .noProject: "autopilot.rules.refusal.noProject"
        case .notAProject: "autopilot.rules.refusal.notAProject"
        case .unusableFiles: "autopilot.rules.refusal.unusableFiles"
        case .preflight: "autopilot.rules.refusal.preflight"
        }
    }

    /// The sentence, in the user's language.
    var message: String {
        switch self {
        case .unusableFiles(let words): Strings.format(messageKey, words.joined(separator: ", "))
        case .preflight(let rule): Strings.format(messageKey, rule.reason, rule.rawValue)
        default: Strings.text(messageKey)
        }
    }
}

extension AutopilotRulesEditing.CommandIssue {
    /// The String Catalog key of the sentence that says what to change.
    var messageKey: String {
        switch self {
        case .empty: "autopilot.rules.issue.command.empty"
        case .tooLong: "autopilot.rules.issue.command.tooLong"
        case .controlCharacter: "autopilot.rules.issue.command.controlCharacter"
        case .invisibleCharacter: "autopilot.rules.issue.command.invisibleCharacter"
        case .duplicate: "autopilot.rules.issue.command.duplicate"
        case .repeatedBlank: "autopilot.rules.issue.command.repeatedBlank"
        case .shellExpansion: "autopilot.rules.issue.command.shellExpansion"
        }
    }
}

extension AutopilotRulesEditing.ProtectedPathIssue {
    /// The String Catalog key of the sentence that says what to change.
    var messageKey: String {
        switch self {
        case .empty: "autopilot.rules.issue.path.empty"
        case .pattern: "autopilot.rules.issue.path.pattern"
        case .homeRelative: "autopilot.rules.issue.path.homeRelative"
        case .surroundingWhitespace: "autopilot.rules.issue.path.surroundingWhitespace"
        case .invisibleCharacter: "autopilot.rules.issue.path.invisibleCharacter"
        case .absolute: "autopilot.rules.issue.path.absolute"
        case .outsideProject: "autopilot.rules.issue.path.outsideProject"
        case .duplicate: "autopilot.rules.issue.path.duplicate"
        }
    }
}

extension ApprovedCommand {
    /// What tells a stored line from another: its Unicode scalars, not Swift's canonical `String` equality.
    var lineKey: [UInt32] { text.unicodeScalars.map(\.value) }
}
