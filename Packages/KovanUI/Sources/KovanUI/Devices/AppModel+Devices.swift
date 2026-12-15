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
    /// sees them run — an emulator's log stays there, and closing the tab stops it. The device's own
    /// window is outside Kovan.
    /// - Returns: the shell tab; nil when the device is not listed any more or no tab could be opened.
    @discardableResult
    public func startDevice(_ id: LaunchableDevice.ID) async -> SessionID? {
        guard let device = devices.devices.first(where: { $0.id == id }) else { return nil }
        let group = activeGroup?.id ?? newGroup(named: Strings.text("sidebar.group.default"))
        let directory =
            sessions.activeSession?.meta.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        do {
            let shell = try await sessions.openShell(in: group, cwd: directory)
            sessions.sessions[shell]?.process?.write(Array((ShellLine.joined(device.commands) + "\n").utf8))
            return shell
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }
}
