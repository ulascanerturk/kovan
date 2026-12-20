import Foundation
import KovanCore
import Observation

/// The tab groups of the workspace and the sidebar's account filter.
@MainActor
@Observable
public final class WorkspaceStore {
    /// Groups in sidebar order.
    public private(set) var groups: [TabGroup]
    /// When set, the sidebar shows only sessions of this account.
    public internal(set) var accountFilter: AccountID?
    /// Name of the workspace, shown next to the app name.
    public var workspaceName: String

    @ObservationIgnored private var repository: (any WorkspaceRepository)?
    @ObservationIgnored private var writer: PersistenceWriter?
    @ObservationIgnored private(set) var record = WorkspaceRecord()

    /// Creates a store.
    public init(groups: [TabGroup] = [], workspaceName: String = "") {
        self.groups = groups.sorted { $0.sortIndex < $1.sortIndex }
        self.workspaceName = workspaceName
    }

    /// Creates a group at the end of the list.
    @discardableResult
    public func createGroup(name: String, root: URL? = nil) -> GroupID {
        let group = TabGroup(
            id: GroupID(raw: UUID()),
            name: name,
            rootDirectory: root,
            colorToken: nil,
            isCollapsed: false,
            sortIndex: (groups.map(\.sortIndex).max() ?? -1) + 1
        )
        groups.append(group)
        persist(group.id)
        return group.id
    }

    /// Connects the store to its repository and replaces its content with what was stored.
    func attach(
        _ repository: any WorkspaceRepository, writer: PersistenceWriter, record: WorkspaceRecord, groups: [TabGroup]
    ) {
        self.repository = repository
        self.writer = writer
        self.record = record
        self.groups = groups.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Remembers which session was active, for the next launch.
    func setActiveSession(_ id: SessionID?) {
        guard record.activeSessionID != id else { return }
        record.activeSessionID = id
        guard let repository else { return }
        let record = record
        writer?.write { try await repository.saveWorkspace(record) }
    }

    /// Remembers the sidebar width and whether the inspector is open, for the next launch.
    func setLayout(sidebarWidth: Double, inspectorOpen: Bool) {
        guard record.sidebarWidth != sidebarWidth || record.inspectorOpen != inspectorOpen else { return }
        record.sidebarWidth = sidebarWidth
        record.inspectorOpen = inspectorOpen
        guard let repository else { return }
        let record = record
        writer?.write { try await repository.saveWorkspace(record) }
    }

    private func persist(_ id: GroupID) {
        guard let repository, let group = group(id) else { return }
        let workspace = record.id
        writer?.write { try await repository.saveGroup(group, in: workspace) }
    }

    /// The group with the given identifier.
    public func group(_ id: GroupID) -> TabGroup? {
        groups.first { $0.id == id }
    }

    /// Expands or collapses a group.
    public func toggleCollapsed(_ id: GroupID) {
        update(id) { $0.isCollapsed.toggle() }
    }

    /// Renames a group; an empty name is ignored.
    public func rename(_ id: GroupID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.name = trimmed }
    }

    /// Sets the autopilot rule set of a group, keeping its command list and extra protected paths; persisted
    /// like a rename. The caller asks first when the set is "unrestricted" (``AppModel/setAutopilotRuleSet(_:for:)``).
    public func setAutopilotRuleSet(_ ruleSet: AutopilotRuleSet, for id: GroupID) {
        update(id) { $0.autopilotRules.ruleSet = ruleSet }
    }

    /// Replaces the whole autopilot settings of a group (rule set, command list, extra protected paths);
    /// persisted like a rename.
    public func setAutopilotRules(_ rules: AutopilotGroupRules, for id: GroupID) {
        update(id) { $0.autopilotRules = rules }
    }

    /// Moves a group to a position of the sidebar order; `index` is where it ends up (clamped).
    ///
    /// The sort indices are renumbered densely and written through `reorderGroups`.
    /// - Returns: false when the group is unknown.
    @discardableResult
    public func moveGroup(_ id: GroupID, to index: Int) -> Bool {
        guard let current = groups.firstIndex(where: { $0.id == id }) else { return false }
        let moved = groups.remove(at: current)
        groups.insert(moved, at: min(max(index, 0), groups.count))
        for order in groups.indices { groups[order].sortIndex = order }
        guard let repository else { return true }
        let ids = groups.map(\.id)
        let workspace = record.id
        writer?.write { try await repository.reorderGroups(ids, in: workspace) }
        return true
    }

    /// Removes a group. The caller closes its sessions first.
    public func removeGroup(_ id: GroupID) {
        groups.removeAll { $0.id == id }
        guard let repository else { return }
        writer?.write { try await repository.deleteGroup(id) }
    }

    private func update(_ id: GroupID, _ change: (inout TabGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&groups[index])
        persist(id)
    }
}

/// The account profiles known to the app.
@MainActor
@Observable
public final class AccountStore {
    /// Profiles in display order.
    public private(set) var accounts: [AccountProfile]
    /// The usage limits each account's CLI reported last (design §14.4); kept across launches.
    public private(set) var usage: [AccountID: AccountUsage] = [:]

    @ObservationIgnored private var repository: (any AccountRepository)?
    @ObservationIgnored private var writer: PersistenceWriter?
    /// Called before a profile is removed, so open sessions can let go of it.
    @ObservationIgnored var onWillRemove: (@MainActor (AccountID) -> Void)?

    /// Creates a store.
    public init(accounts: [AccountProfile] = []) {
        self.accounts = accounts.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Replaces the profiles.
    public func replaceAll(_ accounts: [AccountProfile]) {
        self.accounts = accounts.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Connects the store to its repository.
    func attach(_ repository: any AccountRepository, writer: PersistenceWriter) {
        self.repository = repository
        self.writer = writer
    }

    /// Adds a profile or replaces the one with the same identifier. Returns the problems that prevent
    /// saving; an empty result means the profile was saved.
    @discardableResult
    public func save(_ profile: AccountProfile) -> [AccountProfileIssue] {
        let issues = profile.validationIssues(among: accounts)
        guard issues.isEmpty else { return issues }
        var saved = profile
        if let index = accounts.firstIndex(where: { $0.id == profile.id }) {
            accounts[index] = saved
        } else {
            saved.sortIndex = (accounts.map(\.sortIndex).max() ?? -1) + 1
            accounts.append(saved)
        }
        if let repository {
            let stored = saved
            writer?.write { try await repository.upsert(stored) }
        }
        return []
    }

    /// Removes a profile. Hooks, Keychain entries and the profile directory are the caller's concern.
    public func remove(_ id: AccountID) {
        onWillRemove?(id)
        accounts.removeAll { $0.id == id }
        usage[id] = nil
        guard let repository else { return }
        writer?.write { try await repository.delete(id) }
    }

    /// Takes in the usage limits an account's CLI reported at `now`: merged into what is known
    /// (``AccountUsage/merging(_:at:)``) and stored. A profile that is gone, and a local model server —
    /// which has no account limits — are left alone.
    public func setUsage(_ usage: AccountUsage, for id: AccountID, at now: Date = Date()) {
        guard let profile = account(id), !profile.isLocal else { return }
        let merged = (self.usage[id] ?? AccountUsage(windows: [])).merging(usage, at: now)
        guard merged != self.usage[id] else { return }
        self.usage[id] = merged.windows.isEmpty ? nil : merged
        guard let repository else { return }
        let stored = self.usage[id]
        writer?.write { try await repository.saveUsage(stored, for: id) }
    }

    /// Puts back what the CLIs had reported before the app closed, without the windows that have reset
    /// since and without profiles that are gone.
    func restoreUsage(_ stored: [AccountID: AccountUsage], at now: Date) {
        for (id, usage) in stored where account(id) != nil {
            let current = usage.current(at: now)
            self.usage[id] = current.windows.isEmpty ? nil : current
        }
    }

    /// The profile with the given identifier.
    public func account(_ id: AccountID?) -> AccountProfile? {
        guard let id else { return nil }
        return accounts.first { $0.id == id }
    }
}
