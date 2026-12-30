import KovanCore
import Observation
import SwiftUI

/// A result row: the item and the characters of its title and subtitle that matched the query.
struct PaletteRow: Identifiable, Equatable {
    let item: PaletteItem
    let titleRanges: [Range<Int>]
    let subtitleRanges: [Range<Int>]

    var id: String { item.id }
}

/// A titled group of result rows.
struct PaletteResultSection: Identifiable, Equatable {
    let section: PaletteSection
    var rows: [PaletteRow]

    var id: PaletteSection { section }
}

/// The terminal a model or account switch would apply to, shown above the results (mockup: "Hedef sekme").
struct PaletteTarget: Equatable {
    let title: String
    let icon: KovanIcon
    let tint: Color
    /// "ödeme-servisi · şu an Claude Opus 5.5 / Şirket".
    let detail: String
}

/// Why the list is empty.
enum PaletteEmptyState: Equatable {
    /// No source feeds the scope yet; its data arrives with a later work package.
    case unavailable(PaletteScope)
    /// The scope has items but none match the query.
    case noResults
    /// The model scope needs an agent tab; the active tab is a plain shell, or none is open.
    case needsAgentTab
    /// The scope is fed but has nothing to show right now.
    case nothingOpen(PaletteScope)
}

/// State and intents of the ⌘K palette: query, scope, ranked results and the selected row.
///
/// Items come from ``PaletteItemSource``s. Results are recomputed synchronously on each change; the
/// work is a subsequence check per item against a text folded once when the palette opens.
@MainActor
@Observable
public final class PaletteModel {
    /// The text typed so far.
    public private(set) var query = ""
    /// The scope the results are limited to.
    public private(set) var scope = PaletteScope.all
    /// Identifier of the highlighted row, the one `⏎` runs.
    private(set) var selectedID: String?
    /// The results in display order, grouped by section.
    private(set) var sections: [PaletteResultSection] = []
    /// Closes the palette; set by whoever presents it. Called before an item's action runs, so focus
    /// is back in the window when the action moves it.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let sources: [any PaletteItemSource]
    @ObservationIgnored private var items: [PaletteItem] = []
    /// Identifiers of the items run so far, most recent first. In memory only.
    @ObservationIgnored private(set) var recents: [String] = []

    /// Creates the palette model with its sources: terminals, open files, commands, models and accounts.
    public convenience init(app: AppModel) {
        self.init(
            app: app,
            sources: [
                SessionItemSource(app: app), EditorItemSource(app: app), CommandItemSource(app: app),
                ModelItemSource(app: app), AccountItemSource(app: app),
            ])
    }

    init(app: AppModel, sources: [any PaletteItemSource]) {
        self.app = app
        self.sources = sources
    }

    // MARK: Reading

    /// The rows in display order.
    var rows: [PaletteRow] { sections.flatMap(\.rows) }

    /// Why there is nothing to show, or nil when there are results.
    var emptyState: PaletteEmptyState? {
        guard rows.isEmpty else { return nil }
        if !isAvailable(scope) { return .unavailable(scope) }
        if scope == .models, (app.sessions.activeSession?.meta.agent ?? AgentKind.none) == .none {
            return .needsAgentTab
        }
        return query.contains { !$0.isWhitespace } ? .noResults : .nothingOpen(scope)
    }

    /// The height the result list needs, from the fixed row and header sizes (the list is lazy, so it
    /// cannot be measured).
    var listContentHeight: CGFloat {
        var heights: [CGFloat] = []
        for (index, section) in sections.enumerated() {
            let top = index == 0 ? PaletteLayout.firstHeaderTopPadding : PaletteLayout.headerTopPadding
            heights.append(top + PaletteLayout.headerTextHeight + PaletteLayout.headerBottomPadding)
            heights.append(contentsOf: section.rows.map { $0.item.section.rowHeight })
        }
        let spacing = PaletteLayout.rowSpacing * CGFloat(max(heights.count - 1, 0))
        return heights.reduce(0, +) + spacing + 2 * PaletteLayout.listPadding
    }

    /// Whether some source feeds the scope.
    func isAvailable(_ scope: PaletteScope) -> Bool {
        scope == .all || sources.contains { $0.section.scope == scope }
    }

    /// The active terminal, for the model and account scopes.
    var target: PaletteTarget? {
        guard scope == .models || scope == .accounts, let session = app.sessions.activeSession else { return nil }
        let meta = session.meta
        let account = app.accounts.account(meta.accountID)
        let current = [meta.modelDisplayName, account?.displayName].compactMap { $0 }.joined(separator: " / ")
        var parts = [app.workspace.group(meta.groupID)?.name].compactMap { $0 }
        if !current.isEmpty { parts.append(Strings.format("palette.target.current", current)) }
        return PaletteTarget(
            title: meta.title, icon: KovanIcon(meta.purpose), tint: KovanColor.purpose(meta.purpose),
            detail: parts.joined(separator: " · "))
    }

    // MARK: Intents

    /// Opens the palette fresh: reloads the items and resets query, scope and selection.
    public func present(scope: PaletteScope = .all, query: String = "") {
        items = sources.flatMap { $0.items() }
        self.scope = scope
        self.query = query
        selectedID = nil
        recompute()
        // The devices are listed again each time; when the listing differs, the items follow.
        let known = app.devices.devices
        Task { [weak self] in
            await self?.app.refreshDevices().value
            guard let self, self.app.devices.devices != known else { return }
            self.items = self.sources.flatMap { $0.items() }
            self.recompute()
        }
    }

    /// Replaces the query.
    public func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        recompute()
    }

    /// Limits the results to a scope.
    public func setScope(_ newScope: PaletteScope) {
        guard newScope != scope else { return }
        scope = newScope
        recompute()
    }

    /// `⇥` / `⇧⇥`: the next or previous scope.
    public func cycleScope(forward: Bool = true) {
        setScope(scope.cycled(forward: forward))
    }

    /// Backspace in an empty field leaves a narrowed scope.
    /// - Returns: true when the key was used.
    @discardableResult
    public func backspaceOnEmptyQuery() -> Bool {
        guard query.isEmpty, scope != .all else { return false }
        setScope(.all)
        return true
    }

    /// Moves the highlight, wrapping at both ends.
    public func moveSelection(by offset: Int) {
        let ids = rows.map(\.id)
        guard !ids.isEmpty else { return }
        let current = selectedID.flatMap { ids.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        selectedID = ids[((current + offset) % ids.count + ids.count) % ids.count]
        // The keyboard stays in the search field, so VoiceOver would not hear where the highlight went.
        if let item = rows.first(where: { $0.id == selectedID })?.item {
            app.announcer.announce(item.accessibilityLabel, isUrgent: true)
        }
    }

    /// Highlights a row, for the pointer.
    func select(_ id: String) {
        if selectedID != id, rows.contains(where: { $0.id == id }) { selectedID = id }
    }

    /// Runs the highlighted row; `⌥⏎` (`inNewTab`) applies a model or account choice to a new tab.
    public func runSelected(inNewTab: Bool = false) {
        if let selectedID { run(selectedID, inNewTab: inNewTab) }
    }

    /// Closes the palette, then performs the row's action.
    func run(_ id: String, inNewTab: Bool = false) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        recents.removeAll { $0 == id }
        recents.insert(id, at: 0)
        if recents.count > 50 { recents.removeLast() }
        onDismiss?()
        perform(item.action, inNewTab: inNewTab)
    }

    private func perform(_ action: PaletteAction, inNewTab: Bool) {
        switch action {
        case .focus(let id): app.sessions.focus(id)
        case .openEditor(let id): app.focus(.editor(id))
        case .command(let command): perform(command)
        case .switchModel(let model, let accountID):
            let account = app.accounts.account(accountID)
            let app = app
            Task { await app.switchModel(to: model, account: account, inNewTab: inNewTab) }
        case .switchAccount(let id):
            guard let profile = app.accounts.account(id) else { return }
            let app = app
            Task { await app.switchAccount(to: profile) }
        }
    }

    private func perform(_ command: PaletteCommand) {
        switch command {
        case .newAgent: app.onOpenLauncher?()
        case .openAccounts: app.onOpenAccounts?()
        case .restartSession(let resume):
            if let id = app.sessions.activeSessionID { app.restartSession(id, resume: resume) }
        case .nextWaiting: app.focusNextWaiting()
        case .newShellTab: app.newShellTab()
        case .newGroup: app.newGroupWithShellTab()
        case .closeTab: app.closeActiveSession()
        case .toggleInspector: app.toggleInspector()
        case .toggleSidebar: app.toggleSidebar()
        case .togglePullRequests: app.togglePullRequests()
        case .filterAccount(let id): app.setAccountFilter(id)
        case .split, .closePane, .togglePaneZoom, .nextPane, .toggleChanges, .toggleBrowser, .newAgentInWorktree,
            .removeWorktree, .createDiagnostics, .openAccountLimits, .setAutopilotRules, .editAutopilotRules,
            .stopAutopilot, .pauseAutopilot, .resumeAutopilot, .openAutopilotDecisions, .setTheme,
            .openSettings:
            performPaneCommand(command)
        case .startDevice, .showDevice, .shutDownDevice, .toggleSimulatorPane, .openRemoteHosts, .connectRemoteHost:
            performDeviceCommand(command)
        case .goToTab(let position): app.focusSession(at: position)
        }
    }

    /// The autopilot's commands: the rule set of the group in front, its rules screen, stopping it, pausing a group.
    private func performAutopilotCommand(_ command: PaletteCommand) {
        let app = app
        switch command {
        case .setAutopilotRules(let ruleSet):
            if let group = app.activeGroup?.id { Task { await app.setAutopilotRuleSet(ruleSet, for: group) } }
        case .editAutopilotRules:
            if let group = app.activeGroup?.id { app.openAutopilotRules(for: group) }
        case .stopAutopilot: app.stopAutopilotNow()
        case .openAutopilotDecisions: app.openAutopilotDecisions()
        case .pauseAutopilot(let group): app.pauseAutopilot(in: group)
        case .resumeAutopilot(let group): app.resumeAutopilot(in: group)
        default: break
        }
    }

    /// Starting, showing and shutting down a device (design §15.14 – §15.16), and connecting to a
    /// remote machine (design §15.17).
    private func performDeviceCommand(_ command: PaletteCommand) {
        let app = app
        switch command {
        case .openRemoteHosts: app.openRemoteHosts()
        case .connectRemoteHost(let id):
            if let host = app.remoteHosts.host(id) { app.connect(to: host) }
        case .startDevice(let id): Task { await app.startDevice(id) }
        case .showDevice(let session): app.showDevice(of: session)
        case .shutDownDevice(let id): Task { await app.shutDownDevice(id) }
        case .toggleSimulatorPane: app.toggleSimulatorPane()
        default: break
        }
    }

    /// The commands that arrange the panes of the content area (design §15.4, §15.10, §15.12) and the
    /// worktree commands (design §15.13).
    private func performPaneCommand(_ command: PaletteCommand) {
        switch command {
        case .split(let axis): app.splitPane(axis)
        case .closePane: app.closePane()
        case .togglePaneZoom: app.togglePaneZoom()
        case .nextPane: app.focusAdjacentPane(1)
        case .toggleChanges: app.toggleChanges()
        case .toggleBrowser: app.toggleBrowser()
        case .setTheme(let theme): app.setTheme(theme)
        case .openSettings: app.onOpenSettings?()
        case .newAgentInWorktree: app.openLauncherInWorktree()
        case .createDiagnostics: app.openDiagnostics()
        case .openAccountLimits: app.onOpenAccountLimits?()
        case .removeWorktree:
            if let id = app.sessions.activeSessionID {
                let app = app
                Task { await app.removeWorktree(of: id) }
            }
        default: performAutopilotCommand(command)
        }
    }

    // MARK: Ranking

    private func recompute() {
        let prepared = PaletteQuery(query)
        var scored: [(order: Int, item: PaletteItem, match: ItemMatch)] = []
        for (order, item) in items.enumerated() where scope == .all || item.section.scope == scope {
            if let match = item.match(prepared) {
                scored.append((order, item, match))
            }
        }
        let recency = Dictionary(recents.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        scored.sort { lhs, rhs in
            if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
            let (left, right) = (recency[lhs.item.id] ?? .max, recency[rhs.item.id] ?? .max)
            if left != right { return left < right }
            if lhs.item.contextRank != rhs.item.contextRank { return lhs.item.contextRank > rhs.item.contextRank }
            return lhs.order < rhs.order
        }
        var bySection: [PaletteSection: [PaletteRow]] = [:]
        var bestScore: [PaletteSection: Int] = [:]
        for entry in scored {
            let section = entry.item.section
            bySection[section, default: []].append(
                PaletteRow(item: entry.item, titleRanges: entry.match.title, subtitleRanges: entry.match.subtitle))
            bestScore[section] = max(bestScore[section] ?? .min, entry.match.score)
        }
        // Sections ordered by their best result; the fixed order breaks ties (and rules an empty query).
        sections = PaletteSection.allCases
            .filter { bySection[$0] != nil }
            .sorted { (bestScore[$0] ?? 0) > (bestScore[$1] ?? 0) }
            .map { PaletteResultSection(section: $0, rows: bySection[$0] ?? []) }
        if let selectedID, rows.contains(where: { $0.id == selectedID }) { return }
        selectedID = rows.first?.id
    }
}
