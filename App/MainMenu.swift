import AppKit
import KovanUI

/// The menu bar, built in code.
@MainActor
enum MainMenu {
    static func make(updates: UpdateController) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(submenu("Kovan", applicationItems(updates: updates)))
        mainMenu.addItem(submenu(KovanStrings.text("menu.file"), fileItems()))
        mainMenu.addItem(submenu(KovanStrings.text("menu.edit"), editItems()))
        mainMenu.addItem(submenu(KovanStrings.text("menu.view"), viewItems()))
        let windowMenu = submenu(KovanStrings.text("menu.window"), windowItems())
        mainMenu.addItem(windowMenu)
        NSApp.windowsMenu = windowMenu.submenu
        let helpMenu = submenu(KovanStrings.text("menu.help"), helpItems())
        mainMenu.addItem(helpMenu)
        NSApp.helpMenu = helpMenu.submenu
        return mainMenu
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: title)
        for child in items { menu.addItem(child) }
        item.submenu = menu
        return item
    }

    /// An item whose action goes to `target` rather than along the responder chain.
    private static func targeted(_ item: NSMenuItem, _ target: AnyObject) -> NSMenuItem {
        item.target = target
        return item
    }

    private static func arrow(_ key: Int) -> String {
        UnicodeScalar(key).map { String(Character($0)) } ?? ""
    }

    private static func item(
        _ key: String, _ action: Selector?, _ keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0
    ) -> NSMenuItem {
        let item = NSMenuItem(title: KovanStrings.text(key), action: action, keyEquivalent: keyEquivalent)
        item.keyEquivalentModifierMask = modifiers
        item.tag = tag
        return item
    }

    private static func applicationItems(updates: UpdateController) -> [NSMenuItem] {
        [
            item("menu.app.about", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            targeted(item("menu.app.checkForUpdates", #selector(UpdateController.checkForUpdates(_:))), updates),
            targeted(item("menu.app.automaticUpdates", #selector(UpdateController.toggleAutomaticChecks(_:))), updates),
            targeted(item("menu.app.betaUpdates", #selector(UpdateController.toggleBetaChannel(_:))), updates),
            .separator(),
            item("menu.app.settings", #selector(AppCommands.openSettings(_:)), ","),
            item("menu.app.accounts", #selector(AppCommands.openAccounts(_:)), ",", modifiers: [.command, .option]),
            .separator(),
            item("menu.app.hide", #selector(NSApplication.hide(_:)), "h"),
            item(
                "menu.app.hideOthers", #selector(NSApplication.hideOtherApplications(_:)), "h",
                modifiers: [.command, .option]),
            .separator(),
            item("menu.app.quit", #selector(NSApplication.terminate(_:)), "q"),
        ]
    }

    static func fileItems() -> [NSMenuItem] {
        [
            item("menu.file.newAgent", #selector(AppCommands.newAgent(_:)), "t"),
            item("menu.file.newShell", #selector(AppCommands.newShellTab(_:)), "t", modifiers: [.command, .shift]),
            item("menu.file.newGroup", #selector(AppCommands.newGroup(_:)), "n", modifiers: [.command, .shift]),
            item("menu.file.remoteHosts", #selector(AppCommands.openRemoteHosts(_:))),
            item("menu.file.autopilotDecisions", #selector(AppCommands.openAutopilotDecisions(_:))),
            // Disabled while the autopilot is off, so that ⌃⌘. then goes on to the terminal.
            item(
                "menu.file.stopAutopilot", #selector(AppCommands.stopAutopilot(_:)), ".",
                modifiers: [.command, .control]),
            .separator(),
            item("menu.file.save", #selector(AppCommands.saveFile(_:)), "s"),
            item("menu.file.closeTab", #selector(AppCommands.closeTab(_:)), "w"),
        ]
    }

    private static func editItems() -> [NSMenuItem] {
        [
            // Undo and redo reach the text views and the editor tab; the terminal answers neither.
            item("menu.edit.undo", Selector(("undo:")), "z"),
            item("menu.edit.redo", Selector(("redo:")), "z", modifiers: [.command, .shift]),
            .separator(),
            item("menu.edit.cut", #selector(NSText.cut(_:)), "x"),
            item("menu.edit.copy", #selector(NSText.copy(_:)), "c"),
            item("menu.edit.paste", #selector(NSText.paste(_:)), "v"),
            item("menu.edit.selectAll", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            // Find goes to the view that has the keyboard when it searches itself (a terminal), else to
            // the tab in front (`AppCommands.find`, design §15.8).
            findItem("menu.edit.find", .showFindPanel, "f"),
            findItem("menu.edit.findNext", .next, "g"),
            findItem("menu.edit.findPrevious", .previous, "g", modifiers: [.command, .shift]),
            findItem("menu.edit.useSelectionForFind", .setFindString, "e"),
        ]
    }

    /// A menu item of the find commands; the tag is the standard find panel action, which tells the
    /// receiver which one.
    static func findItem(
        _ key: String, _ action: NSFindPanelAction, _ keyEquivalent: String,
        modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        item(key, #selector(AppCommands.find(_:)), keyEquivalent, modifiers: modifiers, tag: Int(action.rawValue))
    }

    private static func viewItems() -> [NSMenuItem] {
        [
            item("menu.view.commandPalette", #selector(AppCommands.openPalette(_:)), "k"),
            item(
                "menu.view.switchModel", #selector(AppCommands.openModelPalette(_:)), "m",
                modifiers: [.command, .shift]),
            item(
                "menu.view.switchAccount", #selector(AppCommands.openAccountPalette(_:)), "a",
                modifiers: [.command, .shift]),
            .separator(),
            item(
                "menu.view.markdownPreview", #selector(AppCommands.toggleMarkdownPreview(_:)), "v",
                modifiers: [.command, .shift]),
            .separator(),
            item("menu.view.splitSideBySide", #selector(AppCommands.splitSideBySide(_:)), "d"),
            item(
                "menu.view.splitStacked", #selector(AppCommands.splitStacked(_:)), "d", modifiers: [.command, .shift]),
            item(
                "menu.view.zoomPane", #selector(AppCommands.togglePaneZoom(_:)), "\r", modifiers: [.command, .shift]),
            item("menu.view.closePane", #selector(AppCommands.closePane(_:)), "w", modifiers: [.command, .option]),
            item("menu.view.changes", #selector(AppCommands.toggleChanges(_:)), "g", modifiers: [.command, .option]),
            item("menu.view.browser", #selector(AppCommands.toggleBrowser(_:)), "b", modifiers: [.command, .option]),
            item("menu.view.pullRequests", #selector(AppCommands.togglePullRequests(_:))),
            item("menu.view.simulatorPane", #selector(AppCommands.toggleSimulatorPane(_:))),
            .separator(),
            themeMenu(),
            // The window controller renames both to "Hide …" or "Show …" as the panel is shown or not.
            item("menu.view.hideSidebar", #selector(MainWindowController.toggleSidebar(_:)), "0"),
            item(
                "menu.view.hideInspector", #selector(MainWindowController.toggleInspector(_:)), "i",
                modifiers: [.command, .option]),
            item(
                "menu.view.fullScreen", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command, .control]),
        ]
    }

    /// View → Theme, one item per theme; the tag is the theme's position in `AppTheme.allCases`.
    private static func themeMenu() -> NSMenuItem {
        let title = KovanStrings.text("menu.view.theme")
        let items = AppTheme.allCases.enumerated().map { index, theme in
            item("menu.view.theme.\(theme.rawValue)", #selector(AppCommands.selectTheme(_:)), tag: index)
        }
        let menu = submenu(title, items)
        menu.title = title
        return menu
    }

    private static func windowItems() -> [NSMenuItem] {
        var items = [
            item("menu.window.minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("menu.window.zoom", #selector(NSWindow.performZoom(_:))),
            NSMenuItem.separator(),
            item("menu.window.previousTab", #selector(AppCommands.previousTab(_:)), "["),
            item("menu.window.nextTab", #selector(AppCommands.nextTab(_:)), "]"),
            item(
                "menu.window.previousPane", #selector(AppCommands.previousPane(_:)), arrow(NSLeftArrowFunctionKey),
                modifiers: [.command, .option]),
            item(
                "menu.window.nextPane", #selector(AppCommands.nextPane(_:)), arrow(NSRightArrowFunctionKey),
                modifiers: [.command, .option]),
            item(
                "menu.window.previousGroup", #selector(AppCommands.previousGroup(_:)), arrow(NSUpArrowFunctionKey),
                modifiers: [.command, .option]),
            item(
                "menu.window.nextGroup", #selector(AppCommands.nextGroup(_:)), arrow(NSDownArrowFunctionKey),
                modifiers: [.command, .option]),
            item(
                "menu.window.nextWaiting", #selector(AppCommands.nextWaiting(_:)), "u", modifiers: [.command, .shift]),
            NSMenuItem.separator(),
        ]
        for position in 1...9 {
            let entry = NSMenuItem(
                title: String(format: KovanStrings.text("menu.window.tab"), position),
                action: #selector(AppCommands.selectTab(_:)),
                keyEquivalent: "\(position)"
            )
            entry.tag = position
            items.append(entry)
        }
        return items
    }
}

extension MainMenu {
    /// Help: the diagnostic bundle (design §23.1).
    fileprivate static func helpItems() -> [NSMenuItem] {
        [menuItem("menu.help.diagnostics", #selector(AppCommands.createDiagnostics(_:)))]
    }

    private static func menuItem(_ key: String, _ action: Selector) -> NSMenuItem {
        NSMenuItem(title: KovanStrings.text(key), action: action, keyEquivalent: "")
    }
}

/// The selectors of the app-level menu commands; the app delegate implements them.
@MainActor
@objc protocol AppCommands {
    func previousTab(_ sender: Any?)
    func nextTab(_ sender: Any?)
    func previousGroup(_ sender: Any?)
    func nextGroup(_ sender: Any?)
    func nextWaiting(_ sender: Any?)
    func newAgent(_ sender: Any?)
    func openSettings(_ sender: Any?)
    func openAccounts(_ sender: Any?)
    func openRemoteHosts(_ sender: Any?)
    func stopAutopilot(_ sender: Any?)
    func openAutopilotDecisions(_ sender: Any?)
    func newShellTab(_ sender: Any?)
    func newGroup(_ sender: Any?)
    func closeTab(_ sender: Any?)
    func saveFile(_ sender: Any?)
    func find(_ sender: Any?)
    func toggleMarkdownPreview(_ sender: Any?)
    func splitSideBySide(_ sender: Any?)
    func splitStacked(_ sender: Any?)
    func togglePaneZoom(_ sender: Any?)
    func closePane(_ sender: Any?)
    func toggleChanges(_ sender: Any?)
    func toggleBrowser(_ sender: Any?)
    func togglePullRequests(_ sender: Any?)
    func toggleSimulatorPane(_ sender: Any?)
    func selectTheme(_ sender: Any?)
    func previousPane(_ sender: Any?)
    func nextPane(_ sender: Any?)
    func selectTab(_ sender: Any?)
    func openPalette(_ sender: Any?)
    func createDiagnostics(_ sender: Any?)
    func openModelPalette(_ sender: Any?)
    func openAccountPalette(_ sender: Any?)
}
