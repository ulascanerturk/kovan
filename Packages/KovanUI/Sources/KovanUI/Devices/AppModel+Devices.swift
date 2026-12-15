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
    /// The device tabs: the screens of the emulators Kovan started (design §15.15).
    public let screens = DeviceScreenStore()

    @ObservationIgnored var refreshing: Task<Void, Never>?

    /// Creates an empty center.
    public init() {}
}

/// Starting a simulator or an emulator from Kovan (design §15.14).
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

    /// Starts a device: its commands are typed into a new shell tab of the active group, where the user
    /// sees them run — an emulator's log stays there, and closing the tab stops it. A simulator's window is
    /// outside Kovan; an emulator starts without one and its screen opens in a device pane beside the tab
    /// that was in front (ADR-0033).
    /// - Returns: the shell tab; nil when the device is not listed any more or no tab could be opened.
    @discardableResult
    public func startDevice(_ id: LaunchableDevice.ID) async -> SessionID? {
        guard let device = devices.devices.first(where: { $0.id == id }) else { return nil }
        let group = activeGroup?.id ?? newGroup(named: Strings.text("sidebar.group.default"))
        let directory =
            sessions.activeSession?.meta.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        let front = frontTab
        do {
            // An emulator's shell stays behind the tab the user was in: what they came for is its screen.
            let isEmulator = device.kind == .androidEmulator
            let shell = try await sessions.openShell(in: group, cwd: directory, focusing: !isEmulator || front == nil)
            sessions.sessions[shell]?.process?.write(Array((ShellLine.joined(device.commands) + "\n").utf8))
            if isEmulator {
                devices.screens.register(shell, virtualDevice: device.identifier)
                showDevice(of: shell, beside: front)
            }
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

    /// The sessions whose emulator has no device tab on screen: the palette offers to show it.
    var hiddenDevices: [(session: SessionID, name: String)] {
        devices.screens.emulators.filter { sessions.sessions[$0.key] != nil && !isDeviceVisible($0.key) }
            .map { ($0.key, $0.value) }.sorted { $0.name < $1.name }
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
