import CoreGraphics
import Foundation
import IOSurface
import KovanSimulatorWire
import SimBridgeCore

/// One connection from Kovan: one simulator's screen and input (design §15.16).
///
/// `@unchecked Sendable`: what changes is touched only on `queue`; input is sent on `inputs`, in the
/// order it arrived.
final class SimulatorSession: NSObject, SimulatorBridgeService, @unchecked Sendable {
    /// How long the simulator is given to hand over its screen surface.
    static let surfaceTimeout: DispatchTimeInterval = .seconds(3)
    /// The usage of the left shift key.
    static let shiftUsage: UInt32 = 0xE1
    /// How long a key is held, and the pause after it, in microseconds.
    static let keyHold: useconds_t = 15_000
    static let keyGap: useconds_t = 30_000

    private let queue = DispatchQueue(label: "app.kovan.simbridge.session")
    private let inputs = DispatchQueue(label: "app.kovan.simbridge.input")
    private weak var connection: NSXPCConnection?

    private var frameworks: SimulatorFrameworks?
    private var screen: AnyObject?
    private var events: AnyObject?
    private var registration: NSUUID?
    private var input: AnyObject?
    private var answered = false

    init(connection: NSXPCConnection) {
        self.connection = connection
    }

    private var client: (any SimulatorBridgeClient)? {
        connection?.remoteObjectProxy as? any SimulatorBridgeClient
    }

    // MARK: Attaching

    func attach(
        udid: String, developerDirectory: String, reply: @escaping @Sendable (IOSurface?, Int, String) -> Void
    ) {
        queue.async { [self] in
            guard registration == nil else { return reply(nil, SimulatorBridgeStatus.noSurface.rawValue, "") }
            guard let xcode = XcodeInstallation(developerDirectory: developerDirectory) else {
                return reply(nil, SimulatorBridgeStatus.frameworksMissing.rawValue, "")
            }
            let version = xcode.version()
            let loaded: SimulatorFrameworks
            switch SimulatorFrameworks.load(xcode) {
            case .success(let frameworks): loaded = frameworks
            case .failure(let error): return reply(nil, error.status.rawValue, version)
            }
            guard let device = loaded.device(udid: udid, developerDirectory: developerDirectory) else {
                return reply(nil, SimulatorBridgeStatus.deviceNotFound.rawValue, version)
            }
            guard let (screen, events) = loaded.screen(of: device) else {
                return reply(nil, SimulatorBridgeStatus.incompatible.rawValue, version)
            }
            frameworks = loaded
            self.screen = screen
            self.events = events
            input = loaded.input(of: device)
            let status: SimulatorBridgeStatus = XcodeInstallation.isVerified(version) ? .attached : .unverifiedXcode
            watch(events, status: status, version: version, reply: reply)
        }
    }

    /// Asks the screen for its surface and its frames. The first surface answers `attach`; later ones
    /// and every frame go to Kovan as they come.
    private func watch(
        _ events: AnyObject, status: SimulatorBridgeStatus, version: String,
        reply: @escaping @Sendable (IOSurface?, Int, String) -> Void
    ) {
        let frame: @convention(block) () -> Void = { [weak self] in
            self?.client?.frameChanged()
        }
        let surfaces: @convention(block) (IOSurface?, IOSurface?) -> Void = { [weak self] unmasked, _ in
            guard let self else { return }
            if answered {
                client?.surfaceChanged(unmasked)
            } else if let unmasked {
                answered = true
                reply(unmasked, status.rawValue, version)
            }
        }
        let properties: @convention(block) (AnyObject?) -> Void = { _ in }
        let registration = NSUUID()
        self.registration = registration
        typealias RegisterCall =
            @convention(c) (AnyObject, Selector, NSUUID, DispatchQueue, AnyObject, AnyObject, AnyObject) -> Void
        // The callbacks run on `queue`, like everything else that touches this session's state.
        unsafeBitCast(messageSend, to: RegisterCall.self)(
            events, SimulatorFrameworks.Selectors.register, registration, queue,
            unsafeBitCast(frame, to: AnyObject.self),
            unsafeBitCast(surfaces, to: AnyObject.self), unsafeBitCast(properties, to: AnyObject.self))
        queue.asyncAfter(deadline: .now() + Self.surfaceTimeout) { [weak self] in
            guard let self, !answered else { return }
            answered = true
            reply(nil, SimulatorBridgeStatus.noSurface.rawValue, version)
        }
    }

    /// Lets go of the simulator; called when the connection ends.
    func detach() {
        queue.async { [self] in
            if let events, let registration {
                typealias UnregisterCall = @convention(c) (AnyObject, Selector, NSUUID) -> Void
                unsafeBitCast(messageSend, to: UnregisterCall.self)(
                    events, SimulatorFrameworks.Selectors.unregister, registration)
            }
            registration = nil
            events = nil
            screen = nil
            input = nil
        }
    }

    // MARK: Input

    /// Runs `body` with what sending needs, after the input that came before it.
    private func withInput(_ body: @escaping @Sendable (SimulatorFrameworks, AnyObject) -> Void) {
        queue.async { [self] in
            guard let frameworks, let input else { return }
            // The input object is used on one queue only; the framework sends asynchronously itself.
            nonisolated(unsafe) let target = input
            inputs.async { body(frameworks, target) }
        }
    }

    private static func touchMessage(
        _ frameworks: SimulatorFrameworks, _ type: Int, x: Double, y: Double
    ) -> UnsafeMutableRawPointer? {
        guard x.isFinite, y.isFinite else { return nil }
        var point = CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
        // A size of one: the point is already a fraction of the screen.
        return frameworks.mouseMessage(
            &point, nil, SimulatorFrameworks.touchTarget, type, 0, CGSize(width: 1, height: 1))
    }

    func touch(phase: Int, x: Double, y: Double) {
        guard let phase = SimulatorTouchPhase(rawValue: phase) else { return }
        let type =
            switch phase {
            case .down: SimulatorFrameworks.touchDown
            case .move: SimulatorFrameworks.touchMove
            case .up: SimulatorFrameworks.touchUp
            }
        withInput { frameworks, input in
            frameworks.send(Self.touchMessage(frameworks, type, x: x, y: y), through: input)
        }
    }

    func swipe(fromX: Double, fromY: Double, toX: Double, toY: Double, milliseconds: Int) {
        let steps = SwipePlan.steps(fromX: fromX, fromY: fromY, toX: toX, toY: toY, milliseconds: milliseconds)
        withInput { frameworks, input in
            for step in steps {
                if step.delayMilliseconds > 0 { usleep(useconds_t(step.delayMilliseconds) * 1000) }
                let type =
                    switch step.phase {
                    case .down: SimulatorFrameworks.touchDown
                    case .move: SimulatorFrameworks.touchMove
                    case .up: SimulatorFrameworks.touchUp
                    }
                frameworks.send(Self.touchMessage(frameworks, type, x: step.x, y: step.y), through: input)
            }
        }
    }

    func press(button: Int) {
        guard SimulatorButton(rawValue: button) == .home else { return }
        withInput { frameworks, input in
            let target = SimulatorFrameworks.buttonTarget
            frameworks.send(frameworks.buttonMessage(0, SimulatorFrameworks.pressed, target), through: input)
            usleep(60_000)
            frameworks.send(frameworks.buttonMessage(0, SimulatorFrameworks.released, target), through: input)
        }
    }

    func key(usage: Int, shift: Bool) {
        // The keyboard page: letters to the keypad, nothing above.
        guard (0x04...0x65).contains(usage) else { return }
        let key = UInt32(usage)
        withInput { frameworks, input in
            func send(_ usage: UInt32, _ operation: Int32) {
                frameworks.send(frameworks.keyboardMessage(usage, operation), through: input)
            }
            if shift { send(Self.shiftUsage, SimulatorFrameworks.pressed) }
            send(key, SimulatorFrameworks.pressed)
            usleep(Self.keyHold)
            send(key, SimulatorFrameworks.released)
            if shift { send(Self.shiftUsage, SimulatorFrameworks.released) }
            // Keys that follow each other without a pause are dropped by the simulator.
            usleep(Self.keyGap)
        }
    }
}
