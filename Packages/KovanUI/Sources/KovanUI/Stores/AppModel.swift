import AppKit
import Foundation
import KovanAgents
import KovanCore
import Observation

/// The stores of the main window and the reads that combine them.
@MainActor
@Observable
public final class AppModel {
    /// Tab groups and the account filter.
    public let workspace: WorkspaceStore
    /// Open sessions.
    public let sessions: SessionStore
    /// Account profiles.
    public let accounts: AccountStore
    /// Remote machine profiles (design §15.17).
    public let remoteHosts = RemoteHostStore()
    /// Files open in editor tabs (design §15.9).
    public let editors = EditorStore()
    /// The changes tabs of the sessions (design §15.10).
    public let changes = ChangesStore()
    /// The browser tabs of the sessions (design §15.12).
    public let browser = BrowserStore()
    /// What the worktree features need from the app (design §15.13).
    public let worktrees = WorktreeCenter()
    /// The simulators and emulators that can be started (design §15.14).
    public let devices = DeviceCenter()
    /// What is kept for a diagnostic bundle (design §23.1).
    public let diagnostics = DiagnosticsCenter()
    /// Reads working trees for the changes tabs; set by the app. Nil leaves them without content.
    public var workingTrees: (any WorkingTreeDiffing)? {
        get { changes.service }
        set { changes.service = newValue }
    }
    /// Whether the inspector (the right panel) is shown.
    public var isInspectorVisible = true { didSet { layout.scheduleSave() } }
    /// Whether the sidebar (the left panel) is shown.
    public var isSidebarVisible = true { didSet { layout.scheduleSave() } }
    /// The tab the inspector shows.
    public var inspectorTab: InspectorTab = .session { didSet { layout.scheduleSave() } }
    /// Each split group's tree of panes (design §15.4); written with the window state.
    var paneLayouts: [GroupID: PaneLayout] = [:] {
        didSet { if paneLayouts != oldValue { layout.scheduleSave() } }
    }
    /// The pane to focus in a group after the tab of its focused pane closed; see ``syncPanes()``.
    @ObservationIgnored var paneFocusAfterClose: [GroupID: TabRef] = [:]
    /// The shell that ⌘D is opening for a new pane.
    @ObservationIgnored var pendingPane: PendingPane?
    /// The pane layouts as they were last read or written; nil before the restore.
    @ObservationIgnored var lastStoredPaneLayout: StoredPaneLayout?
    /// Pane widths and the debounced writing of the window state (inspector, composer, widths).
    public let layout = WindowLayout()
    /// The model catalog the palette and the pane header menus offer models from; set by the app.
    @ObservationIgnored public var modelCatalog = ModelCatalog()
    /// Lists directories for the inspector's explorer; set by the app. Nil leaves the explorer empty.
    @ObservationIgnored public var explorerService: (any DirectoryListing)?
    /// Reads and writes the files of the editor tabs; set by the app. Nil opens nothing.
    public var textFiles: (any TextFileStoring)? {
        get { editors.files }
        set { editors.files = newValue }
    }
    /// Runs the side assistant of the inspector; set by the app. Nil leaves the assistant unavailable.
    @ObservationIgnored public var assistantService: (any AssistantServicing)?
    /// What the autopilot's rules may know about the disk (ADR-0036); set by the app. Nil makes every
    /// `approve` of the autopilot a request the rules leave to the user (fail closed).
    @ObservationIgnored public var policyFileSystem: PolicyFileSystem?
    /// How long the evaluation of a verdict may take before it counts as `ask` (a slow disk).
    @ObservationIgnored public var autopilotVerdictDeadline: Duration = .seconds(2)
    /// Asks before a group's autopilot rule set becomes "unrestricted", naming the group; set by the app.
    /// The answer is true to go on. Nil refuses the change (fail closed).
    @ObservationIgnored public var confirmUnrestrictedRules: (@MainActor (String) async -> Bool)?
    /// The side assistant's conversation: one per window, kept while tabs and groups change (ADR-0015).
    public let assistant = AssistantConversation()
    /// The account the assistant runs under; kept in `window.json`.
    public internal(set) var assistantAccountID: AccountID? { didSet { layout.scheduleSave() } }
    /// The catalog model the assistant uses, or nil for the CLI's default; kept in `window.json`.
    public internal(set) var assistantModelID: String? { didSet { layout.scheduleSave() } }
    /// The assistant's autopilot (ADR-0027): off at every launch, never stored.
    public let autopilot = AssistantAutopilot()
    /// Whether each message to the assistant carries the content of the tab in front.
    public var assistantIncludesContext = true { didSet { layout.scheduleSave() } }
    /// Whether the sidebar shows the open pull requests of the branches, asked with the user's `gh`
    /// (ADR-0024). Off unless the user turns it on; kept in `window.json`.
    public internal(set) var showsPullRequests = false { didSet { layout.scheduleSave() } }
    /// Whether an iOS simulator started from Kovan boots without a window and shows in a device pane
    /// (ADR-0034). Experimental and off unless the user turns it on; kept in `window.json`.
    public internal(set) var showsSimulatorPane = false { didSet { layout.scheduleSave() } }
    /// Whether the autopilot's decisions are written to the decision log (ADR-0036 item 11). Off unless the user
    /// turns it on; kept in `window.json`.
    public internal(set) var keepsAutopilotDecisions = false { didSet { layout.scheduleSave() } }
    /// The theme the user picked; kept in `window.json` (design §15.7).
    public internal(set) var theme = AppTheme.dark { didSet { layout.scheduleSave() } }
    /// Gives the app the appearance of a newly picked theme; set by the app.
    @ObservationIgnored public var onThemeChange: (@MainActor (AppTheme) -> Void)?
    /// The language the user picked; kept in `window.json` (design §15.19).
    public internal(set) var language = AppLanguage.system { didSet { layout.scheduleSave() } }
    /// Gives the texts and the menu bar a newly picked language; set by the app.
    @ObservationIgnored public var onLanguageChange: (@MainActor (AppLanguage) -> Void)?
    /// Where the decision log is kept; set by the app. Nil records nothing.
    @ObservationIgnored public var decisionLog: (any AutopilotDecisionLog)?
    /// The daily purge of old decision rows.
    @ObservationIgnored var decisionRetentionLoop: Task<Void, Never>?
    /// Opens the decision log screen; set by the window controller.
    @ObservationIgnored public var onOpenAutopilotDecisions: (@MainActor () -> Void)?
    /// Finds a branch's open pull request; set by the app. Nil shows none.
    @ObservationIgnored public var pullRequests: (any PullRequestLookup)?
    /// The TCP ports the processes under a shell listen on; set by the app. Nil shows none.
    @ObservationIgnored public var listeningPorts: (@Sendable (Int32) -> [UInt16])?
    /// The pull request of a repository and branch, and when it was asked for.
    @ObservationIgnored var pullRequestCache: [String: (info: PullRequestInfo?, at: Date)] = [:]
    /// The repositories and branches whose pull request is being asked for.
    @ObservationIgnored var pullRequestsAsking: Set<String> = []
    /// The periodic look at the sessions' context.
    @ObservationIgnored var contextLoop: Task<Void, Never>?
    /// How long a session's working tree must stay quiet before its size is read again (ADR-0024).
    @ObservationIgnored public var contextQuietPeriod: Duration = .seconds(1)
    /// The models each account's CLI listed for the assistant, in memory for this launch.
    public internal(set) var assistantModelLists: [AccountID: [CatalogModel]] = [:]
    /// Accounts whose model listing is under way.
    @ObservationIgnored var assistantModelsLoading: Set<AccountID> = []
    /// When each account was asked for its models in this launch (ADR-0038).
    @ObservationIgnored var modelListsAskedAt: [AccountID: Date] = [:]
    /// Asks an account's CLI for its limits; set by the app. Nil asks nothing (ADR-0038).
    @ObservationIgnored public var usageService: (any AccountUsageAsking)?
    /// The accounts whose CLI is being asked for limits, or is about to be.
    public internal(set) var usageAsking: Set<AccountID> = []
    /// When each account's CLI was asked for limits in this launch.
    @ObservationIgnored var usageAskedAt: [AccountID: Date] = [:]
    /// The accounts still to be asked, in order, and the task that asks them.
    @ObservationIgnored var usageQueue: [AccountID] = []
    @ObservationIgnored var usageLoop: Task<Void, Never>?
    /// Opens the settings of a terminal (the gear of the pane header); set by the window controller.
    @ObservationIgnored public var onOpenTerminalSettings: (@MainActor (SessionID) -> Void)?
    /// Asks the user before a session with work in progress is closed; set by the app. Without it
    /// such a session closes at once.
    @ObservationIgnored public var onConfirmClose: (@MainActor (SessionID) -> Void)?
    /// Opens the command palette; set by the window controller.
    @ObservationIgnored public var onOpenPalette: (@MainActor () -> Void)?
    /// Opens the agent launcher (⌘T); set by the window controller.
    @ObservationIgnored public var onOpenLauncher: (@MainActor () -> Void)?
    /// Opens the settings screen (⌘,); set by the window controller.
    @ObservationIgnored public var onOpenSettings: (@MainActor () -> Void)?
    /// Opens the account profiles screen; set by the window controller.
    @ObservationIgnored public var onOpenAccounts: (@MainActor () -> Void)?
    /// Opens the window that lists every account's limits; set by the app.
    @ObservationIgnored public var onOpenAccountLimits: (@MainActor () -> Void)?
    /// Opens the remote machines screen; set by the window controller.
    @ObservationIgnored public var onOpenRemoteHosts: (@MainActor () -> Void)?
    /// Opens the autopilot's rules screen for a group; set by the window controller.
    @ObservationIgnored public var onOpenAutopilotRules: (@MainActor (GroupID) -> Void)?
    /// Shows a notification a session asked for with `kovan notify`; set by the app (design §11.5).
    @ObservationIgnored public var onScriptNotification: (@MainActor (SystemNotification) -> Void)?
    /// Kovan's version, for `kovan status`; set by the app.
    @ObservationIgnored public var appVersion = ""
    /// How many `kovan` commands each session sent lately, for the rate limits.
    @ObservationIgnored var controlLimiter = ControlRateLimiter()
    /// Shows or hides the inspector pane; set by the window controller, which owns the split view.
    @ObservationIgnored public var onToggleInspector: (@MainActor () -> Void)?
    /// Shows or hides the sidebar pane; set by the window controller, which owns the split view.
    @ObservationIgnored public var onToggleSidebar: (@MainActor () -> Void)?

    @ObservationIgnored let persistence: PersistencePorts?
    @ObservationIgnored let writer = PersistenceWriter()

    /// Creates the model.
    /// - Parameter persistence: the repositories to write through; nil keeps everything in memory.
    public init(
        workspace: WorkspaceStore,
        sessions: SessionStore,
        accounts: AccountStore,
        persistence: PersistencePorts? = nil
    ) {
        self.workspace = workspace
        self.sessions = sessions
        self.accounts = accounts
        self.persistence = persistence
        decisionLog = persistence?.decisionLog
        writer.onError = { [weak self] error in self?.lastError = error.localizedDescription }
        sessions.onActiveSessionChanged = { [weak self, weak workspace] id in
            workspace?.setActiveSession(id)
            // A terminal that is focused takes the content area from an editor, a changes or a browser tab.
            if id != nil { self?.clearFront(except: nil) }
            self?.syncPanes()
        }
        // The terminal behind an editor goes to the background, unless it is a pane beside it.
        editors.onActivate = { [weak self] _ in
            self?.clearFront(except: .editor)
            self?.syncPanes()
        }
        // A changes tab in front takes the place of an editor in front, and the other way round.
        changes.onActivate = { [weak self] _ in
            self?.clearFront(except: .changes)
            self?.syncPanes()
        }
        changes.onClosed = { [weak self] _ in self?.panesChanged() }
        changes.onFrontReleased = { [weak sessions] in
            if let id = sessions?.activeSessionID { sessions?.focus(id) }
        }
        changes.focusSuccessor = { [weak self] session in
            guard let self, let group = self.sessions.sessions[session]?.meta.groupID else { return false }
            return self.takeFocusAfterClose(in: group)
        }
        changes.directory = { [weak sessions] id in sessions?.sessions[id]?.meta.workingDirectory }
        wireBrowser()
        sessions.onSessionAdded = { [weak self] id in self?.sessionAdded(id) }
        sessions.onWorkingTreeMayHaveChanged = { [weak self] id in
            self?.changesMayBeStale(id)
            self?.sessionContextMayHaveChanged(id)
        }
        // The agent has the comments now; or it is gone, and they can be changed again.
        sessions.onPromptDelivered = { [weak self] id, origin in self?.promptDelivered(to: id, origin: origin) }
        sessions.onPromptDropped = { [weak self] id in self?.changes.setCommentsQueued(false, in: id) }
        sessions.onAutopilotPromptRefused = { [weak self] id, reason in self?.autopilotPromptRefused(id, reason) }
        sessions.onStateChanged = { [weak self] id, old, new in self?.sessionStateChanged(id, from: old, to: new) }
        editors.onClosed = { [weak self] _ in self?.panesChanged() }
        sessions.onMembershipChanged = { [weak self] in self?.panesChanged() }
        // The tab in front closed: the pane beside it takes the focus before a tab from outside does.
        sessions.focusSuccessor = { [weak self] group in self?.takeFocusAfterClose(in: group) ?? false }
        editors.focusSuccessor = { [weak self] group in self?.takeFocusAfterClose(in: group) ?? false }
        editors.onFrontReleased = { [weak sessions] in
            if let id = sessions?.activeSessionID { sessions?.focus(id) }
        }
        editors.openExternally = { url in NSWorkspace.shared.open(url) }
        sessions.accountProfile = { [weak accounts] id in accounts?.account(id) }
        sessions.remoteHost = { [weak remoteHosts] id in remoteHosts?.host(id) }
        remoteHosts.onWillRemove = { [weak sessions] id in sessions?.remoteHostRemoved(id) }
        accounts.onWillRemove = { [weak self, weak sessions] id in
            sessions?.accountRemoved(id)
            if self?.workspace.accountFilter == id { self?.setAccountFilter(nil) }
            if self?.assistantAccountID == id { self?.selectAssistantAccount(nil) }
        }
        layout.onSave = { [weak self] in self?.saveLayout() }
        sessions.onAccountUsage = { [weak accounts, weak sessions] id, usage in
            accounts?.setUsage(usage, for: id, at: sessions?.dependencies.now() ?? Date())
        }
        sessions.onTurnEnded = { [weak self] id in self?.turnEnded(for: id) }
    }

    /// Loads the workspace, groups, accounts and sessions of the last launch.
    /// - Returns: true when at least one group was restored.
    @discardableResult
    public func restore() async -> Bool {
        guard let persistence else { return false }
        do {
            let record = try await persistence.workspace.loadDefaultWorkspace()
            restoreLayout(from: record)
            let groups = try await persistence.workspace.loadGroups(in: record.id)
            let metas = try await persistence.sessions.loadSessions()
            accounts.replaceAll(try await persistence.accounts.loadAccounts())
            // Limits that cannot be read are no reason to lose the workspace: they come back with the next report.
            accounts.restoreUsage(
                (try? await persistence.accounts.loadUsage()) ?? [:], at: sessions.dependencies.now())
            restoreAccountFilter(layout.preferences?.load()?.accountFilterID)
            accounts.attach(persistence.accounts, writer: writer)
            if let repository = persistence.remoteHosts {
                // Profiles that cannot be read are no reason to lose the workspace.
                remoteHosts.replaceAll((try? await repository.loadHosts()) ?? [])
                remoteHosts.attach(repository, writer: writer)
            }
            workspace.attach(persistence.workspace, writer: writer, record: record, groups: groups)
            let known = Set(groups.map(\.id))
            sessions.attach(
                persistence.sessions, writer: writer, restoring: metas.filter { known.contains($0.groupID) })
            // A layout that cannot be read is no reason to lose the workspace: it opens without panes.
            let panes = try? await persistence.workspace.loadPaneLayout(for: record.id)
            layout.isRestoring = true
            restorePaneLayouts(panes.flatMap(StoredPaneLayout.decode))
            layout.isRestoring = false
            if let active = record.activeSessionID, sessions.sessions[active] != nil {
                sessions.focus(active)
            } else if let first = orderedSessions.first {
                sessions.focus(first.id)
            }
            return !groups.isEmpty
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Ends every process and writes pending changes; the sessions stay for the next launch.
    public func shutdown() async {
        layout.flush()
        await sessions.shutdown()
    }

    /// Applies the window state of the last launch: the record's inspector and sidebar width; the
    /// sidebar's visibility, the inspector width and tab and the assistant's choices from the preferences
    /// store.
    private func restoreLayout(from record: WorkspaceRecord) {
        layout.isRestoring = true
        defer { layout.isRestoring = false }
        let preferences = layout.preferences?.load()
        isInspectorVisible = record.inspectorOpen
        isSidebarVisible = preferences?.sidebarVisible ?? true
        layout.restore(sidebar: record.sidebarWidth, inspector: preferences?.inspectorWidth)
        inspectorTab = preferences?.inspectorTab ?? .session
        assistantAccountID = preferences?.assistantAccountID
        assistantModelID = preferences?.assistantModelID
        assistantIncludesContext = preferences?.assistantIncludesContext ?? true
        showsPullRequests = preferences?.showsPullRequests ?? false
        showsSimulatorPane = preferences?.showsSimulatorPane ?? false
        keepsAutopilotDecisions = preferences?.keepsAutopilotDecisions ?? false
        layout.onRestored?()
    }

    private func saveLayout() {
        savePaneLayouts()
        workspace.setLayout(sidebarWidth: layout.sidebarWidth, inspectorOpen: isInspectorVisible)
        layout.preferences?.save(
            WindowPreferences(
                inspectorWidth: layout.inspectorWidth, inspectorTab: inspectorTab, sidebarVisible: isSidebarVisible,
                assistantAccountID: assistantAccountID, assistantModelID: assistantModelID,
                assistantIncludesContext: assistantIncludesContext, showsPullRequests: showsPullRequests,
                accountFilterID: workspace.accountFilter, showsSimulatorPane: showsSimulatorPane,
                keepsAutopilotDecisions: keepsAutopilotDecisions, theme: theme, language: language))
    }

    // MARK: Reading

    /// Sessions of a group that pass the account filter, in tab order.
    public func visibleSessions(in group: GroupID) -> [SessionRuntime] {
        let all = sessions.sessions(in: group)
        guard let filter = workspace.accountFilter else { return all }
        return all.filter { $0.meta.accountID == filter }
    }

    /// Every session in sidebar order: group by group, tab by tab. `⌘1`…`⌘9` follow this order.
    public var orderedSessions: [SessionRuntime] {
        workspace.groups.flatMap { sessions.sessions(in: $0.id) }
    }

    /// The `⌘n` position of a session among the sessions shown, 1-based, when it is among the first nine.
    public func shortcutIndex(of id: SessionID) -> Int? {
        guard let index = visibleOrderedSessions.firstIndex(where: { $0.id == id }), index < 9 else { return nil }
        return index + 1
    }

    /// Number of sessions that pass the account filter.
    public var visibleSessionCount: Int {
        workspace.groups.reduce(0) { $0 + visibleSessions(in: $1.id).count }
    }

    /// The group of the editor in front, or of the active session, or the first group.
    public var activeGroup: TabGroup? {
        if let editor = editors.activeDocument, let group = workspace.group(editor.groupID) {
            return group
        }
        if let session = (changes.activeID ?? browser.activeID).flatMap({ sessions.sessions[$0] }),
            let group = workspace.group(session.meta.groupID)
        {
            return group
        }
        if let active = sessions.activeSession, let group = workspace.group(active.meta.groupID) {
            return group
        }
        return workspace.groups.first
    }

    // MARK: Intents

    /// Opens a plain shell tab in the given group, or in the active group.
    public func newShellTab(in group: GroupID? = nil) {
        guard let target = group ?? activeGroup?.id ?? workspace.groups.first?.id else { return }
        let directory =
            sessions.activeSession?.newTabDirectory
            ?? workspace.group(target)?.rootDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser
        Task {
            do {
                try await sessions.openShell(in: target, cwd: directory)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Creates a group with a default name and returns it.
    @discardableResult
    public func newGroup(named name: String) -> GroupID {
        workspace.createGroup(name: name)
    }

    /// Creates a group with the default name and opens a shell tab in it.
    public func newGroupWithShellTab() {
        let group = newGroup(named: Strings.text("sidebar.newGroup.defaultName"))
        newShellTab(in: group)
    }

    /// Shows or hides the inspector (⌥⌘I, the title bar button).
    public func toggleInspector() {
        onToggleInspector?()
    }

    /// Shows or hides the sidebar (⌘0, the title bar button).
    public func toggleSidebar() {
        onToggleSidebar?()
    }

    /// Focuses the n-th session shown in the sidebar (1-based).
    public func focusSession(at position: Int) {
        let ordered = visibleOrderedSessions
        guard position >= 1, position <= ordered.count else { return }
        sessions.focus(ordered[position - 1].id)
    }

    /// Closes the tab in front: the editor when one is, otherwise the active session (⌘W).
    public func closeActiveSession() {
        if let editor = editors.activeEditorID {
            editors.requestClose(editor)
            return
        }
        if let session = changes.activeID {
            changes.close(session)
            return
        }
        if let session = browser.activeID {
            browser.closeShownPage(of: session)
            return
        }
        if let session = devices.screens.activeID {
            devices.screens.close(session)
            return
        }
        guard let id = sessions.activeSessionID else { return }
        requestClose(id)
    }

    /// Closes a session the way a user command does: when work is in progress (an agent, a shell that
    /// runs a command) the app asks first — every "close" in the UI goes through here.
    public func requestClose(_ id: SessionID) {
        if sessions.needsCloseConfirmation(id), let onConfirmClose {
            onConfirmClose(id)
        } else {
            Task { await sessions.close(id) }
        }
    }

    /// Speaks through VoiceOver (design §15.18).
    @ObservationIgnored public var announcer: any AccessibilityAnnouncing = SystemAccessibilityAnnouncer()

    /// The most recent error to show to the user, if any.
    public var lastError: String?
}
