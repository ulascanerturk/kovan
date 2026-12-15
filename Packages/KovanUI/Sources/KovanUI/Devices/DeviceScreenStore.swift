import AppKit
import Foundation
import KovanCore
import Observation

/// The surface that shows the screen of one device tab and takes the user's input on it.
/// `DeviceSurface` is the real one (a video layer, ADR-0033); tests use a fake.
@MainActor
protocol DeviceDisplaying: AnyObject {
    /// The view to put in the pane.
    var view: NSView { get }
    /// Receives what the user did on the picture, in the device's pixels.
    var onInput: (@MainActor (DeviceInput) -> Void)? { get set }
    /// Called when the surface cannot show the pictures it gets any more and needs a new recording.
    var onStall: (@MainActor () -> Void)? { get set }
    /// Shows what the device's screen sent.
    func show(_ event: DeviceScreenEvent)
    /// Gives the picture the keyboard.
    func focus()
    /// Ends the surface; it is not used afterwards.
    func close()
}

/// A device Kovan started from a session: an Android emulator the session's shell runs (ADR-0033), or
/// an iOS simulator the shell booted without a window (ADR-0034).
struct RunningDevice: Equatable {
    /// What the device is.
    var kind: LaunchableDevice.Kind
    /// The Android virtual device's name, or the simulator's UDID.
    var identifier: String
    /// The name to show.
    var name: String
}

/// The device tab of one session (design §15.15, §15.16): the device that session started, and how its
/// screen stands.
@MainActor
@Observable
final class DeviceScreen: Identifiable {
    /// How the screen stands.
    enum Phase: Equatable {
        /// The emulator is starting, or its first picture has not arrived.
        case waiting
        /// Pictures arrive.
        case live
        /// The device does not answer.
        case ended
    }

    /// The session that runs the emulator; also the tab's identity.
    nonisolated let id: SessionID
    /// The device's name.
    let name: String
    /// What the device is.
    let kind: LaunchableDevice.Kind
    /// What the device is found by: the virtual device's name, or the simulator's UDID.
    let identifier: String
    /// How the screen stands.
    var phase = Phase.waiting
    /// What the pane says beside the picture, or why there is none (a simulator's, design §15.16).
    var notice: DeviceScreenNotice?
    /// The emulator's serial number, once it is online.
    var serial: String?
    /// The surface that shows the screen; made when it is first drawn or the first picture arrives.
    @ObservationIgnored var display: (any DeviceDisplaying)?
    /// Finds the emulator and reads its screen.
    @ObservationIgnored var connection: Task<Void, Never>?
    /// Where the user's inputs go, in order.
    @ObservationIgnored var inputs: AsyncStream<DeviceInput>.Continuation?

    init(id: SessionID, device: RunningDevice) {
        self.id = id
        name = device.name
        kind = device.kind
        identifier = device.identifier
    }
}

/// The device tabs of the window (design §15.15, ADR-0033): at most one per session, for the emulator the
/// session runs. Like browser tabs they are not sessions and live in memory only; a device tab can be the
/// tab in front or a pane beside others. Pictures are shown and forgotten — none is kept.
@MainActor
@Observable
public final class DeviceScreenStore {
    /// The open device tabs by their session.
    private(set) var screens: [SessionID: DeviceScreen] = [:]
    /// The device tab in front of the content area, if one is.
    private(set) var activeID: SessionID?
    /// The sessions that started a device from Kovan, with that device: a device tab that was closed can
    /// be shown again while its device runs.
    private(set) var devices: [SessionID: RunningDevice] = [:]
    /// Finds emulators and reads their screens; set by the app. Nil leaves every tab waiting, then ended.
    @ObservationIgnored public var service: (any DeviceScreenStreaming)?
    /// Finds booted simulators and reads their screens (ADR-0034); set by the app. Nil ends their tabs.
    @ObservationIgnored public var simulatorService: (any DeviceScreenStreaming)?
    /// Makes the surface of a tab; tests put a fake here.
    @ObservationIgnored var makeDisplay: @MainActor () -> any DeviceDisplaying = { DeviceSurface() }
    /// Called when a device tab came to the front.
    @ObservationIgnored var onActivate: (@MainActor (SessionID) -> Void)?
    /// Called after a device tab closed.
    @ObservationIgnored var onClosed: (@MainActor (SessionID) -> Void)?
    /// Called when the tab in front closed and nothing took its place: the terminal behind comes back.
    @ObservationIgnored var onFrontReleased: (@MainActor () -> Void)?
    /// Asked when the device tab in front closed: true when the pane beside it took the focus.
    @ObservationIgnored var focusSuccessor: (@MainActor (SessionID) -> Bool)?
    /// How often the emulator is looked for while it starts.
    @ObservationIgnored var serialInterval: Duration = .seconds(1)
    /// How many times it is looked for before the tab gives up: three minutes.
    @ObservationIgnored var serialAttempts = 180

    /// Creates an empty store.
    public init() {}

    /// The device tab in front.
    var activeScreen: DeviceScreen? { activeID.flatMap { screens[$0] } }

    // MARK: Tabs

    /// Remembers that a session runs the emulator of a virtual device.
    func register(_ session: SessionID, virtualDevice name: String) {
        register(session, device: RunningDevice(kind: .androidEmulator, identifier: name, name: name))
    }

    /// Remembers that a session started a device.
    func register(_ session: SessionID, device: RunningDevice) {
        devices[session] = device
    }

    /// Forgets the device a session started: it was shut down, so there is no tab to show again.
    func forget(_ session: SessionID) {
        devices[session] = nil
    }

    /// The session that started a simulator from Kovan, if one did and is still there.
    func session(ofSimulator identifier: String) -> SessionID? {
        devices.first { $0.value.kind == .iosSimulator && $0.value.identifier == identifier }?.key
    }

    /// Opens the device tab of a session that runs an emulator, without bringing it to the front, and
    /// starts looking for the emulator; a tab that is open is returned as it is.
    @discardableResult
    func open(for session: SessionID) -> DeviceScreen? {
        if let screen = screens[session] { return screen }
        guard let device = devices[session] else { return nil }
        let screen = DeviceScreen(id: session, device: device)
        screens[session] = screen
        connect(screen)
        return screen
    }

    /// Brings a session's device tab to the front.
    func activate(_ session: SessionID) {
        guard screens[session] != nil else { return }
        activeID = session
        onActivate?(session)
    }

    /// Sends the device tab in front to the background; another tab takes the content area.
    func deactivate() {
        activeID = nil
    }

    /// Closes a session's device tab. The emulator keeps running — it belongs to the session's shell —
    /// and the tab can be opened again.
    func close(_ session: SessionID) {
        guard let screen = screens[session] else { return }
        disconnect(screen)
        screen.display?.close()
        screen.display = nil
        screens[session] = nil
        defer { onClosed?(session) }
        guard activeID == session else { return }
        activeID = nil
        if focusSuccessor?(session) == true { return }
        onFrontReleased?()
    }

    /// Closes the tabs and forgets the emulators of sessions that are gone.
    func closeOrphans(isAlive: (SessionID) -> Bool) {
        for session in screens.keys where !isAlive(session) { close(session) }
        for session in devices.keys where !isAlive(session) { devices[session] = nil }
    }

    // MARK: Screen

    /// The surface of a tab; made on first use.
    func display(for screen: DeviceScreen) -> any DeviceDisplaying {
        if let display = screen.display { return display }
        let display = makeDisplay()
        let session = screen.id
        display.onInput = { [weak self] input in self?.send(input, to: session) }
        display.onStall = { [weak self] in self?.refresh(session) }
        screen.display = display
        return display
    }

    /// Sends an input to a session's device, after the ones sent before it.
    func send(_ input: DeviceInput, to session: SessionID) {
        screens[session]?.inputs?.yield(input)
    }

    /// Looks for the device again after it stopped answering.
    func retry(_ session: SessionID) {
        guard let screen = screens[session], screen.phase == .ended else { return }
        disconnect(screen)
        connect(screen)
    }

    /// Starts reading a live device's screen again: a new recording begins with a whole picture. The
    /// picture that is shown stays until it arrives.
    func refresh(_ session: SessionID) {
        guard let screen = screens[session], screen.phase == .live else { return }
        disconnect(screen)
        connect(screen, keepingPicture: true)
    }

    /// Gives a session's device picture the keyboard.
    func focus(_ session: SessionID) {
        screens[session]?.display?.focus()
    }

    // MARK: Connection

    /// What an event of the device's screen means for its tab: the first picture makes it live.
    private func note(_ event: DeviceScreenEvent, on screen: DeviceScreen) {
        switch event {
        case .frame, .surface: if screen.phase != .live { screen.phase = .live }
        case .ended: screen.phase = .ended
        case .notice(let notice): screen.notice = notice
        case .size, .parameters, .interrupted, .surfaceChanged: break
        }
    }

    private func disconnect(_ screen: DeviceScreen) {
        screen.connection?.cancel()
        screen.connection = nil
        screen.inputs?.finish()
        screen.inputs = nil
    }

    /// Waits for the session's emulator to come online, then shows its screen until the tab closes or the
    /// device stops answering.
    /// - Parameter keepingPicture: the tab stays "live" while it reconnects, for a refresh.
    private func connect(_ screen: DeviceScreen, keepingPicture: Bool = false) {
        if !keepingPicture { screen.phase = .waiting }
        screen.serial = nil
        screen.notice = nil
        let (inputs, continuation) = AsyncStream<DeviceInput>.makeStream()
        screen.inputs = continuation
        let name = screen.identifier
        let isSimulator = screen.kind == .iosSimulator
        let attempts = serialAttempts
        let interval = serialInterval
        screen.connection = Task { [weak self, weak screen] in
            guard let service = isSimulator ? self?.simulatorService : self?.service else {
                if isSimulator { screen?.notice = .helperUnavailable }
                screen?.phase = .ended
                return
            }
            var serial: String?
            for _ in 0..<attempts {
                serial = await service.serial(ofVirtualDevice: name)
                if serial != nil || Task.isCancelled { break }
                try? await Task.sleep(for: interval)
            }
            guard !Task.isCancelled else { return }
            guard let serial else {
                screen?.phase = .ended
                return
            }
            screen?.serial = serial
            // One reader of the inputs: they reach the device in the order the user made them.
            let sender = Task {
                for await input in inputs { await service.send(input, to: serial) }
            }
            defer { sender.cancel() }
            for await event in service.screen(of: serial) {
                guard !Task.isCancelled, let self, let screen else { return }
                self.note(event, on: screen)
                self.display(for: screen).show(event)
            }
            if !Task.isCancelled, let screen, screen.phase != .ended { screen.phase = .ended }
        }
    }
}
