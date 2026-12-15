import Foundation
import IOSurface
import KovanCore
import KovanSimulatorWire
import os

/// The helper process as one simulator's connection sees it.
///
/// `@unchecked Sendable`: the service is an XPC proxy, which may be called from any thread; messages
/// sent through one connection arrive in the order they were sent.
struct SimulatorHelperLink: @unchecked Sendable {
    /// Where the requests go.
    var service: any SimulatorBridgeService
    /// Ends the connection.
    var close: @Sendable () -> Void
}

/// The ``DeviceScreenStreaming`` port for iOS simulators (ADR-0034, design §15.16).
///
/// The screen and the input of a simulator are only reachable through frameworks Apple does not document.
/// This type never touches them: it talks to Kovan's helper process, which does, and gets the simulator's
/// screen as a shared surface. When the helper is not in the build, does not start or ends, the pane is
/// told so and nothing else in Kovan is affected.
public final class SimulatorDeviceBridge: DeviceScreenStreaming {
    /// The longest a short tool run may take.
    static let timeout: Duration = .seconds(5)

    /// One attached simulator: where its input goes and how large its screen is.
    private struct Attachment: Sendable {
        var link: SimulatorHelperLink
        var width: Int
        var height: Int
    }

    /// What the helper answered to "attach".
    private struct Answer {
        var surface: IOSurface?
        var status: Int
        var version: String
    }

    private let isHelperPresent: @Sendable () -> Bool
    private let developerDirectory: @Sendable () async -> String?
    private let bootedSimulators: @Sendable () async -> Set<String>
    private let connect: @Sendable (any SimulatorBridgeClient, @escaping @Sendable () -> Void) -> SimulatorHelperLink?
    private let attachments = OSAllocatedUnfairLock(initialState: [String: Attachment]())

    /// Creates the bridge over the helper inside `bundle`.
    public convenience init(bundle: Bundle = .main) {
        let helper = bundle.bundleURL
            .appendingPathComponent("Contents/XPCServices", isDirectory: true)
            .appendingPathComponent(SimulatorBridgeWire.bundleName, isDirectory: true)
        self.init(
            isHelperPresent: { FileManager.default.fileExists(atPath: helper.path) },
            developerDirectory: { await Self.selectedDeveloperDirectory() },
            bootedSimulators: { await Self.listBootedSimulators() },
            connect: { Self.connectToHelper(client: $0, onClosed: $1) })
    }

    init(
        isHelperPresent: @escaping @Sendable () -> Bool,
        developerDirectory: @escaping @Sendable () async -> String?,
        bootedSimulators: @escaping @Sendable () async -> Set<String>,
        connect: @escaping @Sendable (any SimulatorBridgeClient, @escaping @Sendable () -> Void) -> SimulatorHelperLink?
    ) {
        self.isHelperPresent = isHelperPresent
        self.developerDirectory = developerDirectory
        self.bootedSimulators = bootedSimulators
        self.connect = connect
    }

    /// Whether this build has the helper process: a bundled app does, a bare development binary does not.
    public var isAvailable: Bool { isHelperPresent() }

    // MARK: DeviceScreenStreaming

    /// The simulator's identifier once it is booted; nil until then.
    public func serial(ofVirtualDevice name: String) async -> String? {
        await bootedSimulators().contains(name) ? name : nil
    }

    /// The simulator's screen: a notice if there is one, the surface, then a word for every change.
    public func screen(of serial: String) -> AsyncStream<DeviceScreenEvent> {
        let (stream, continuation) = AsyncStream<DeviceScreenEvent>.makeStream()
        let closing = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
        let start = Task { [self] in
            guard isHelperPresent() else { return Self.fail(continuation, .helperUnavailable) }
            guard let directory = await developerDirectory() else { return Self.fail(continuation, .xcodeMissing) }
            guard !Task.isCancelled else { return }
            let client = SimulatorScreenClient(
                onSurface: { [weak self] surface in
                    guard let surface else { return }
                    self?.resize(serial, to: surface)
                    continuation.yield(.surface(Self.reference(surface)))
                },
                onFrame: { continuation.yield(.surfaceChanged) })
            // The helper ended, or the connection could not be made.
            guard let link = connect(client, { Self.fail(continuation, .helperUnavailable) }) else {
                return Self.fail(continuation, .helperUnavailable)
            }
            closing.withLock { $0 = link.close }
            link.service.attach(udid: serial, developerDirectory: directory) { [weak self] surface, status, version in
                let answer = Answer(surface: surface, status: status, version: version)
                self?.attached(serial, link: link, answer: answer, to: continuation)
            }
        }
        continuation.onTermination = { [weak self] _ in
            start.cancel()
            self?.attachments.withLock { $0[serial] = nil }
            closing.withLock { $0 }?()
        }
        return stream
    }

    /// Sends one input to an attached simulator; anything else is dropped.
    public func send(_ input: DeviceInput, to serial: String) async {
        guard let attachment = attachments.withLock({ $0[serial] }), attachment.width > 0, attachment.height > 0
        else { return }
        let service = attachment.link.service
        // The middle of the pixel, as a fraction of the screen.
        func fraction(_ pixel: Int, of size: Int) -> Double {
            min(max((Double(pixel) + 0.5) / Double(size), 0), 1)
        }
        func touch(_ phase: SimulatorTouchPhase, _ x: Int, _ y: Int) {
            service.touch(
                phase: phase.rawValue, x: fraction(x, of: attachment.width), y: fraction(y, of: attachment.height))
        }
        switch input {
        case .touch(.down, let x, let y): touch(.down, x, y)
        case .touch(.move, let x, let y): touch(.move, x, y)
        // A touch that was given up ends where it is told to: the simulator has no "cancel".
        case .touch(.up, let x, let y), .touch(.cancel, let x, let y): touch(.up, x, y)
        case .tap(let x, let y):
            touch(.down, x, y)
            touch(.up, x, y)
        case .swipe(let fromX, let fromY, let toX, let toY, let milliseconds):
            service.swipe(
                fromX: fraction(fromX, of: attachment.width), fromY: fraction(fromY, of: attachment.height),
                toX: fraction(toX, of: attachment.width), toY: fraction(toY, of: attachment.height),
                milliseconds: min(
                    max(milliseconds, DeviceInput.swipeDuration.lowerBound), DeviceInput.swipeDuration.upperBound))
        case .text(let text):
            for stroke in SimulatorKeyboard.strokes(for: text) { service.key(usage: stroke.usage, shift: stroke.shift) }
        case .key(.home):
            service.press(button: SimulatorButton.home.rawValue)
        case .key(let key):
            if let stroke = SimulatorKeyboard.stroke(for: key) { service.key(usage: stroke.usage, shift: stroke.shift) }
        }
    }

    // MARK: Attaching

    private func attached(
        _ serial: String, link: SimulatorHelperLink, answer: Answer,
        to continuation: AsyncStream<DeviceScreenEvent>.Continuation
    ) {
        switch SimulatorBridgeStatus(rawValue: answer.status) {
        case .attached, .unverifiedXcode:
            guard let surface = answer.surface else { return Self.end(continuation) }
            if answer.status == SimulatorBridgeStatus.unverifiedXcode.rawValue {
                continuation.yield(.notice(.unverifiedXcode(version: answer.version)))
            }
            attachments.withLock {
                $0[serial] = Attachment(link: link, width: surface.width, height: surface.height)
            }
            continuation.yield(.surface(Self.reference(surface)))
        case .frameworksMissing: Self.fail(continuation, .xcodeMissing)
        case .incompatible, nil: Self.fail(continuation, .incompatible)
        case .deviceNotFound, .noSurface: Self.end(continuation)
        }
    }

    private func resize(_ serial: String, to surface: IOSurface) {
        attachments.withLock {
            $0[serial]?.width = surface.width
            $0[serial]?.height = surface.height
        }
    }

    private static func reference(_ surface: IOSurface) -> DeviceSurfaceReference {
        DeviceSurfaceReference(object: surface, width: surface.width, height: surface.height)
    }

    private static func fail(_ continuation: AsyncStream<DeviceScreenEvent>.Continuation, _ notice: DeviceScreenNotice)
    {
        continuation.yield(.notice(notice))
        end(continuation)
    }

    private static func end(_ continuation: AsyncStream<DeviceScreenEvent>.Continuation) {
        continuation.yield(.ended)
        continuation.finish()
    }

    // MARK: The helper and the tools

    /// Opens a connection to the helper inside the app; launchd starts the helper on the first message.
    /// - Parameter onClosed: called when the helper ended or cannot be reached.
    private static func connectToHelper(
        client: any SimulatorBridgeClient, onClosed: @escaping @Sendable () -> Void
    ) -> SimulatorHelperLink? {
        // `NSXPCConnection` may be invalidated from any thread; that is all the closure below does.
        nonisolated(unsafe) let connection = NSXPCConnection(serviceName: SimulatorBridgeWire.serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: SimulatorBridgeService.self)
        connection.exportedInterface = NSXPCInterface(with: SimulatorBridgeClient.self)
        connection.exportedObject = client
        connection.interruptionHandler = onClosed
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in onClosed() }
        guard let service = proxy as? any SimulatorBridgeService else {
            connection.invalidate()
            return nil
        }
        return SimulatorHelperLink(service: service, close: { connection.invalidate() })
    }

    /// The selected Xcode's developer directory; nil when only the Command Line Tools are selected.
    static func selectedDeveloperDirectory() async -> String? {
        guard
            let outcome = try? await run(URL(fileURLWithPath: "/usr/bin/xcode-select"), ["-p"]),
            outcome.status == 0
        else { return nil }
        return developerDirectory(fromOutput: outcome.standardOutput)
    }

    /// The directory `xcode-select -p` printed, when it is an Xcode's.
    static func developerDirectory(fromOutput data: Data) -> String? {
        let path = (String(bytes: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") && path.hasSuffix(SimulatorBridgeWire.developerDirectorySuffix) ? path : nil
    }

    /// The identifiers of the simulators that are booted now.
    static func listBootedSimulators() async -> Set<String> {
        guard
            let outcome = try? await run(
                URL(fileURLWithPath: "/usr/bin/xcrun"), ["simctl", "list", "devices", "available", "--json"]),
            outcome.status == 0, !outcome.truncated
        else { return [] }
        return bootedSimulators(fromJSON: outcome.standardOutput)
    }

    /// The booted devices in `simctl list devices --json`, whatever their runtime.
    static func bootedSimulators(fromJSON data: Data) -> Set<String> {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let runtimes = root["devices"] as? [String: Any]
        else { return [] }
        var booted: Set<String> = []
        for case let entries as [[String: Any]] in runtimes.values {
            for entry in entries where entry["state"] as? String == "Booted" {
                if let udid = entry["udid"] as? String { booted.insert(udid) }
            }
        }
        return booted
    }

    private static func run(_ executable: URL, _ arguments: [String]) async throws -> BoundedProcess.Outcome {
        try await BoundedProcess.run(
            executable: executable, arguments: arguments, input: Data(), timeout: timeout,
            outputLimit: DeviceLister.outputBytes,
            environment: [
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "LC_ALL": "C",
            ])
    }
}

/// Receives what the helper says about one simulator's screen and hands it on.
///
/// `@unchecked Sendable`: the two closures are set once and are themselves safe to call from the
/// connection's queue.
final class SimulatorScreenClient: NSObject, SimulatorBridgeClient, @unchecked Sendable {
    private let onSurface: @Sendable (IOSurface?) -> Void
    private let onFrame: @Sendable () -> Void

    init(onSurface: @escaping @Sendable (IOSurface?) -> Void, onFrame: @escaping @Sendable () -> Void) {
        self.onSurface = onSurface
        self.onFrame = onFrame
    }

    func surfaceChanged(_ surface: IOSurface?) {
        onSurface(surface)
    }

    func frameChanged() {
        onFrame()
    }
}
