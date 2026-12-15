import AppKit
import CoreMedia
import CoreVideo
import Foundation
import IOSurface
import KovanCore
import Testing

@testable import KovanUI

/// The experimental iOS simulator pane (ADR-0034, design §15.16): what is typed, which tab opens, what
/// the tab says, and how the simulator is shut down again.
@Suite("Simulator pane", .timeLimit(.minutes(1)))
@MainActor
struct SimulatorPaneTests {
    private static let udid = "22222222-2222-4222-8222-222222222222"
    private let simulator = LaunchableDevice(
        kind: .iosSimulator, identifier: SimulatorPaneTests.udid, name: "iPhone 17", detail: "iOS 27.3")
    private var booted: LaunchableDevice {
        var device = simulator
        device.isBooted = true
        return device
    }

    @MainActor
    private struct Setup {
        let fixture: StoreFixture
        let screens: FakeDeviceScreens
        let displays: DisplayBox
        var model: AppModel { fixture.model }
        var store: DeviceScreenStore { fixture.model.devices.screens }

        /// What was typed into the shell tab that was opened last.
        var typed: String? { fixture.host.processes.last.flatMap { String(bytes: $0.written, encoding: .utf8) } }
    }

    @MainActor
    private final class DisplayBox {
        var made: [FakeDeviceDisplay] = []
    }

    /// - Parameters:
    ///   - helper: whether the build has the helper process.
    ///   - on: whether the user turned the pane on.
    private func setup(_ devices: [LaunchableDevice], helper: Bool = true, on: Bool = true) async -> Setup {
        let fixture = StoreFixture()
        let lister = FakeDevices()
        lister.set(devices)
        fixture.model.devices.lister = lister
        fixture.model.devices.canEmbedSimulators = helper
        if on { fixture.model.toggleSimulatorPane() }
        let screens = FakeDeviceScreens()
        let displays = DisplayBox()
        let store = fixture.model.devices.screens
        store.simulatorService = screens
        store.serialInterval = .milliseconds(5)
        store.serialAttempts = 40
        store.makeDisplay = {
            let display = FakeDeviceDisplay()
            displays.made.append(display)
            return display
        }
        await fixture.model.refreshDevices().value
        return Setup(fixture: fixture, screens: screens, displays: displays)
    }

    private func surface(width: Int = 1206, height: Int = 2622) throws -> IOSurface {
        try #require(
            IOSurface(properties: [
                .width: width, .height: height, .bytesPerElement: 4, .pixelFormat: 0x4247_5241 as UInt32,
            ]))
    }

    // MARK: Starting

    @Test("off, or without the helper, a simulator opens in its own window as before")
    func off() async throws {
        for setup in [await setup([simulator], on: false), await setup([simulator], helper: false)] {
            #expect(!setup.model.embedsSimulators)
            let shell = try #require(await setup.model.startDevice(simulator.id))
            #expect(setup.typed == "xcrun simctl boot \(Self.udid) && open -a Simulator\n")
            #expect(setup.store.screens[shell] == nil && setup.store.devices[shell] == nil)
            #expect(setup.model.sessions.activeSessionID == shell)
        }
    }

    @Test("on, a simulator boots without a window and its device tab opens beside the tab in front")
    func start() async throws {
        let setup = await setup([simulator])
        #expect(setup.model.embedsSimulators)
        let group = setup.model.newGroup(named: "g")
        let agent = try await setup.model.sessions.openShell(in: group, cwd: URL(fileURLWithPath: "/tmp"))
        let shell = try #require(await setup.model.startDevice(simulator.id))

        #expect(setup.typed == "xcrun simctl boot \(Self.udid) && xcrun simctl bootstatus \(Self.udid)\n")
        let screen = try #require(setup.store.screens[shell])
        #expect(screen.name == "iPhone 17" && screen.kind == .iosSimulator && screen.identifier == Self.udid)
        #expect(screen.phase == .waiting)
        #expect(setup.model.sessions.activeSessionID == agent, "the shell stays behind")
        #expect(setup.model.isOnScreen(.device(shell)) && setup.model.isOnScreen(.session(agent)))
    }

    @Test("a simulator that runs already is only asked for its status")
    func alreadyBooted() async throws {
        let setup = await setup([booted])
        _ = try #require(await setup.model.startDevice(booted.id))
        #expect(setup.typed == "xcrun simctl bootstatus \(Self.udid)\n")
    }

    @Test("starting a simulator that has a tab shows that tab again instead of booting it twice")
    func startAgain() async throws {
        let setup = await setup([simulator])
        let shell = try #require(await setup.model.startDevice(simulator.id))
        setup.store.close(shell)
        #expect(setup.model.hiddenDevices.map(\.name) == ["iPhone 17"])
        let tabs = setup.fixture.host.processes.count

        #expect(await setup.model.startDevice(simulator.id) == shell)
        #expect(setup.fixture.host.processes.count == tabs)
        #expect(setup.store.screens[shell] != nil)
    }

    // MARK: Screen

    @Test("the tab waits until the simulator is booted, then shows its surface and is live")
    func connects() async throws {
        let setup = await setup([simulator])
        let shell = try #require(await setup.model.startDevice(simulator.id))
        let screen = try #require(setup.store.screens[shell])
        #expect(await eventually { setup.screens.lookups >= 3 })
        #expect(screen.phase == .waiting)

        setup.screens.bringOnline(Self.udid, as: Self.udid)
        #expect(await eventually { setup.screens.opened == [Self.udid] })
        let shared = DeviceScreenEvent.surface(DeviceSurfaceReference(object: try surface(), width: 1206, height: 2622))
        setup.screens.emit(.notice(.unverifiedXcode(version: "27.4")))
        setup.screens.emit(shared)
        #expect(await eventually { screen.phase == .live })
        #expect(screen.notice == .unverifiedXcode(version: "27.4"))
        setup.screens.emit(.surfaceChanged)
        #expect(await eventually { setup.displays.made.first?.shown.last == .surfaceChanged })
        #expect(setup.displays.made.first?.shown.contains(shared) == true)

        setup.store.send(.key(.home), to: shell)
        #expect(await eventually { setup.screens.inputs == ["\(Self.udid): input keyevent 3"] })
    }

    @Test("a pane that cannot work says why, and the Simulator app can be opened from it")
    func cannotWork() async throws {
        let setup = await setup([simulator])
        setup.screens.bringOnline(Self.udid, as: Self.udid)
        let shell = try #require(await setup.model.startDevice(simulator.id))
        let screen = try #require(setup.store.screens[shell])
        #expect(await eventually { setup.screens.opened == [Self.udid] })
        setup.screens.emit(.notice(.incompatible))
        setup.screens.emit(.ended)
        #expect(await eventually { screen.phase == .ended })
        #expect(screen.notice == .incompatible)

        setup.model.openSimulatorApp(for: shell)
        #expect(setup.typed?.hasSuffix("\nopen -a Simulator\n") == true)

        // Trying again forgets the reason until the helper gives one again.
        setup.store.retry(shell)
        #expect(screen.notice == nil && screen.phase == .waiting)
    }

    @Test("without a helper service the tab ends at once and says the helper is not there")
    func noService() async throws {
        let setup = await setup([simulator])
        setup.store.simulatorService = nil
        let shell = try #require(await setup.model.startDevice(simulator.id))
        let screen = try #require(setup.store.screens[shell])
        #expect(await eventually { screen.phase == .ended })
        #expect(screen.notice == .helperUnavailable)
    }

    // MARK: Shutting down

    @Test("shutting down types the command into the shell that booted the simulator and closes its tab")
    func shutDown() async throws {
        let setup = await setup([booted])
        let shell = try #require(await setup.model.startDevice(booted.id))
        let tabs = setup.fixture.host.processes.count

        #expect(await setup.model.shutDownDevice(booted.id) == shell)
        #expect(setup.fixture.host.processes.count == tabs, "no new tab")
        #expect(setup.typed?.hasSuffix("\nxcrun simctl shutdown \(Self.udid)\n") == true)
        #expect(setup.store.screens[shell] == nil && setup.store.devices[shell] == nil)
        #expect(setup.model.hiddenDevices.isEmpty)
    }

    @Test("a simulator Kovan did not start is shut down from a new shell tab; one that is not running is not")
    func shutDownElsewhere() async throws {
        let running = await setup([booted], on: false)
        let shell = try #require(await running.model.shutDownDevice(booted.id))
        #expect(running.typed == "xcrun simctl shutdown \(Self.udid)\n")
        #expect(running.model.sessions.activeSessionID == shell)

        let stopped = await setup([simulator])
        #expect(await stopped.model.shutDownDevice(simulator.id) == nil)
        #expect(stopped.fixture.host.processes.isEmpty)
    }

    // MARK: Palette and preference

    @Test("the palette offers to shut down running simulators only, and the switch only with the helper")
    func palette() async {
        let pixel = LaunchableDevice(kind: .androidEmulator, identifier: "Pixel_8", name: "Pixel_8", isBooted: true)
        let other = LaunchableDevice(
            kind: .iosSimulator, identifier: "33333333-3333-4333-8333-333333333333", name: "iPhone Air")
        let setup = await setup([booted, other, pixel])
        let items = CommandItemSource(app: setup.model).items()
        let shutDown = items.filter { $0.id.hasPrefix("command:shutDownDevice.") }
        #expect(shutDown.map(\.title) == [Strings.format("palette.command.shutDownSimulator", "iPhone 17")])
        #expect(shutDown.first?.action == .command(.shutDownDevice(booted.id)))
        #expect(items.contains { $0.action == .command(.toggleSimulatorPane) })
        #expect(
            items.first { $0.action == .command(.toggleSimulatorPane) }?.title
                == Strings.text("palette.command.simulatorPaneOff"))

        let bare = await self.setup([booted], helper: false, on: false)
        #expect(!CommandItemSource(app: bare.model).items().contains { $0.action == .command(.toggleSimulatorPane) })
    }

    @Test("the choice is kept in the window preferences; an older file means off")
    func preference() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-prefs-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = FileWindowPreferences(fileURL: file)
        store.save(WindowPreferences(inspectorWidth: 300))
        #expect(store.load()?.showsSimulatorPane == false)
        store.save(WindowPreferences(inspectorWidth: 300, showsSimulatorPane: true))
        #expect(store.load()?.showsSimulatorPane == true)
        try Data(#"{"inspectorWidth":320}"#.utf8).write(to: file)
        #expect(store.load()?.showsSimulatorPane == false)
    }

    // MARK: Surface

    @Test("the simulator's surface is handed to the video layer as it is: wrapped, not copied")
    func sample() throws {
        let shared = try surface(width: 64, height: 128)
        let reference = DeviceSurfaceReference(object: shared, width: 64, height: 128)
        let sample = try #require(DeviceSurface.sample(of: reference))
        let pixels = try #require(CMSampleBufferGetImageBuffer(sample))
        #expect(CVPixelBufferGetWidth(pixels) == 64 && CVPixelBufferGetHeight(pixels) == 128)
        let wrapped = try #require(CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue())
        #expect(IOSurfaceGetID(wrapped) == IOSurfaceGetID(unsafeBitCast(shared, to: IOSurfaceRef.self)))
        // Something that is not a surface gives nothing to show.
        #expect(DeviceSurface.sample(of: DeviceSurfaceReference(object: NSObject(), width: 1, height: 1)) == nil)
    }

    @Test("input on a simulator's picture is given in the surface's pixels")
    func geometry() throws {
        let display = DeviceSurface()
        let view = try #require(display.view as? DeviceSurfaceView)
        view.frame = NSRect(x: 0, y: 0, width: 100, height: 400)
        view.deviceSize = (1080, 2400)
        display.show(
            .surface(DeviceSurfaceReference(object: try surface(width: 200, height: 400), width: 200, height: 400)))
        #expect(view.inputSize.width == 200 && view.inputSize.height == 400)
        // The picture is 100 × 200 points in the middle of the view.
        let point = try #require(view.devicePoint(at: CGPoint(x: 50, y: 200)))
        #expect(point.x == 100 && point.y == 200)
        #expect(view.devicePoint(at: CGPoint(x: 50, y: 20)) == nil)
        display.show(.surfaceChanged)
        // A view that joins a window is handed the surface again (a still screen sends no frame notice).
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 400), styleMask: [.borderless], backing: .buffered,
            defer: true)
        window.contentView?.addSubview(view)
        #expect(view.window === window && view.videoLayer.sampleBufferRenderer.status != .failed)
        display.close()
        #expect(view.superview == nil)
    }
}
