import AppKit
import KovanCore
import KovanUI
import SwiftUI

/// Owns the single main window: a custom 48-point title bar, the split view with sidebar, content and
/// inspector, and the status bar.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private let model: AppModel
    private let mainViewController: MainViewController
    private var paletteController: PaletteController?
    private let overlays: OverlayPresenter
    private let launcherModel: AgentLauncherModel
    private let settingsModel: SettingsScreenModel
    private let accountsModel: AccountsScreenModel
    private let remoteHostsModel: RemoteHostsScreenModel
    private let autopilotRulesModel: AutopilotRulesScreenModel
    private let autopilotDecisionsModel: AutopilotDecisionsScreenModel
    private let terminalSettingsModel: TerminalSettingsModel
    private let limitsModel: AccountLimitsModel

    /// - Parameter sshConfigHosts: reads the `Host` names of the user's ssh configuration for the
    ///   remote machines screen (ADR-0035).
    init(
        model: AppModel, profileServices: any ProfileServicing, settings: any SettingsServicing,
        sshConfigHosts: @escaping @Sendable () async -> [String] = { [] }
    ) {
        self.model = model
        mainViewController = MainViewController(model: model)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Kovan"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(KovanColor.surfaceGround)
        window.minSize = NSSize(width: 960, height: 600)
        window.contentViewController = mainViewController
        window.setContentSize(NSSize(width: 1440, height: 900))
        window.center()
        // Only the bundled app remembers its frame: an unbundled development build would write a
        // preferences domain of its own into the user's Library.
        if Bundle.main.bundleIdentifier != nil {
            window.setFrameAutosaveName("KovanMainWindow")
        }
        paletteController = PaletteController(model: PaletteModel(app: model), window: window)
        overlays = OverlayPresenter(window: window)
        launcherModel = AgentLauncherModel(app: model, services: profileServices)
        settingsModel = SettingsScreenModel(app: model, services: settings)
        accountsModel = AccountsScreenModel(app: model, services: profileServices)
        remoteHostsModel = RemoteHostsScreenModel(app: model, configHosts: sshConfigHosts)
        autopilotRulesModel = AutopilotRulesScreenModel(app: model)
        autopilotDecisionsModel = AutopilotDecisionsScreenModel(app: model)
        terminalSettingsModel = TerminalSettingsModel(app: model)
        limitsModel = AccountLimitsModel(app: model)
        super.init(window: window)
        window.delegate = self
        wireOverlays()
        model.onOpenPalette = { [weak self] in self?.openPalette() }
        model.onOpenLauncher = { [weak self] in self?.openLauncher() }
        model.onOpenSettings = { [weak self] in self?.openSettings() }
        model.onOpenAccounts = { [weak self] in self?.openAccounts() }
        model.onOpenRemoteHosts = { [weak self] in self?.openRemoteHosts() }
        model.onOpenAutopilotRules = { [weak self] group in self?.openAutopilotRules(group: group) }
        model.onOpenAutopilotDecisions = { [weak self] in self?.openAutopilotDecisions() }
        model.onOpenAccountLimits = { [weak self] in self?.openAccountLimits() }
        model.onOpenTerminalSettings = { [weak self] id in self?.openTerminalSettings(for: id) }
        model.onToggleInspector = { [weak self] in self?.toggleInspector(nil) }
        model.onToggleSidebar = { [weak self] in self?.toggleSidebar(nil) }
        model.layout.onRestored = { [weak self] in self?.mainViewController.applyLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MainWindowController is created in code")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        layoutTrafficLights()
    }

    func windowDidResize(_ notification: Notification) {
        layoutTrafficLights()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        layoutTrafficLights()
    }

    /// Opens the command palette (⌘K), or in a narrower scope (⌘⇧M, ⌘⇧A); a second ⌘K closes it.
    func openPalette(scope: PaletteScope = .all, query: String = "") {
        // Leaving the accounts screen by a shortcut is leaving it: a typed key is forgotten.
        accountsModel.dismiss()
        overlays.dismiss()
        paletteController?.present(scope: scope, query: query)
    }

    /// Opens the agent launcher (⌘T).
    func openLauncher() {
        paletteController?.dismiss()
        accountsModel.dismiss()
        launcherModel.present()
        overlays.present(
            AgentLauncherView(model: launcherModel), labelKey: "launcher.a11y.label",
            keys: launcherModel)
    }

    /// Opens the settings screen (⌘,, the gear of the sidebar, palette).
    func openSettings() {
        paletteController?.dismiss()
        accountsModel.dismiss()
        overlays.present(SettingsView(model: settingsModel), labelKey: "settings.title", keys: settingsModel)
    }

    /// The views follow the language by themselves; what VoiceOver calls the open screen does not.
    func languageChanged() {
        overlays.languageChanged()
    }

    /// Opens the account profiles screen, or its create form straight away.
    func openAccounts(creating: Bool = false) {
        paletteController?.dismiss()
        accountsModel.present(creating: creating)
        overlays.present(
            AccountsView(model: accountsModel), labelKey: "accounts.a11y.label",
            keys: accountsModel)
    }

    /// Opens the account profiles screen in a given state (launch switch for captures).
    func openAccounts(stage: AccountsPreviewStage) {
        paletteController?.dismiss()
        accountsModel.present(stage: stage)
        overlays.present(
            AccountsView(model: accountsModel), labelKey: "accounts.a11y.label",
            keys: accountsModel)
    }

    private func wireOverlays() {
        launcherModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        launcherModel.onManageAccounts = { [weak self] in
            guard let self else { return }
            openAccounts(creating: launcherModel.accounts.isEmpty)
        }
        launcherModel.chooseDirectory = { [weak self] start in await self?.chooseDirectory(startingAt: start) }
        settingsModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        accountsModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        remoteHostsModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        autopilotRulesModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        autopilotDecisionsModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        autopilotDecisionsModel.exportDestination = { [weak self] name, kind in
            await self?.chooseExportFile(named: name, kind: kind)
        }
        terminalSettingsModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
        limitsModel.onDismiss = { [weak self] in self?.overlays.dismiss() }
    }

    /// Opens the remote machines screen (File menu, palette), or its form straight away.
    func openRemoteHosts(creating: Bool = false) {
        paletteController?.dismiss()
        accountsModel.dismiss()
        remoteHostsModel.present(creating: creating)
        overlays.present(
            RemoteHostsView(model: remoteHostsModel), labelKey: "remoteHosts.title",
            keys: remoteHostsModel)
    }

    /// Opens the autopilot's rules screen of a group (group menu, palette).
    func openAutopilotRules(group: GroupID) {
        paletteController?.dismiss()
        accountsModel.dismiss()
        autopilotRulesModel.present(group: group)
        guard autopilotRulesModel.groupID != nil else { return }
        overlays.present(
            AutopilotRulesView(model: autopilotRulesModel), labelKey: "autopilot.rules.title",
            keys: autopilotRulesModel)
    }

    /// Opens the autopilot's decision log screen (assistant panel, palette, File menu).
    func openAutopilotDecisions() {
        paletteController?.dismiss()
        accountsModel.dismiss()
        autopilotDecisionsModel.present()
        overlays.present(
            AutopilotDecisionsView(model: autopilotDecisionsModel), labelKey: "autopilot.decisions.title",
            keys: autopilotDecisionsModel)
    }

    /// Asks where to save an export of the decision log, in a sheet of the main window.
    private func chooseExportFile(named name: String, kind: AutopilotDecisionsScreenModel.ExportKind) async -> URL? {
        guard let window else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [kind == .json ? .json : .plainText]
        panel.canCreateDirectories = true
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }

    /// Opens the window that lists every account's limits (sidebar button, palette).
    func openAccountLimits() {
        paletteController?.dismiss()
        accountsModel.dismiss()
        limitsModel.present()
        overlays.present(
            AccountLimitsView(model: limitsModel), labelKey: "limits.window.title",
            keys: limitsModel)
    }

    /// Opens the settings of a terminal (the gear of the pane header).
    func openTerminalSettings(for id: SessionID) {
        paletteController?.dismiss()
        accountsModel.dismiss()
        terminalSettingsModel.present(id)
        guard terminalSettingsModel.sessionID != nil else { return }
        overlays.present(
            TerminalSettingsView(model: terminalSettingsModel), labelKey: "terminalSettings.title",
            keys: terminalSettingsModel)
    }

    /// Asks for a directory in a sheet of the main window.
    private func chooseDirectory(startingAt start: URL) async -> URL? {
        guard let window else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = start
        panel.message = KovanStrings.text("launcher.directory.panelMessage")
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }

    /// Shows or hides the inspector.
    @objc func toggleInspector(_ sender: Any?) {
        mainViewController.toggleInspector()
    }

    /// Shows or hides the sidebar (⌘0).
    @objc func toggleSidebar(_ sender: Any?) {
        mainViewController.toggleSidebar()
    }

    /// The View menu names what the panel items will do: "Hide" while the panel is shown, "Show" otherwise.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleSidebar(_:)):
            menuItem.title = KovanStrings.text(
                model.isSidebarVisible ? "menu.view.hideSidebar" : "menu.view.showSidebar")
        case #selector(toggleInspector(_:)):
            menuItem.title = KovanStrings.text(
                model.isInspectorVisible ? "menu.view.hideInspector" : "menu.view.showInspector")
        default:
            break
        }
        return true
    }

    /// Centres the close, minimise and zoom buttons in the taller custom title bar.
    private func layoutTrafficLights() {
        guard let window else { return }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (index, type) in buttons.enumerated() {
            guard let button = window.standardWindowButton(type), let container = button.superview else { continue }
            let centreFromTop = KovanMetrics.titlebarHeight / 2
            button.setFrameOrigin(
                NSPoint(
                    x: 16 + CGFloat(index) * 20,
                    y: container.bounds.height - centreFromTop - button.frame.height / 2
                )
            )
        }
    }
}

/// Stacks the title bar, the split view and the status bar.
@MainActor
final class MainViewController: NSViewController {
    private let model: AppModel
    private let splitController = NSSplitViewController()
    private var inspectorItem: NSSplitViewItem?
    private var sidebarItem: NSSplitViewItem?
    private var isApplyingLayout = false
    private var hasAppliedLayout = false

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MainViewController is created in code")
    }

    override func loadView() {
        let root = GroundView()
        root.wantsLayer = true

        let titlebar = NSHostingView(rootView: TitlebarView().environment(model))
        // The bar draws under the window's title bar; it must not be pushed below it.
        titlebar.safeAreaRegions = []
        let statusBar = NSHostingView(rootView: StatusBarView().environment(model))
        configureSplitView()
        addChild(splitController)

        for view in [titlebar, splitController.view, statusBar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            titlebar.topAnchor.constraint(equalTo: root.topAnchor),
            titlebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            titlebar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            titlebar.heightAnchor.constraint(equalToConstant: KovanMetrics.titlebarHeight),

            splitController.view.topAnchor.constraint(equalTo: titlebar.bottomAnchor),
            splitController.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitController.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitController.view.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: KovanMetrics.statusBarHeight),
        ])
        view = root
    }

    private func configureSplitView() {
        let splitView = ChromeSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitController.splitView = splitView

        let sidebar = NSSplitViewItem(viewController: hosting(SidebarView().environment(model)))
        sidebar.minimumThickness = KovanMetrics.sidebarMinWidth
        sidebar.maximumThickness = KovanMetrics.sidebarMaxWidth
        sidebar.holdingPriority = .defaultLow + 10
        // The sidebar is hidden with ⌘0 or the title bar button; a split view item only collapses when
        // it may.
        sidebar.canCollapse = true

        let content = NSSplitViewItem(viewController: hosting(ContentAreaView().environment(model)))
        content.minimumThickness = 420

        let inspector = NSSplitViewItem(viewController: hosting(InspectorView().environment(model)))
        inspector.minimumThickness = KovanMetrics.inspectorMinWidth
        inspector.maximumThickness = KovanMetrics.inspectorMaxWidth
        inspector.holdingPriority = .defaultLow + 20
        inspector.canCollapse = true
        inspectorItem = inspector

        sidebarItem = sidebar
        for item in [sidebar, content, inspector] {
            splitController.addSplitViewItem(item)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(splitViewDidResize), name: NSSplitView.didResizeSubviewsNotification,
            object: splitView)
    }

    /// Reports the pane widths after a divider drag; the model debounces the write. A panel the user
    /// collapsed by dragging its divider counts as hidden.
    @objc private func splitViewDidResize(_ notification: Notification) {
        guard !isApplyingLayout, hasAppliedLayout else { return }
        if let sidebarItem, model.isSidebarVisible == sidebarItem.isCollapsed {
            model.isSidebarVisible = !sidebarItem.isCollapsed
        }
        if let inspectorItem, model.isInspectorVisible == inspectorItem.isCollapsed {
            model.isInspectorVisible = !inspectorItem.isCollapsed
        }
        let sidebarWidth = sidebarItem.flatMap { $0.isCollapsed ? nil : $0.viewController.view.frame.width }
        let inspectorWidth = inspectorItem.flatMap { $0.isCollapsed ? nil : $0.viewController.view.frame.width }
        model.layout.setWidths(sidebar: sidebarWidth.map(Double.init), inspector: inspectorWidth.map(Double.init))
    }

    /// Puts the split view into the stored state: sidebar and inspector open or closed, their widths.
    func applyLayout() {
        guard let inspectorItem, let sidebarItem, isViewLoaded else { return }
        isApplyingLayout = true
        defer {
            isApplyingLayout = false
            hasAppliedLayout = true
        }
        let splitView = splitController.splitView
        // Both open first, so the dividers can be put where the stored widths say.
        sidebarItem.isCollapsed = false
        inspectorItem.isCollapsed = false
        splitView.layoutSubtreeIfNeeded()
        splitView.setPosition(CGFloat(model.layout.sidebarWidth), ofDividerAt: 0)
        splitView.setPosition(
            splitView.bounds.width - CGFloat(model.layout.inspectorWidth) - splitView.dividerThickness,
            ofDividerAt: 1)
        inspectorItem.isCollapsed = !model.isInspectorVisible
        sidebarItem.isCollapsed = !model.isSidebarVisible
        splitView.layoutSubtreeIfNeeded()
    }

    /// A hosting controller whose SwiftUI content takes the size of its pane, not the other way round.
    private func hosting(_ view: some View) -> NSViewController {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        return controller
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        applyLayout()
    }

    /// The panels open and close without sliding under "Reduce motion" (design §15.18).
    private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func toggleSidebar() {
        guard let sidebarItem else { return }
        let shows = sidebarItem.isCollapsed
        (reducesMotion ? sidebarItem : sidebarItem.animator()).isCollapsed = !shows
        model.isSidebarVisible = shows
    }

    func toggleInspector() {
        guard let inspectorItem else { return }
        let shows = inspectorItem.isCollapsed
        (reducesMotion ? inspectorItem : inspectorItem.animator()).isCollapsed = !shows
        model.isInspectorVisible = shows
    }
}

/// The window's ground. The layer colour is set in `updateLayer`, which runs again when the theme changes.
private final class GroundView: OverlayHostView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(KovanColor.surfaceGround).cgColor
    }
}

/// A split view whose dividers use the design's border colour.
private final class ChromeSplitView: NSSplitView {
    override var dividerColor: NSColor {
        NSColor(KovanColor.line)
    }
}
