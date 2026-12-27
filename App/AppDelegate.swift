import AppKit
import KovanAgents
import KovanCore
import KovanPersistence
import KovanTerminal
import KovanUI

/// Composition root: builds the concrete services, injects them into the stores and owns the main window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var mainWindowController: MainWindowController?
    private(set) var model: AppModel?
    private let host = PTYHost()
    private let launchMode = LaunchMode.current
    private let locations = DataLocation.current
    private var agents: AgentServices?
    private var notifications: NotificationComposition?
    private var theme: ThemeController?
    /// Software updates; idle in development, demo and unconfigured builds (ADR-0020).
    private var updates: UpdateController?
    /// Measures how long sessions take to start; the diagnostic bundle reads its last values.
    private let spawnTiming = SpawnTiming()
    /// Measures this launch from the inside; nil unless a measuring script asked (ADR-0037).
    private lazy var probe = PerformanceProbe(
        environment: ProcessInfo.processInfo.environment, isBundled: locations.isBundled)
    /// The diagnostic bundle's services and window (design §23.1).
    private var diagnostics: DiagnosticsComposition?

    func applicationDidFinishLaunching(_ notification: Notification) {
        KovanFont.registerBundledFonts()
        let model = makeModel()
        self.model = model
        model.onConfirmClose = { [weak self] id in self?.confirmClose(id) }
        model.editors.onConfirmClose = { [weak self] id in self?.confirmEditorClose(id) }
        notifications = NotificationComposition(model: model)

        let updates = UpdateController(isBundled: locations.isBundled, isDemo: launchMode.isDemo)
        self.updates = updates
        NSApp.mainMenu = MainMenu.make(updates: updates)
        let profileServices = agents.map { ProfileServices(agents: $0) } ?? ProfileServices(locations: locations)
        let sshHome = locations.accountsHome
        let controller = MainWindowController(
            model: model, profileServices: profileServices,
            sshConfigHosts: { RemoteHostServices.configHosts(home: sshHome) })
        mainWindowController = controller
        diagnostics = DiagnosticsComposition(
            model: model, profiles: profileServices, agents: agents, timing: spawnTiming)
        controller.showWindow(nil)
        NSApp.activate()

        if launchMode.isDemo {
            DemoWorkspace.populate(model, attention: ProcessInfo.processInfo.environment["KOVAN_DEMO_ATTENTION"] == "1")
            showAutopilotMarksForCapture(in: model)
            // `KOVAN_DEMO_CONTEXT=1`: fixed sidebar context (changes, ports, a pull request) for captures.
            if ProcessInfo.processInfo.environment["KOVAN_DEMO_CONTEXT"] == "1" { model.showDemoSessionContext() }
            // `KOVAN_DEMO_DECIDABLE=1`: the waiting session's card offers its decision buttons (for captures).
            if ProcessInfo.processInfo.environment["KOVAN_DEMO_DECIDABLE"] == "1",
                let waiting = model.sessions.activeSessionID
            {
                model.sessions.approvalAwaitsDecision(waiting, until: Date().addingTimeInterval(3600))
            }
        } else {
            Task {
                await agents?.start(delivering: model.sessions)
                agents?.startControl(for: model)
                await openWorkspace(model)
            }
        }
        if launchMode.opensPalette {
            controller.openPalette(scope: launchMode.paletteScope, query: launchMode.paletteQuery)
        }
        if launchMode.opensLauncher {
            controller.openLauncher()
        }
        if let stage = launchMode.accountsStage {
            controller.openAccounts(stage: stage)
        }
        if let creating = launchMode.remoteHostsCreating {
            controller.openRemoteHosts(creating: creating)
        }
        openAutopilotScreensForCapture(of: model, in: controller, launchMode: launchMode)
        // `KOVAN_OPEN_LIMITS=1`: open the window of all account limits at launch (for captures).
        if ProcessInfo.processInfo.environment["KOVAN_OPEN_LIMITS"] == "1" { controller.openAccountLimits() }
        if launchMode.opensTerminalSettings {
            // After the demo sessions or the restored ones are there.
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if let id = model.sessions.activeSessionID { controller.openTerminalSettings(for: id) }
            }
        }
        arrangePanes(of: model, as: launchMode)
        showFindForCapture(in: model)
        if let snapshotPath = launchMode.snapshotPath {
            WindowSnapshot.captureAndQuit(controller.window, to: snapshotPath, after: .seconds(3))
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Ends every child process and writes pending changes before the app quits; the sessions
    /// themselves stay stored for the next launch.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        // Editors are not kept between launches (ADR-0021): unsaved changes are asked about first.
        let unsaved = model.editors.unsavedDocuments.count
        if unsaved > 0 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = KovanStrings.format("editor.quitConfirm.title", unsaved)
            alert.informativeText = KovanStrings.text("editor.quitConfirm.message")
            alert.addButton(withTitle: KovanStrings.text("editor.quitConfirm.quit"))
            alert.addButton(withTitle: KovanStrings.text("sidebar.confirm.cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        Task {
            await model.shutdown()
            await agents?.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Restores the last workspace, or starts a first one with a single shell tab.
    private func openWorkspace(_ model: AppModel) async {
        await model.restore()
        if model.workspace.groups.isEmpty {
            model.newGroup(named: KovanStrings.text("sidebar.group.default"))
        }
        if !locations.isBundled, let scenario = DevelopmentScenario.current() {
            await scenario.run(in: model, agents: agents)
        } else if model.sessions.sessions.isEmpty {
            model.newShellTab()
        }
        if let probe, let window = mainWindowController?.window { await probe.run(in: model, window: window) }
        // The remote machines marked "connect at launch" (ADR-0035); never in a capture run.
        guard launchMode.snapshotPath == nil else { return }
        model.connectLaunchHosts()
        // Every account's limits, a session of it open or not (ADR-0038); after the window has settled, so
        // that the CLIs do not compete with the launch.
        try? await Task.sleep(for: .seconds(3))
        model.refreshUsage()
    }

    // MARK: Menu commands

    /// Help → Create Diagnostic Bundle…: the window that shows one (design §23.1).
    @objc func createDiagnostics(_ sender: Any?) {
        diagnostics?.present()
    }

    /// ⌘T: the agent launcher.
    @objc func newAgent(_ sender: Any?) {
        mainWindowController?.openLauncher()
    }

    @objc func openAccounts(_ sender: Any?) {
        mainWindowController?.openAccounts()
    }

    /// File → "Uzak Makineler…": the remote machine profiles (design §15.17).
    @objc func openRemoteHosts(_ sender: Any?) {
        mainWindowController?.openRemoteHosts()
    }

    @objc func newShellTab(_ sender: Any?) {
        model?.newShellTab()
    }

    @objc func newGroup(_ sender: Any?) {
        model?.newGroupWithShellTab()
    }

    /// ⌘W. A tab with work in progress (an agent, or a shell running a command) asks first.
    @objc func closeTab(_ sender: Any?) {
        model?.closeActiveSession()
    }

    /// The question every "close" of the UI asks before work in progress is ended.
    private func confirmClose(_ id: SessionID) {
        guard let model, let session = model.sessions.sessions[id] else { return }
        guard let window = mainWindowController?.window else {
            Task { await model.sessions.close(id) }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = KovanStrings.format("sidebar.session.closeConfirm.title", session.meta.title)
        alert.informativeText = KovanStrings.text("sidebar.session.closeConfirm.message")
        alert.addButton(withTitle: KovanStrings.text("session.close"))
        alert.addButton(withTitle: KovanStrings.text("sidebar.confirm.cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor in await model.sessions.close(id) }
        }
    }

    /// The question asked before an editor with unsaved changes closes: save, don't save, or cancel.
    private func confirmEditorClose(_ id: EditorID) {
        guard let model, let document = model.editors.documents[id] else { return }
        guard let window = mainWindowController?.window else {
            model.editors.close(id)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = KovanStrings.format("editor.closeConfirm.title", document.title)
        alert.informativeText = KovanStrings.text("editor.closeConfirm.message")
        alert.addButton(withTitle: KovanStrings.text("editor.closeConfirm.save"))
        alert.addButton(withTitle: KovanStrings.text("editor.closeConfirm.discard"))
        alert.addButton(withTitle: KovanStrings.text("sidebar.confirm.cancel"))
        alert.beginSheetModal(for: window) { response in
            Task { @MainActor in
                switch response {
                case .alertFirstButtonReturn: model.editors.saveAndClose(id)
                case .alertSecondButtonReturn: model.editors.close(id)
                default: break
                }
            }
        }
    }

    /// `KOVAN_SPLIT` / `KOVAN_CHANGES`: splits and the changes pane for captures, once the demo sessions
    /// or the restored ones are there; one step after the other.
    private func arrangePanes(of model: AppModel, as launchMode: LaunchMode) {
        let axes = launchMode.splits
        let changesMode = launchMode.changesMode
        let withComments = launchMode.changesComments
        Task {
            for axis in axes {
                try? await Task.sleep(for: .milliseconds(600))
                model.splitPane(axis)
            }
            if let changesMode {
                try? await Task.sleep(for: .milliseconds(600))
                model.showDemoChanges(mode: changesMode, withComments: withComments)
            }
        }
    }

    /// ⌘S outside the editor page (the page saves on its own ⌘S), and File → Save.
    @objc func saveFile(_ sender: Any?) {
        model?.saveActiveEditor()
    }

    /// `KOVAN_OPEN_FILE` and `KOVAN_OPEN_FIND`: a file opened as a single click in the explorer opens it
    /// (the tab comes to the front, the keyboard stays), and the find bar of the tab in front.
    private func showFindForCapture(in model: AppModel) {
        let path = launchMode.openFilePath
        if let path {
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                if let id = model.sessions.activeSessionID { model.openInEditor(path, from: id) }
            }
        }
        guard launchMode.opensFind else { return }
        Task {
            // Once the shell is up, and the file loaded.
            try? await Task.sleep(for: .milliseconds(path == nil ? 1500 : 2200))
            // Straight to the tab in front: a capture run is often not the active application, so no
            // window is the key one.
            model.find(.show)
        }
    }

    /// ⌘F, ⌘G, ⇧⌘G, ⌘E: the view that has the keyboard searches itself when it can (a terminal's find
    /// bar); otherwise the tab in front of the main window is searched, wherever the keyboard is —
    /// in the explorer after a click opened a file, say (design §15.8).
    @objc func find(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        if let target = FindRouting.nativeTarget(for: item, from: NSApp.keyWindow?.firstResponder) {
            NSApp.sendAction(FindRouting.panelAction, to: target, from: FindRouting.standardItem(for: item))
            return
        }
        guard isMainWindowCurrent, let command = FindRouting.command(for: item) else { return }
        model?.find(command)
    }

    /// Whether the main window is the one the user works in: find in its front tab is not for a key
    /// press in another window (the diagnostic bundle, the account limits).
    private var isMainWindowCurrent: Bool {
        guard let window = mainWindowController?.window else { return false }
        return (NSApp.keyWindow ?? NSApp.mainWindow) === window
    }

    /// Whether a find menu item has somewhere to go.
    private func canFind(_ item: NSMenuItem) -> Bool {
        if FindRouting.nativeTarget(for: item, from: NSApp.keyWindow?.firstResponder) != nil { return true }
        return isMainWindowCurrent && model?.canFind == true
    }

    /// ⇧⌘V: a Markdown file's preview, or its text again.
    @objc func toggleMarkdownPreview(_ sender: Any?) {
        model?.togglePreviewOfActiveEditor()
    }

    /// ⌘D: splits the focused pane side by side (design §15.4).
    @objc func splitSideBySide(_ sender: Any?) {
        model?.splitPane(.sideBySide)
    }

    /// ⌘⇧D: splits the focused pane top and bottom.
    @objc func splitStacked(_ sender: Any?) {
        model?.splitPane(.stacked)
    }

    /// ⌘⇧⏎: the focused pane fills the content area; again, the panes come back.
    @objc func togglePaneZoom(_ sender: Any?) {
        model?.togglePaneZoom()
    }

    /// ⌥⌘W: takes the focused pane out of the layout; its tab stays in the strip.
    @objc func closePane(_ sender: Any?) {
        model?.closePane()
    }

    /// ⌥⌘G: the changes of the active terminal's working tree, in a pane beside it; again, closed.
    @objc func toggleChanges(_ sender: Any?) {
        model?.toggleChanges()
    }

    /// ⌥⌘B: the browser of the active terminal, in a pane beside it; again, closed.
    @objc func toggleBrowser(_ sender: Any?) {
        model?.toggleBrowser()
    }

    /// View → "Açık PR'ları Göster (gh)": the sidebar asks `gh` for the branches' open pull requests.
    @objc func togglePullRequests(_ sender: Any?) {
        model?.togglePullRequests()
    }

    /// View → the experimental simulator pane (ADR-0034).
    @objc func toggleSimulatorPane(_ sender: Any?) { model?.toggleSimulatorPane() }

    /// View → Theme: the tag is the theme's position in `AppTheme.allCases`.
    @objc func selectTheme(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, AppTheme.allCases.indices.contains(tag) else { return }
        model?.setTheme(AppTheme.allCases[tag])
    }

    @objc func previousPane(_ sender: Any?) { model?.focusAdjacentPane(-1) }

    @objc func nextPane(_ sender: Any?) { model?.focusAdjacentPane(1) }

    @objc func previousTab(_ sender: Any?) { model?.focusAdjacentTab(-1) }

    @objc func nextTab(_ sender: Any?) { model?.focusAdjacentTab(1) }

    @objc func previousGroup(_ sender: Any?) { model?.focusAdjacentGroup(-1) }

    @objc func nextGroup(_ sender: Any?) { model?.focusAdjacentGroup(1) }

    /// ⌘⇧U. Beeps when no session waits for the user.
    @objc func nextWaiting(_ sender: Any?) {
        if model?.focusNextWaiting() != true { NSSound.beep() }
    }

    @objc func selectTab(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        model?.focusSession(at: item.tag)
    }

    @objc func openPalette(_ sender: Any?) {
        mainWindowController?.openPalette()
    }

    @objc func openModelPalette(_ sender: Any?) {
        mainWindowController?.openPalette(scope: .models)
    }

    @objc func openAccountPalette(_ sender: Any?) {
        mainWindowController?.openPalette(scope: .accounts)
    }

    /// What the session store gets from the layers below: the PTY host, the engine, and how a shell, an
    /// agent CLI and a remote machine's `ssh` are started.
    private func makeSessionDependencies(
        agents: AgentServices?, version: String, inherited: [String: String]
    ) -> SessionDependencies {
        let shellSupport = locations.directory
        let forCapture = launchMode.snapshotPath != nil
        let adapters = AdapterRegistry.standard
        let (timing, probe) = (spawnTiming, probe)
        return SessionDependencies(
            host: host,
            makeEngine: { probe?.makeEngine() ?? TerminalEngines.makeDefault(forCapture: forCapture) },
            shellSpec: { session, directory in
                timing.begin(session)
                let environment =
                    agents?.environment(for: session)
                    ?? SessionEnvironment.make(inherited: inherited, link: nil, appVersion: version)
                let spec = LoginShell.spawnSpec(workingDirectory: directory, environment: environment)
                // Shell integration reports the directory and command status; without it the shell still works.
                let prepared = try? ShellIntegration.prepare(
                    spec: spec, shell: spec.executable, supportDirectory: shellSupport)
                return prepared ?? spec
            },
            agentSpec: { request in
                guard let agents else { throw SessionError.agentsUnavailable }
                timing.begin(request.sessionID)
                return try agents.agentSpec(for: await agents.withLoadedContext(request))
            },
            processStarted: { session, pid in
                timing.end(session)
                agents?.processStarted(session, pid: pid)
            },
            sessionEnded: { session in agents?.sessionEnded(session) },
            sendDecision: { session, decision, request in
                agents?.sendDecision(session, decision, request: request) ?? .noWaitingHook
            },
            releaseDecision: { session, request in agents?.releaseDecision(session, request: request) },
            approvalKeystrokes: { adapters.adapter(for: $0)?.approvalKeystrokes(for: $1) },
            appearance: TerminalTheme.dark,
            isAppActive: { NSApp.isActive },
            modelSwitchStrategy: { agent, model in
                adapters.adapter(for: agent)?.modelSwitchStrategy(to: model) ?? .unsupported
            },
            gitBranch: { directory in GitBranchReader.branch(at: directory) },
            remoteSpec: { session, host in
                timing.begin(session)
                return RemoteHostServices.spawnSpec(for: host, inherited: inherited, appVersion: version)
            }
        )
    }

    private func makeModel() -> AppModel {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let inherited = ProcessInfo.processInfo.environment
        let agents = launchMode.isDemo ? nil : AgentServices(locations: locations, appVersion: version)
        self.agents = agents
        let dependencies = makeSessionDependencies(agents: agents, version: version, inherited: inherited)
        let sessions = SessionStore(dependencies: dependencies)
        if let catalog = agents?.catalog {
            sessions.modelNames = { model in catalog.model(id: model.id)?.model.display }
        }
        let model = AppModel(
            workspace: WorkspaceStore(),
            sessions: sessions,
            accounts: AccountStore(),
            persistence: launchMode.isDemo ? nil : makePersistence()
        )
        if !launchMode.isDemo {
            model.layout.preferences = FileWindowPreferences(
                fileURL: locations.directory.appendingPathComponent("window.json"))
        }
        model.modelCatalog = agents?.catalog ?? (try? ModelCatalog.bundled()) ?? ModelCatalog()
        model.appVersion = version
        // The side assistant runs the account's CLI; without agent support (the demo) it stays unavailable.
        let runner = agents.map { AssistantRunner(agents: $0) }
        model.assistantService = runner
        // A development scenario runs stand-in CLIs that know nothing of limits (ADR-0038).
        if locations.isBundled || DevelopmentScenario.current() == nil { model.usageService = runner }
        composeFileServices(of: model)
        // Rows of the decision log older than 30 days go at launch and once a day, whether the log is kept or not.
        if !launchMode.isDemo { model.startDecisionRetention() }
        // Before the window is made, so that it opens in the right theme.
        theme = ThemeController(model: model, forced: launchMode.theme)
        return model
    }

    /// Worktrees (ADR-0031): a read-only look at repositories, the project scripts the user approved
    /// (digests in the preferences, never a script's text) and the question before one is removed.
    private func composeWorktrees(of model: AppModel) {
        guard !launchMode.isDemo else { return }
        let defaults = UserDefaults.standard
        model.worktrees.inspector = GitWorktreeInspector()
        model.worktrees.approvals = WorktreeApprovals(
            stored: defaults.stringArray(forKey: Self.worktreeApprovalsKey) ?? [],
            save: { defaults.set($0, forKey: Self.worktreeApprovalsKey) })
        model.worktrees.confirmRemoval = { [weak self] prompt in
            await WorktreeRemovalAlert.ask(prompt, in: self?.mainWindowController?.window)
        }
    }

    /// The preferences key of the approved worktree scripts.
    static let worktreeApprovalsKey = "worktree.approvedScripts"

    /// The services that read the user's files and tools for the model.
    private func composeFileServices(of model: AppModel) {
        // The inspector's explorer: local directories, and remote ones over the user's ssh (ADR-0016).
        model.explorerService = FileSystemExplorer()
        // The changes tabs read working trees through the user's git; the demo shows a fixed example.
        model.workingTrees = launchMode.isDemo ? DemoChangesService() : GitWorkingTreeReader()
        composeWorktrees(of: model)
        // Simulators and emulators for the palette (ADR-0032): listed read-only, started in a shell tab.
        if !launchMode.isDemo { DeviceComposition.compose(model) }
        // The sidebar's context (ADR-0024): ports from libproc, pull requests from the user's gh — asked only
        // while the user shows them. The demo shows fixed values instead.
        if !launchMode.isDemo {
            model.listeningPorts = { ListeningPortScanner.ports(underRoot: $0) }
            model.pullRequests = GitHubPullRequestReader()
            model.startSessionContext()
        }
        // Files opened from the explorer in editor tabs (ADR-0021).
        model.textFiles = LocalTextFileStore()
        // What the autopilot's rules may know about the disk (ADR-0036), and the question before a group
        // becomes unrestricted. Without the file system every approval of the autopilot stays with the user.
        model.policyFileSystem = LocalPolicyFileSystem.make()
        model.confirmUnrestrictedRules = { [weak self] group in
            await UnrestrictedRulesAlert.ask(group: group, in: self?.mainWindowController?.window)
        }
    }

    /// Opens the database and builds the repositories. A failure leaves the app running in memory.
    private func makePersistence() -> PersistencePorts? {
        do {
            let directory = locations.directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let database = try KovanDatabase(fileURL: directory.appendingPathComponent("kovan.sqlite"))
            return PersistencePorts(
                workspace: GRDBWorkspaceRepository(database: database),
                sessions: DebouncedSessionRepository(base: GRDBSessionRepository(database: database)),
                accounts: GRDBAccountRepository(database: database),
                remoteHosts: GRDBRemoteHostRepository(database: database),
                decisionLog: GRDBAutopilotDecisionLog(database: database)
            )
        } catch {
            NSLog("Kovan: the database could not be opened; nothing will be saved. %@", error.localizedDescription)
            return nil
        }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(stopAutopilot(_:)) {
            return model?.autopilot.isOn == true
        }
        if menuItem.action == #selector(saveFile(_:)) {
            return model?.canSaveActiveEditor == true
        }
        if menuItem.action == #selector(toggleMarkdownPreview(_:)) {
            return model?.canTogglePreview == true
        }
        if menuItem.action == #selector(find(_:)) {
            return canFind(menuItem)
        }
        if menuItem.action == #selector(splitSideBySide(_:)) || menuItem.action == #selector(splitStacked(_:)) {
            return model?.canSplit == true
        }
        if menuItem.action == #selector(togglePullRequests(_:)) {
            menuItem.state = model?.showsPullRequests == true ? .on : .off
            return model != nil
        }
        if menuItem.action == #selector(selectTheme(_:)) {
            menuItem.state =
                model.map { AppTheme.allCases.firstIndex(of: $0.theme) == menuItem.tag } == true ? .on : .off
            return model != nil
        }
        if menuItem.action == #selector(toggleSimulatorPane(_:)) {
            menuItem.state = model?.showsSimulatorPane == true ? .on : .off
            return model?.devices.canEmbedSimulators == true
        }
        if menuItem.action == #selector(toggleChanges(_:)) {
            menuItem.state = model?.isChangesOnScreen == true ? .on : .off
            return model?.canToggleChanges == true
        }
        if menuItem.action == #selector(toggleBrowser(_:)) {
            menuItem.state = model?.isBrowserOnScreen == true ? .on : .off
            return model?.canToggleBrowser == true
        }
        if menuItem.action == #selector(togglePaneZoom(_:)) {
            menuItem.state = model?.isPaneZoomed == true ? .on : .off
            return model?.isSplit == true
        }
        let paneActions = [#selector(closePane(_:)), #selector(previousPane(_:)), #selector(nextPane(_:))]
        if let action = menuItem.action, paneActions.contains(action) {
            return model?.isSplit == true
        }
        return true
    }
}
