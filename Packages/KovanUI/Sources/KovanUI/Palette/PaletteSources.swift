import KovanCore
import SwiftUI

/// Every open terminal (design §16.2 `SessionItem`), in sidebar order.
@MainActor
struct SessionItemSource: PaletteItemSource {
    let app: AppModel
    var section: PaletteSection { .terminals }

    func items() -> [PaletteItem] {
        let activeGroup = app.activeGroup?.id
        return app.visibleOrderedSessions.map { session in
            let meta = session.meta
            let account = app.accounts.account(meta.accountID)
            let group = app.workspace.group(meta.groupID)?.name
            let shortcut = app.shortcutIndex(of: session.id).map { "⌘\($0)" }
            var item = PaletteItem(
                id: "session:\(session.id.raw.uuidString)", section: .terminals, title: meta.title, subtitle: group,
                keywords: [meta.modelDisplayName, account?.displayName, account?.planLabel].compactMap { $0 },
                action: .focus(session.id),
                accessibilityLabel: Self.accessibilityLabel(session, account: account))
            item.icon = KovanIcon(meta.purpose)
            item.iconTint = KovanColor.purpose(meta.purpose)
            item.badge = PaletteBadge(
                letter: account?.badgeLetter ?? "$", color: KovanColor.account(account?.colorToken))
            item.detail = meta.shortModelName ?? Strings.text("session.noModel")
            item.status = session.status
            item.shortcut = shortcut
            item.contextRank = meta.groupID == activeGroup ? 1 : 0
            return item
        }
    }

    /// "title, account, model, status" like the sidebar rows.
    static func accessibilityLabel(_ session: SessionRuntime, account: AccountProfile?) -> String {
        var parts = [session.meta.title]
        if let account { parts.append(Strings.format("a11y.account", account.displayName)) }
        if let model = session.meta.modelDisplayName { parts.append(model) }
        parts.append(Strings.text(session.status.labelKey))
        return parts.joined(separator: ", ")
    }
}

/// The app commands (design §16.2 `CommandItem`) that work today.
@MainActor
struct CommandItemSource: PaletteItemSource {
    let app: AppModel
    var section: PaletteSection { .commands }

    /// One command per simulator and emulator of the last listing (design §15.14), after one per running
    /// device whose device tab is closed (design §15.15), and one to shut down each running simulator
    /// (design §15.16).
    private func deviceItems() -> [PaletteItem] {
        let hidden = app.hiddenDevices.map { entry in
            var item = PaletteItem(
                id: "command:showDevice.\(entry.session.raw.uuidString)", section: .commands,
                title: Strings.format("palette.command.showDevice", entry.name),
                action: .command(.showDevice(entry.session)))
            item.icon = .play
            return item
        }
        return hidden
            + app.devices.devices.map { device in
                let key =
                    device.kind == .iosSimulator ? "palette.command.openSimulator" : "palette.command.startEmulator"
                var item = PaletteItem(
                    id: "command:device.\(device.id)", section: .commands, title: Strings.format(key, device.name),
                    subtitle: device.detail, action: .command(.startDevice(device.id)))
                item.icon = .play
                return item
            }
            + app.devices.devices.filter { $0.shutdownCommand != nil }.map { device in
                var item = PaletteItem(
                    id: "command:shutDownDevice.\(device.id)", section: .commands,
                    title: Strings.format("palette.command.shutDownSimulator", device.name), subtitle: device.detail,
                    action: .command(.shutDownDevice(device.id)))
                item.icon = .close
                return item
            }
    }

    /// The commands for the session in front: starting it again, closing it, removing its worktree.
    private func sessionCommands() -> [CommandSpec] {
        guard let active = app.sessions.activeSession else { return [] }
        var commands: [CommandSpec] = []
        // An ended session can be started again where it is.
        if app.sessions.canResume(active.id) {
            commands.append(CommandSpec(.restartSession(resume: true), "palette.command.resume", .restart, ""))
            commands.append(CommandSpec(.restartSession(resume: false), "palette.command.startNew", .plus, ""))
        } else if app.sessions.canRestart(active.id) {
            commands.append(CommandSpec(.restartSession(resume: false), "palette.command.restart", .restart, ""))
        }
        commands.append(CommandSpec(.closeTab, "palette.command.closeTab", .close, "⌘W"))
        if app.canRemoveWorktree {
            commands.append(CommandSpec(.removeWorktree, "palette.command.removeWorktree", .gitBranch, ""))
        }
        return commands
    }

    /// The settings screen (design §15.19), found by what it holds as well.
    private func settingsItem() -> PaletteItem {
        var item = PaletteItem(
            id: "command:palette.command.settings", section: .commands, title: Strings.text("palette.command.settings"),
            keywords: ["ayarlar", "tercihler", "dil", "tema", "settings", "preferences", "language", "theme"],
            action: .command(.openSettings))
        item.icon = .settings
        item.shortcut = "⌘,"
        return item
    }

    /// The themes that are not in use (design §15.7).
    private func themeItems() -> [PaletteItem] {
        AppTheme.allCases.filter { $0 != app.theme }.map { theme in
            let key = "palette.command.theme.\(theme.rawValue)"
            var item = PaletteItem(
                id: "command:\(key)", section: .commands, title: Strings.text(key), action: .command(.setTheme(theme)))
            item.icon = .settings
            return item
        }
    }

    func items() -> [PaletteItem] {
        var commands = [
            CommandSpec(.newAgent, "palette.command.newAgent", .plus, "⌘T"),
            CommandSpec(.newAgentInWorktree, "palette.command.newAgentInWorktree", .gitBranch, ""),
            CommandSpec(.newShellTab, "palette.command.newShell", .shell, "⌘⇧T"),
            CommandSpec(.newGroup, "palette.command.newGroup", .folderPlus, "⌘⇧N"),
        ]
        commands += sessionCommands()
        if app.sessions.waitingCount > 0 {
            commands.append(CommandSpec(.nextWaiting, "palette.command.nextWaiting", .shieldAlert, "⌘⇧U"))
        }
        commands.append(CommandSpec(.openAccounts, "palette.command.accounts", .account, "⌥⌘,"))
        if app.canToggleChanges {
            let changesKey = app.isChangesOnScreen ? "palette.command.hideChanges" : "palette.command.showChanges"
            commands.append(CommandSpec(.toggleChanges, changesKey, .gitBranch, "⌥⌘G"))
        }
        if app.canToggleBrowser {
            let browserKey = app.isBrowserOnScreen ? "palette.command.hideBrowser" : "palette.command.showBrowser"
            commands.append(CommandSpec(.toggleBrowser, browserKey, .review, "⌥⌘B"))
        }
        if app.canSplit {
            commands.append(CommandSpec(.split(.sideBySide), "palette.command.splitSideBySide", .splitVertical, "⌘D"))
            commands.append(CommandSpec(.split(.stacked), "palette.command.splitStacked", .splitHorizontal, "⌘⇧D"))
        }
        if app.isSplit {
            let zoomKey = app.isPaneZoomed ? "palette.command.unzoomPane" : "palette.command.zoomPane"
            commands.append(CommandSpec(.togglePaneZoom, zoomKey, .splitVertical, "⌘⇧⏎"))
            commands.append(CommandSpec(.nextPane, "palette.command.nextPane", .chevronRight, "⌥⌘→"))
            commands.append(CommandSpec(.closePane, "palette.command.closeSplit", .close, "⌥⌘W"))
        }
        commands.append(CommandSpec(.toggleSidebar, "palette.command.toggleSidebar", .sidebar, "⌘0"))
        let prKey = app.showsPullRequests ? "palette.command.hidePullRequests" : "palette.command.showPullRequests"
        commands.append(CommandSpec(.togglePullRequests, prKey, .gitBranch, ""))
        if app.devices.canEmbedSimulators {
            let key = app.showsSimulatorPane ? "palette.command.simulatorPaneOff" : "palette.command.simulatorPaneOn"
            commands.append(CommandSpec(.toggleSimulatorPane, key, .play, ""))
        }
        commands.append(CommandSpec(.toggleInspector, "palette.command.toggleInspector", .inspector, "⌥⌘I"))
        commands.append(CommandSpec(.createDiagnostics, "palette.command.diagnostics", .settings, ""))
        commands.append(CommandSpec(.openAccountLimits, "palette.command.accountLimits", .clock, ""))

        var items = commands.map { spec in
            var item = PaletteItem(
                id: "command:\(spec.titleKey)", section: .commands, title: Strings.text(spec.titleKey),
                action: .command(spec.command))
            item.icon = spec.icon
            item.shortcut = spec.shortcut
            return item
        }
        items += filterItems() + remoteHostItems() + autopilotRuleItems() + autopilotControlItems()
        items += deviceItems() + [settingsItem()] + themeItems()
        for (offset, session) in app.visibleOrderedSessions.prefix(9).enumerated() {
            let position = offset + 1
            var item = PaletteItem(
                id: "command:goToTab.\(position)", section: .commands,
                title: Strings.format("palette.command.goToTab", position), subtitle: session.meta.title,
                action: .command(.goToTab(position)))
            item.icon = .chevronRight
            item.shortcut = "⌘\(position)"
            items.append(item)
        }
        return items
    }
}

/// A fixed command of the palette.
private struct CommandSpec {
    let command: PaletteCommand
    let titleKey: String
    let icon: KovanIcon
    let shortcut: String

    init(_ command: PaletteCommand, _ titleKey: String, _ icon: KovanIcon, _ shortcut: String) {
        self.command = command
        self.titleKey = titleKey
        self.icon = icon
        self.shortcut = shortcut
    }
}

extension CommandItemSource {
    /// One command per autopilot rule set for the group in front, the current one marked in its subtitle
    /// (ADR-0036). Without an active group there is nothing to set.
    func autopilotRuleItems() -> [PaletteItem] {
        guard let group = app.activeGroup else { return [] }
        let current = group.autopilotRules.ruleSet
        var edit = PaletteItem(
            id: "command:autopilotRules.edit", section: .commands,
            title: Strings.text("palette.command.autopilotRules.edit"), subtitle: group.name,
            keywords: ["autopilot", "otopilot", "kural", "rules"], action: .command(.editAutopilotRules))
        edit.icon = .shieldAlert
        return AutopilotRuleSet.allCases.map { ruleSet in
            var item = PaletteItem(
                id: "command:autopilotRule.\(ruleSet.rawValue)", section: .commands,
                title: Strings.format("palette.command.autopilotRule", ruleSet.title),
                subtitle: ruleSet == current
                    ? Strings.format("palette.command.autopilotRule.current", group.name) : group.name,
                keywords: ["autopilot", "otopilot"], action: .command(.setAutopilotRules(ruleSet)))
            item.icon = .shieldAlert
            return item
        } + [edit]
    }

    /// Stopping the autopilot (while it is on) and pausing or resuming it in the group in front (while it is on, or
    /// the group is paused) — F7-UI-02.
    func autopilotControlItems() -> [PaletteItem] {
        var decisions = PaletteItem(
            id: "command:autopilot.decisions", section: .commands,
            title: Strings.text("palette.command.autopilotDecisions"),
            keywords: ["karar", "kayıt", "decisions", "log", "autopilot", "otopilot"],
            action: .command(.openAutopilotDecisions))
        decisions.icon = .shieldAlert
        var items: [PaletteItem] = [decisions]
        if app.autopilot.isOn {
            var stop = PaletteItem(
                id: "command:autopilot.stop", section: .commands, title: Strings.text("palette.command.autopilotStop"),
                keywords: ["stop", "durdur", "autopilot", "otopilot"], action: .command(.stopAutopilot))
            stop.icon = .stop
            items.append(stop)
        }
        if let group = app.activeGroup, app.autopilot.isOn || app.isAutopilotPaused(group.id) {
            let paused = app.isAutopilotPaused(group.id)
            var item = PaletteItem(
                id: "command:autopilot.\(paused ? "resume" : "pause")", section: .commands,
                title: Strings.format(
                    paused ? "palette.command.autopilotResume" : "palette.command.autopilotPause", group.name),
                keywords: ["pause", "resume", "duraklat", "sürdür", "autopilot", "otopilot"],
                action: .command(paused ? .resumeAutopilot(group.id) : .pauseAutopilot(group.id)))
            item.icon = paused ? .play : .pause
            items.append(item)
        }
        return items
    }

    /// The remote machines screen, and one command per profile: a tab that connects to it (design
    /// §15.17). A profile is found by its name and by where it connects.
    func remoteHostItems() -> [PaletteItem] {
        var screen = PaletteItem(
            id: "command:palette.command.remoteHosts", section: .commands,
            title: Strings.text("palette.command.remoteHosts"), keywords: ["ssh"],
            action: .command(.openRemoteHosts))
        screen.icon = .external
        return [screen]
            + app.remoteHosts.hosts.map { host in
                var item = PaletteItem(
                    id: "command:remoteHost.\(host.id.raw.uuidString)", section: .commands,
                    title: Strings.format("palette.command.connectRemote", host.displayName), subtitle: host.address,
                    keywords: ["ssh"], action: .command(.connectRemoteHost(host.id)))
                item.icon = .external
                return item
            }
    }

    /// The account filter from the palette (design §16.2): one command per account that is not the
    /// filter, and — while one is on — the command that lifts it.
    func filterItems() -> [PaletteItem] {
        var items: [PaletteItem] = []
        if app.workspace.accountFilter != nil {
            var item = PaletteItem(
                id: "command:filter.all", section: .commands, title: Strings.text("palette.command.clearFilter"),
                action: .command(.filterAccount(nil)))
            item.icon = .filter
            items.append(item)
        }
        for account in app.accounts.accounts where account.id != app.workspace.accountFilter {
            var item = PaletteItem(
                id: "command:filter.\(account.id.raw.uuidString)", section: .commands,
                title: Strings.format("palette.command.filterAccount", account.displayName),
                keywords: [account.planLabel].compactMap { $0 }, action: .command(.filterAccount(account.id)))
            item.icon = .filter
            item.badge = PaletteBadge(letter: account.badgeLetter, color: KovanColor.account(account.colorToken))
            items.append(item)
        }
        return items
    }
}

/// Every open editor tab (design §16.2 `EditorItem`), in the order the tabs were opened.
@MainActor
struct EditorItemSource: PaletteItemSource {
    let app: AppModel
    var section: PaletteSection { .files }

    func items() -> [PaletteItem] {
        let activeGroup = app.activeGroup?.id
        return app.editors.openDocuments.map { document in
            let group = app.workspace.group(document.groupID)?.name
            let unsaved = document.isDirty ? Strings.text("editor.unsaved") : nil
            var item = PaletteItem(
                id: "editor:\(document.id)", section: .files, title: document.title,
                subtitle: document.directoryLine,
                keywords: [group, document.language].compactMap { $0 },
                action: .openEditor(document.id),
                accessibilityLabel: [document.title, document.directoryLine, group, unsaved]
                    .compactMap { $0 }.joined(separator: ", "))
            item.icon = .code
            item.iconTint = KovanColor.purpose(.code)
            let detail = [group, unsaved].compactMap { $0 }.joined(separator: " · ")
            item.detail = detail.isEmpty ? nil : detail
            item.contextRank = document.groupID == activeGroup ? 1 : 0
            return item
        }
    }
}
