import Foundation

/// A simulator or an emulator on this Mac that can be started from Kovan (ADR-0032).
///
/// Kovan starts none itself: ``commands`` are typed into a shell tab, where the user sees them run.
public struct LaunchableDevice: Sendable, Equatable, Identifiable {
    /// What the device is.
    public enum Kind: String, Sendable {
        case iosSimulator
        case androidEmulator
    }

    /// What the device is.
    public var kind: Kind
    /// The simulator's UDID, or the Android virtual device's name.
    public var identifier: String
    /// The name to show.
    public var name: String
    /// More to tell it by, such as the simulator's runtime ("iOS 18.2").
    public var detail: String?
    /// Whether the simulator is running already.
    public var isBooted: Bool
    /// The program that starts an Android virtual device: the SDK's `emulator`.
    public var launcher: String?

    /// Stable across a listing: the kind and the identifier.
    public var id: String { "\(kind.rawValue):\(identifier)" }

    /// Creates a device.
    public init(
        kind: Kind, identifier: String, name: String, detail: String? = nil, isBooted: Bool = false,
        launcher: String? = nil
    ) {
        self.kind = kind
        self.identifier = identifier
        self.name = name
        self.detail = detail
        self.isBooted = isBooted
        self.launcher = launcher
    }

    /// The commands that start the device, each as words; a later one runs only if the one before it
    /// succeeded. A simulator gets its own window, and one that runs already is only brought to the front:
    /// booting it again is an error. An emulator starts without a window: its screen is shown in a device
    /// pane (ADR-0033).
    public var commands: [[String]] { commands(embedded: false) }

    /// The commands that start the device.
    /// - Parameter embedded: a simulator starts without a window, for a device pane (ADR-0034): it is
    ///   booted and `bootstatus` shows in the shell how far it is; one that runs already is only asked
    ///   for its status. An emulator never has a window.
    public func commands(embedded: Bool) -> [[String]] {
        switch kind {
        case .iosSimulator:
            if embedded {
                let status = ["xcrun", "simctl", "bootstatus", identifier]
                return isBooted ? [status] : [["xcrun", "simctl", "boot", identifier], status]
            }
            let open = ["open", "-a", "Simulator"]
            return isBooted ? [open] : [["xcrun", "simctl", "boot", identifier], open]
        case .androidEmulator:
            return [[launcher ?? "emulator", "-avd", identifier, "-no-window"]]
        }
    }

    /// The command that shuts a running simulator down; nil for anything else — an emulator ends with
    /// the shell that runs it.
    public var shutdownCommand: [String]? {
        kind == .iosSimulator && isBooted ? ["xcrun", "simctl", "shutdown", identifier] : nil
    }

    /// The command that shows the Simulator app, for a simulator whose pane cannot show it.
    public static let openSimulatorApp = ["open", "-a", "Simulator"]
}

/// Lists the simulators and emulators of this Mac (ADR-0032). Read-only.
public protocol DeviceListing: Sendable {
    /// The devices that can be started, simulators first; empty when the tools are not installed.
    func devices() async -> [LaunchableDevice]
}
