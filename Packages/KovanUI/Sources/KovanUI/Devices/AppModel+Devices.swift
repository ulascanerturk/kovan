import Foundation
import KovanCore
import Observation

/// The simulators and emulators of this Mac, as last listed (ADR-0032).
@MainActor
@Observable
public final class DeviceCenter {
    /// Lists the devices; set by the app. Nil lists none.
    @ObservationIgnored public var lister: (any DeviceListing)?
    /// The devices of the last listing.
    public internal(set) var devices: [LaunchableDevice] = []
    /// The device tabs: the screens of the emulators and simulators Kovan started (design §15.15, §15.16).
    public let screens = DeviceScreenStore()
    /// Whether this build can show an iOS simulator in a device pane: its helper process is in the app
    /// bundle (ADR-0034). Set by the app; a bare development binary has none.
    public var canEmbedSimulators = false

    @ObservationIgnored var refreshing: Task<Void, Never>?

    /// Creates an empty center.
    public init() {}
}

/// Starting a simulator or an emulator from Kovan (design §15.14) and its device pane (§15.15, §15.16).
extension AppModel {
    /// Lists the devices again; a listing that is under way is awaited instead of repeated.
    @discardableResult
    public func refreshDevices() -> Task<Void, Never> {
        if let refreshing = devices.refreshing { return refreshing }
        guard let lister = devices.lister else { return Task {} }
        let task = Task { [weak self] in
            let listed = await lister.devices()
            guard let self else { return }
            self.devices.refreshing = nil
            if self.devices.devices != listed { self.devices.devices = listed }
        }
        devices.refreshing = task
        return task
    }

    /// Whether a simulator started now shows in a device pane: the user turned it on and this build has
    /// the helper (ADR-0034).
    public var embedsSimulators: Bool { showsSimulatorPane && devices.canEmbedSimulators }

    /// Turns the simulator pane on or off (experimental, design §15.16). Simulators that run keep the
    /// place they have.
    public func toggleSimulatorPane() {
        showsSimulatorPane.toggle()
    }

    /// Starts a device: its commands are typed into a new shell tab of the active group, where the user
    /// sees them run — an emulator's log stays there, and closing the tab stops it. An emulator starts
    /// without a window and its screen opens in a device pane beside the tab that was in front
    /// (ADR-0033). A simulator opens in its own window — or, when the simulator pane is on, boots without
    /// one and gets a device pane too (ADR-0034).
    /// - Returns: the shell tab; nil when the device is not listed any more or no tab could be opened.
    @discardableResult
    public func startDevice(_ id: LaunchableDevice.ID) async -> SessionID? {
        guard let device = devices.devices.first(where: { $0.id == id }) else { return nil }
        let front = frontTab
        // A device with a pane leaves its shell behind the tab the user was in: they came for its screen.
        let hasPane = device.kind == .androidEmulator || embedsSimulators
        // A simulator that has a session already is only shown again: booting it twice is an error.
        if device.kind == .iosSimulator, hasPane, let session = devices.screens.session(ofSimulator: device.identifier),
            sessions.sessions[session] != nil
        {
            showDevice(of: session, beside: front)
            return session
        }
        guard
            let shell = await typeInNewShell(
                ShellLine.joined(device.commands(embedded: hasPane)), focusing: !hasPane || front == nil)
        else { return nil }
        if hasPane {
            devices.screens.register(
                shell, device: RunningDevice(kind: device.kind, identifier: device.identifier, name: device.name))
            showDevice(of: shell, beside: front)
        }
        return shell
    }

    /// Shuts a running simulator down: the command is typed into the shell tab that started it — or a new
    /// one — where the user sees it run (design §15.16). A simulator without a window has no other way
    /// to be closed from Kovan.
    /// - Returns: the shell tab the command went to; nil when the device is not a running simulator.
    @discardableResult
    public func shutDownDevice(_ id: LaunchableDevice.ID) async -> SessionID? {
        guard let device = devices.devices.first(where: { $0.id == id }), let command = device.shutdownCommand
        else { return nil }
        let line = ShellLine.joined([command])
        if let session = devices.screens.session(ofSimulator: device.identifier),
            let process = sessions.sessions[session]?.process
        {
            process.write(Array((line + "\n").utf8))
            devices.screens.close(session)
            devices.screens.forget(session)
            return session
        }
        return await typeInNewShell(line, focusing: true)
    }

    /// Shows a simulator in the Simulator app instead: for a pane that cannot show it (design §15.16).
    /// The command is typed into the session's own shell.
    func openSimulatorApp(for session: SessionID) {
        guard devices.screens.devices[session]?.kind == .iosSimulator,
            let process = sessions.sessions[session]?.process
        else { return }
        process.write(Array((ShellLine.joined([LaunchableDevice.openSimulatorApp]) + "\n").utf8))
    }

    /// Opens a shell tab in the active group and types a line into it.
    private func typeInNewShell(_ line: String, focusing: Bool) async -> SessionID? {
        let group = activeGroup?.id ?? newGroup(named: Strings.text("sidebar.group.default"))
        let directory =
            sessions.activeSession?.meta.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        do {
            let shell = try await sessions.openShell(in: group, cwd: directory, focusing: focusing)
            sessions.sessions[shell]?.process?.write(Array((line + "\n").utf8))
            return shell
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    // MARK: Device tabs

    /// Connects the device tabs to the other stores; called once when the model is created.
    func wireDeviceScreens() {
        let screens = devices.screens
        // A device tab in front takes the place of an editor, a changes tab or a browser tab in front.
        screens.onActivate = { [weak self] _ in
            self?.clearFront(except: .device)
            self?.syncPanes()
        }
        screens.onClosed = { [weak self] _ in self?.panesChanged() }
        screens.onFrontReleased = { [weak sessions] in
            if let id = sessions?.activeSessionID { sessions?.focus(id) }
        }
        screens.focusSuccessor = { [weak self] session in
            guard let self, let group = self.sessions.sessions[session]?.meta.groupID else { return false }
            return self.takeFocusAfterClose(in: group)
        }
    }

    /// Whether a session's device tab is drawn: in front, or as a pane of the layout on screen.
    func isDeviceVisible(_ session: SessionID) -> Bool {
        devices.screens.screens[session] != nil && (frontTab == .device(session) || isOnScreen(.device(session)))
    }

    /// The sessions whose device has no device tab on screen: the palette offers to show it.
    var hiddenDevices: [(session: SessionID, name: String)] {
        devices.screens.devices.filter { sessions.sessions[$0.key] != nil && !isDeviceVisible($0.key) }
            .map { ($0.key, $0.value.name) }.sorted { $0.name < $1.name }
    }

    /// Puts the device tab of a session that runs an emulator on screen: in a pane beside `anchor` — or
    /// the tab in front — when the group has room, else in front as a tab. A tab that is on screen
    /// already stays where it is.
    func showDevice(of session: SessionID, beside anchor: TabRef? = nil) {
        guard let runtime = sessions.sessions[session], devices.screens.open(for: session) != nil,
            !isDeviceVisible(session)
        else { return }
        let tab = TabRef.device(session)
        let group = runtime.meta.groupID
        if let beside = anchor ?? frontTab, beside != tab, groupID(of: beside) == group {
            addPane(tab, beside: beside, axis: .sideBySide, in: group)
        }
        syncPanes()
        if !isDeviceVisible(session) { focus(tab) }
    }
}
