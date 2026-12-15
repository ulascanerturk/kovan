import Foundation
import IOSurface

/// What Kovan and its simulator helper process agree on (ADR-0034, design §15.16).
///
/// The helper is the only process that loads the simulator's undocumented frameworks; this module is
/// all the two sides share, and it names none of them.
public enum SimulatorBridgeWire {
    /// The XPC service's name: the bundle identifier of the helper inside the app.
    public static let serviceName = "app.kovan.simbridge"
    /// The helper's bundle, under the app's `Contents/XPCServices`.
    public static let bundleName = "KovanSimulatorBridge.xpc"
    /// What a developer directory handed to the helper must end with: an Xcode, not the Command Line Tools.
    public static let developerDirectorySuffix = "/Contents/Developer"
}

/// How attaching to a simulator's screen went.
public enum SimulatorBridgeStatus: Int, Sendable, CaseIterable {
    /// The surface is there.
    case attached = 0
    /// The surface is there, with an Xcode version the helper was not verified with.
    case unverifiedXcode = 1
    /// The developer directory is no Xcode, or its simulator frameworks are missing.
    case frameworksMissing = 2
    /// The frameworks loaded, but a class, a method or a function the helper needs is not in them.
    case incompatible = 3
    /// No simulator with that identifier.
    case deviceNotFound = 4
    /// The simulator gave no screen surface in time.
    case noSurface = 5
}

/// What a finger does, as ``SimulatorBridgeService/touch(phase:x:y:)`` takes it.
public enum SimulatorTouchPhase: Int, Sendable, CaseIterable {
    /// The finger touches the screen.
    case down = 0
    /// The finger moves on the screen.
    case move = 1
    /// The finger leaves the screen.
    case up = 2
}

/// A hardware button of a simulator.
public enum SimulatorButton: Int, Sendable, CaseIterable {
    /// The home button, or the gesture that stands for it.
    case home = 0
}

/// What Kovan asks of the helper. One connection serves one simulator; messages arrive in order.
@objc public protocol SimulatorBridgeService {
    /// Attaches the connection to a booted simulator's main screen.
    /// - Parameters:
    ///   - udid: the simulator's identifier.
    ///   - developerDirectory: the selected Xcode's developer directory (`xcode-select -p`).
    ///   - reply: the screen surface when there is one, a ``SimulatorBridgeStatus`` raw value, and the
    ///     Xcode version that was found ("" when none).
    func attach(
        udid: String, developerDirectory: String, reply: @escaping @Sendable (IOSurface?, Int, String) -> Void)

    /// One touch event; `x` and `y` are fractions (0…1) of the screen from its top left.
    func touch(phase: Int, x: Double, y: Double)

    /// A finger put down, dragged and lifted over `milliseconds`; the points are fractions of the screen.
    func swipe(fromX: Double, fromY: Double, toX: Double, toY: Double, milliseconds: Int)

    /// A hardware button pressed and released; a ``SimulatorButton`` raw value.
    func press(button: Int)

    /// A key of the hardware keyboard pressed and released, by its HID usage; with shift held if asked.
    func key(usage: Int, shift: Bool)
}

/// What the helper tells Kovan about the screen it is attached to.
@objc public protocol SimulatorBridgeClient {
    /// The simulator replaced its screen surface (another resolution, a restart); nil when it has none.
    func surfaceChanged(_ surface: IOSurface?)

    /// What is in the surface changed.
    func frameChanged()
}
