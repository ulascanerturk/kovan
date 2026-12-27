import Foundation
import KovanCore
import Observation

/// State and intents of the agent launcher (⌘T): which account, model, directory and group a new
/// agent tab starts with.
///
/// The launcher only gathers choices; ``start()`` hands them to ``SessionStore/openAgent(profile:model:in:cwd:)``.
@MainActor
@Observable
public final class AgentLauncherModel: OverlayKeyHandling {
    /// The fields the keyboard moves between.
    public enum Field: CaseIterable, Sendable {
        case account, model, directory, worktree, group
    }

    /// One choice in the model row: the CLI's default or a catalog model.
    public struct ModelChoice: Identifiable, Equatable, Sendable {
        /// `"default"` for the CLI's own default, else the model identifier.
        public let id: String
        /// The text on the chip.
        public let title: String
        /// The model to start with; nil lets the CLI decide.
        public let model: ModelRef?
    }

    /// The field that has the keyboard.
    public private(set) var field = Field.account
    /// The chosen account profile.
    public private(set) var selectedAccountID: AccountID?
    /// The chosen entry of ``modelChoices``.
    public private(set) var selectedModelChoiceID = AgentLauncherModel.defaultChoiceID
    /// The directory the agent starts in.
    public private(set) var directory = FileManager.default.homeDirectoryForCurrentUser
    /// The group the tab opens in.
    public private(set) var selectedGroupID: GroupID?

    /// Closes the launcher; set by whoever presents it.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?
    /// Opens the account profiles screen.
    @ObservationIgnored public var onManageAccounts: (@MainActor () -> Void)?
    /// Asks the user for a directory; nil when cancelled. Set by `App/`, which owns the panels.
    @ObservationIgnored public var chooseDirectory: (@MainActor (URL) async -> URL?)?

    /// Opening the agent in a new worktree of the directory's repository (ADR-0031).
    public let worktree: WorktreeChoice

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let services: any ProfileServicing

    static let defaultChoiceID = "default"

    /// Creates the launcher model.
    public init(app: AppModel, services: any ProfileServicing) {
        self.app = app
        self.services = services
        worktree = WorktreeChoice(center: app.worktrees)
    }

    // MARK: Reading

    /// The account profiles to choose from.
    public var accounts: [AccountProfile] { app.accounts.accounts }

    /// The groups to open the tab in.
    public var groups: [TabGroup] { app.workspace.groups }

    /// The chosen profile.
    public var selectedAccount: AccountProfile? { app.accounts.account(selectedAccountID) }

    /// The chosen group, or the first when the choice is gone.
    public var selectedGroup: TabGroup? {
        selectedGroupID.flatMap { app.workspace.group($0) } ?? groups.first
    }

    /// The CLI's default and the models the chosen account offers: its CLI's or local server's list, or what
    /// stands in for it until that answered (ADR-0038, ADR-0022).
    ///
    /// The profile's default model and the one already chosen stay in the list when it has neither, so a list
    /// that arrives late never turns a choice into the CLI's default.
    public var modelChoices: [ModelChoice] {
        var choices = [ModelChoice(id: Self.defaultChoiceID, title: Strings.text("launcher.model.default"), model: nil)]
        if let account = selectedAccount {
            choices += app.models(for: account).map {
                let model = ModelRef(
                    id: $0.id, displayName: $0.display, provider: account.provider,
                    contextWindow: $0.loadedContextWindow)
                return ModelChoice(id: $0.id, title: $0.display, model: model)
            }
            for id in [account.defaultModelID, selectedModelChoiceID].compactMap({ $0 })
            where !id.isEmpty && !choices.contains(where: { $0.id == id }) {
                let name = app.modelCatalog.model(id: id)?.model.display ?? id
                let model = ModelRef(id: id, displayName: name, provider: account.provider)
                choices.append(ModelChoice(id: id, title: name, model: model))
            }
        }
        return choices
    }

    /// What to say about the context the chosen local model runs with (ADR-0022); nil for a cloud
    /// account and for a model that is loaded with enough.
    public var localModelAdvice: LocalModelAdvice? {
        guard let account = selectedAccount, let server = account.localServer else { return nil }
        return LocalModelAdvice.advice(
            for: selectedModel?.id ?? account.defaultModelID, in: app.models(for: account), kind: server.kind)
    }

    /// The model the agent will start with; nil for the CLI's default.
    public var selectedModel: ModelRef? {
        modelChoices.first { $0.id == selectedModelChoiceID }?.model
    }

    /// Whether the build can start this profile's agent; the others are shown as "coming soon".
    public func isSupported(_ account: AccountProfile) -> Bool {
        services.supportedAgents.contains(account.agent)
    }

    /// Whether there is anything to launch: a chosen account whose agent has an adapter.
    public var canStart: Bool { selectedAccount.map(isSupported) ?? false }

    // MARK: Intents

    /// Opens the launcher fresh: the active session's account, directory and group are the defaults.
    public func present() {
        field = .account
        let active = app.sessions.activeSession?.meta
        let preferred = app.accounts.account(active?.accountID).flatMap { isSupported($0) ? $0 : nil }
        selectedAccountID = (preferred ?? accounts.first(where: isSupported))?.id
        directory = app.defaultAgentDirectory
        selectedGroupID = app.activeGroup?.id
        resetModel()
        worktree.reset()
        worktree.load(directory: directory)
        // "Open in a worktree" comes for the name.
        if worktree.isOn { field = .worktree }
        // Opening the launcher asks a local profile's server for its models again; a CLI when it is time.
        if let account = selectedAccount { app.loadModels(for: account, again: account.isLocal) }
    }

    /// Chooses an account; the model falls back to the account's default.
    public func selectAccount(_ id: AccountID) {
        guard let account = app.accounts.account(id), isSupported(account), id != selectedAccountID else { return }
        selectedAccountID = id
        resetModel()
        app.loadModels(for: account)
    }

    /// Chooses a model entry.
    public func selectModelChoice(_ id: String) {
        guard modelChoices.contains(where: { $0.id == id }) else { return }
        selectedModelChoiceID = id
    }

    /// Chooses the group the tab opens in.
    public func selectGroup(_ id: GroupID) {
        guard app.workspace.group(id) != nil else { return }
        selectedGroupID = id
    }

    /// Chooses the directory directly.
    public func setDirectory(_ url: URL) {
        directory = url
        worktree.load(directory: url)
    }

    /// Gives the keyboard to a field.
    public func focus(_ field: Field) {
        self.field = field
    }

    /// Asks for a directory and takes it when one is chosen.
    public func pickDirectory() async {
        focus(.directory)
        guard let chosen = await chooseDirectory?(directory) else { return }
        setDirectory(chosen)
    }

    /// Starts the agent and closes the launcher. A failure appears in ``AppModel/lastError``.
    /// - Returns: the task that opens the tab, or nil when no account is chosen.
    @discardableResult
    public func start() -> Task<Void, Never>? {
        guard let account = selectedAccount, isSupported(account) else { return nil }
        // A worktree needs a name Git accepts: say what is wrong instead of starting.
        guard worktree.canStart else {
            worktree.reportIssue()
            field = .worktree
            return nil
        }
        let model = selectedModel
        let group = selectedGroup?.id
        let cwd = directory
        // Close first: the keyboard focus goes back to where it was, then the new tab takes it.
        onDismiss?()
        guard worktree.isOn else { return app.launchAgent(profile: account, model: model, in: group, cwd: cwd) }
        let app = app
        let choice = worktree
        return Task {
            // What is known about the name (does its branch exist, is there a setup script) is read first.
            let plan = await choice.plan()
            await app.launchAgent(profile: account, model: model, in: group, cwd: cwd, worktree: plan).value
        }
    }

    /// Handles a key; see ``OverlayKeyHandling``.
    public func handleKey(_ key: OverlayKey) -> Bool {
        switch key {
        case .escape:
            onDismiss?()
        case .tab:
            cycleField(forward: true)
        case .backtab:
            cycleField(forward: false)
        case .return:
            if canStart { start() } else { onManageAccounts?() }
        case .up:
            move(-1, vertical: true)
        case .down:
            move(1, vertical: true)
        case .left, .right:
            // In the worktree's name the arrows move the caret.
            if field == .worktree { return false }
            move(key == .left ? -1 : 1, vertical: false)
        case .space:
            if field == .worktree {
                // Space ticks the box; once it is ticked the key belongs to the name field.
                guard !worktree.isOn else { return false }
                worktree.setOn(true)
                return true
            }
            guard field == .directory else { return false }
            Task { await pickDirectory() }
        }
        return true
    }

    // MARK: Private

    private func resetModel() {
        let preferred = selectedAccount?.defaultModelID ?? ""
        selectedModelChoiceID = preferred.isEmpty ? Self.defaultChoiceID : preferred
    }

    private func cycleField(forward: Bool) {
        let fields = canStart ? Field.allCases.filter { $0 != .worktree || worktree.isOffered } : [.account]
        guard let index = fields.firstIndex(of: field) else { return }
        field = fields[(index + (forward ? 1 : fields.count - 1)) % fields.count]
    }

    private func move(_ step: Int, vertical: Bool) {
        switch field {
        case .account:
            guard vertical, let index = accounts.firstIndex(where: { $0.id == selectedAccountID }) else { return }
            var next = index + step
            // Skip the profiles that cannot be started.
            while accounts.indices.contains(next), !isSupported(accounts[next]) { next += step }
            if accounts.indices.contains(next) { selectAccount(accounts[next].id) }
        case .model:
            let choices = modelChoices
            guard let index = choices.firstIndex(where: { $0.id == selectedModelChoiceID }) else { return }
            let next = index + step
            if choices.indices.contains(next) { selectedModelChoiceID = choices[next].id }
        case .group:
            guard let index = groups.firstIndex(where: { $0.id == selectedGroup?.id }), !groups.isEmpty else { return }
            selectedGroupID = groups[(index + step + groups.count) % groups.count].id
        case .directory, .worktree:
            break
        }
    }
}
