import AppKit
import KovanCore

/// The context menus of the sidebar and the questions asked before work in progress is closed.
extension SidebarOutlineController {
    // MARK: Context menus

    func menu(forRow row: Int) -> NSMenu? {
        guard let node = outline.item(atRow: row) as? SidebarNode else { return nil }
        let menu = NSMenu()
        switch node.item {
        case .session(let id):
            menu.addItem(
                SidebarMenuItem(Strings.text("sidebar.rename")) { [weak self] in self?.beginRename(node.item) })
            let moveItem = NSMenuItem(title: Strings.text("sidebar.session.moveTo"), action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            let current = model.sessions.sessions[id]?.meta.groupID
            for group in model.workspace.groups where group.id != current {
                submenu.addItem(
                    SidebarMenuItem(group.name) { [weak self] in
                        self?.model.sessions.move(id, to: group.id, at: Int.max)
                    })
            }
            moveItem.submenu = submenu
            moveItem.isEnabled = !submenu.items.isEmpty
            menu.addItem(moveItem)
            menu.addItem(purposeMenuItem(for: id))
            if let accounts = accountMenuItem(for: id) { menu.addItem(accounts) }
            if model.sessions.sessions[id]?.context.worktree?.repository.isLinked == true {
                menu.addItem(.separator())
                menu.addItem(
                    SidebarMenuItem(Strings.text("palette.command.removeWorktree")) { [weak self] in
                        guard let model = self?.model else { return }
                        Task { await model.removeWorktree(of: id) }
                    })
            }
            menu.addItem(.separator())
            // The same question as ⌘W and ⌫ when work is in progress.
            menu.addItem(
                SidebarMenuItem(Strings.text("session.close")) { [weak self] in self?.confirmClose(id) })
        case .group(let id):
            menu.addItem(
                SidebarMenuItem(Strings.text("sidebar.rename")) { [weak self] in self?.beginRename(node.item) })
            menu.addItem(
                SidebarMenuItem(Strings.text("sidebar.group.newTab")) { [weak self] in
                    self?.model.newShellTab(in: id)
                })
            menu.addItem(autopilotRuleMenuItem(for: id))
            menu.addItem(autopilotPauseMenuItem(for: id))
            menu.addItem(.separator())
            menu.addItem(
                SidebarMenuItem(Strings.text("sidebar.group.remove")) { [weak self] in
                    self?.confirmRemoveGroup(id)
                })
        }
        return menu
    }

    /// "Otopilot kuralı ▸": the four rule sets with the group's current one ticked (ADR-0036). "Serbest" asks
    /// first, saying what it means.
    private func autopilotRuleMenuItem(for id: GroupID) -> NSMenuItem {
        let item = NSMenuItem(title: Strings.text("autopilot.rule.menu"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let current = model.autopilotRuleSet(of: id)
        for ruleSet in AutopilotRuleSet.allCases {
            let entry = SidebarMenuItem(ruleSet.title) { [weak self] in
                guard let model = self?.model else { return }
                Task { await model.setAutopilotRuleSet(ruleSet, for: id) }
            }
            entry.state = current == ruleSet ? .on : .off
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        submenu.addItem(
            SidebarMenuItem(Strings.text("autopilot.rules.menu.edit")) { [weak self] in
                self?.model.openAutopilotRules(for: id)
            })
        item.submenu = submenu
        return item
    }

    /// "Otopilotu duraklat" or, while the group is paused, "Otopilotu sürdür".
    private func autopilotPauseMenuItem(for id: GroupID) -> NSMenuItem {
        let paused = model.isAutopilotPaused(id)
        let title = Strings.text(paused ? "sidebar.group.autopilotResume" : "sidebar.group.autopilotPause")
        return SidebarMenuItem(title) { [weak self] in
            guard let model = self?.model else { return }
            if paused { model.resumeAutopilot(in: id) } else { model.pauseAutopilot(in: id) }
        }
    }

    /// "Amaç ▸": the purposes with the current one ticked, and the way back to automatic.
    private func purposeMenuItem(for id: SessionID) -> NSMenuItem {
        let item = NSMenuItem(title: Strings.text("inspector.purpose.title"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let meta = model.sessions.sessions[id]?.meta
        for purpose in Purpose.allCases {
            let entry = SidebarMenuItem(Strings.text("purpose.\(purpose.rawValue)")) { [weak self] in
                self?.model.sessions.setPurpose(id, purpose)
            }
            entry.state = meta?.purpose == purpose ? .on : .off
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let automatic = SidebarMenuItem(Strings.text("inspector.purpose.backToAutomatic")) { [weak self] in
            self?.model.sessions.setPurpose(id, nil)
        }
        automatic.isEnabled = meta?.purposeSource == .manual
        submenu.addItem(automatic)
        item.submenu = submenu
        return item
    }

    /// "Hesapla aç ▸": opens an agent tab with another account in the session's directory and group
    /// (an account change always needs a new process — design §14.3). Nil when there is nothing to offer.
    private func accountMenuItem(for id: SessionID) -> NSMenuItem? {
        guard let meta = model.sessions.sessions[id]?.meta else { return nil }
        let choices = model.accounts.accounts.filter { $0.id != meta.accountID }
        guard !choices.isEmpty else { return nil }
        let item = NSMenuItem(title: Strings.text("sidebar.session.openWithAccount"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for profile in choices {
            submenu.addItem(
                SidebarMenuItem(profile.displayName) { [weak self] in
                    guard let model = self?.model else { return }
                    Task {
                        do {
                            try await model.sessions.switchAccount(id, to: profile)
                        } catch {
                            model.lastError = error.localizedDescription
                        }
                    }
                })
        }
        item.submenu = submenu
        return item
    }

    // MARK: Confirmations

    func confirmClose(_ id: SessionID) {
        guard let session = model.sessions.sessions[id] else { return }
        guard model.sessions.needsCloseConfirmation(id) else {
            Task { await model.sessions.close(id) }
            return
        }
        confirm(
            title: Strings.format("sidebar.session.closeConfirm.title", session.meta.title),
            message: Strings.text("sidebar.session.closeConfirm.message"),
            action: Strings.text("session.close")
        ) { [model] in await model.sessions.close(id) }
    }

    func confirmRemoveGroup(_ id: GroupID) {
        guard let group = model.workspace.group(id) else { return }
        let live = model.busySessionCount(in: id)
        guard live > 0 else {
            Task { await model.removeGroup(id) }
            return
        }
        confirm(
            title: Strings.format("sidebar.group.removeConfirm.title", group.name),
            message: Strings.format("sidebar.group.removeConfirm.message", live),
            action: Strings.text("sidebar.group.remove")
        ) { [model] in await model.removeGroup(id) }
    }

    private func confirm(
        title: String, message: String, action: String, perform: @escaping @MainActor () async -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: Strings.text("sidebar.confirm.cancel"))
        guard let window = outline.window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor in await perform() }
        }
    }
}
