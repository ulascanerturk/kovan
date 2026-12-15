import AppKit
import CoreMedia
import Foundation
import KovanCore
import Testing
import VideoToolbox
import os

@testable import KovanUI

/// `DeviceScreenStreaming` over memory: the emulators that are online, a screen whose events the test
/// sends, and the inputs that were sent.
final class FakeDeviceScreens: DeviceScreenStreaming {
    private struct State {
        var serials: [String: String] = [:]
        var lookups = 0
        var inputs: [String] = []
        var opened: [String] = []
        var continuations: [AsyncStream<DeviceScreenEvent>.Continuation] = []
        var terminated = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var lookups: Int { state.withLock { $0.lookups } }
    var inputs: [String] { state.withLock { $0.inputs } }
    var opened: [String] { state.withLock { $0.opened } }
    var terminated: Int { state.withLock { $0.terminated } }

    func bringOnline(_ name: String, as serial: String) { state.withLock { $0.serials[name] = serial } }

    /// Sends an event on the screen that was opened last.
    func emit(_ event: DeviceScreenEvent) { state.withLock { $0.continuations.last }?.yield(event) }

    /// Ends the screen that was opened last.
    func finish() { state.withLock { $0.continuations.last }?.finish() }

    func serial(ofVirtualDevice name: String) async -> String? {
        state.withLock { state in
            state.lookups += 1
            return state.serials[name]
        }
    }

    func screen(of serial: String) -> AsyncStream<DeviceScreenEvent> {
        AsyncStream { continuation in
            continuation.onTermination = { [state] _ in state.withLock { $0.terminated += 1 } }
            state.withLock { state in
                state.opened.append(serial)
                state.continuations.append(continuation)
            }
        }
    }

    func send(_ input: DeviceInput, to serial: String) async {
        state.withLock { $0.inputs.append("\(serial): \(input.shellCommand ?? "-")") }
    }
}

/// A device surface that records what it was shown.
@MainActor
final class FakeDeviceDisplay: DeviceDisplaying {
    let view = NSView()
    var onInput: (@MainActor (DeviceInput) -> Void)?
    private(set) var shown: [DeviceScreenEvent] = []
    private(set) var isClosed = false

    func show(_ event: DeviceScreenEvent) { shown.append(event) }
    func focus() {}
    func close() { isClosed = true }
}

@Suite("Device tabs", .timeLimit(.minutes(1)))
@MainActor
struct DeviceScreenStoreTests {
    private static let emulator = "/Users/ada/Library/Android/sdk/emulator/emulator"
    private let pixel = LaunchableDevice(
        kind: .androidEmulator, identifier: "Pixel_8", name: "Pixel_8", launcher: DeviceScreenStoreTests.emulator)

    @MainActor
    private struct Setup {
        let fixture: StoreFixture
        let screens: FakeDeviceScreens
        let displays: DisplayBox
        var model: AppModel { fixture.model }
        var store: DeviceScreenStore { fixture.model.devices.screens }
    }

    @MainActor
    private final class DisplayBox {
        var made: [FakeDeviceDisplay] = []
    }

    private func setup() async -> Setup {
        let fixture = StoreFixture()
        let lister = FakeDevices()
        lister.set([pixel])
        fixture.model.devices.lister = lister
        let screens = FakeDeviceScreens()
        let displays = DisplayBox()
        let store = fixture.model.devices.screens
        store.service = screens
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

    @Test("starting an emulator opens its device tab beside the tab the user was in, and keeps that tab in front")
    func start() async throws {
        let setup = await setup()
        let group = setup.model.newGroup(named: "g")
        let agent = try await setup.model.sessions.openShell(in: group, cwd: URL(fileURLWithPath: "/tmp"))
        let shell = try #require(await setup.model.startDevice(pixel.id))

        #expect(
            String(bytes: try #require(setup.fixture.host.processes.last).written, encoding: .utf8)
                == "\(Self.emulator) -avd Pixel_8 -no-window\n")
        let screen = try #require(setup.store.screens[shell])
        #expect(screen.name == "Pixel_8" && screen.phase == .waiting)
        #expect(setup.model.sessions.activeSessionID == agent, "the emulator's log stays behind")
        #expect(setup.model.tabs(in: group).contains(.device(shell)))
        #expect(setup.model.isOnScreen(.device(shell)), "in a pane beside the agent's terminal")
        #expect(setup.model.isOnScreen(.session(agent)))
        #expect(setup.model.groupID(of: .device(shell)) == group)
    }

    @Test("the tab waits for the emulator, then shows its pictures and says it is live")
    func connects() async throws {
        let setup = await setup()
        let shell = try #require(await setup.model.startDevice(pixel.id))
        let screen = try #require(setup.store.screens[shell])
        #expect(await eventually { setup.screens.lookups >= 3 })
        #expect(screen.phase == .waiting && screen.serial == nil)

        setup.screens.bringOnline("Pixel_8", as: "emulator-5554")
        #expect(await eventually { setup.screens.opened == ["emulator-5554"] })
        #expect(screen.serial == "emulator-5554")
        let parameters = DeviceScreenEvent.parameters(sps: Data([0x67]), pps: Data([0x68]))
        setup.screens.emit(parameters)
        #expect(await eventually { setup.displays.made.first?.shown == [parameters] })
        #expect(screen.phase == .waiting, "parameters are not a picture yet")
        setup.screens.emit(.frame(Data([0x65]), isKeyframe: true))
        #expect(await eventually { screen.phase == .live })
        setup.screens.emit(.interrupted)
        #expect(await eventually { setup.displays.made.first?.shown.count == 3 })
        #expect(screen.phase == .live, "a recording that restarts keeps the picture")
    }

    @Test("what the user does on the picture reaches the device in order")
    func input() async throws {
        let setup = await setup()
        setup.screens.bringOnline("Pixel_8", as: "emulator-5554")
        let shell = try #require(await setup.model.startDevice(pixel.id))
        #expect(await eventually { setup.screens.opened.count == 1 })
        let screen = try #require(setup.store.screens[shell])
        let display = try #require(setup.store.display(for: screen) as? FakeDeviceDisplay)

        display.onInput?(.tap(x: 10, y: 20))
        display.onInput?(.text("ab"))
        setup.store.send(.key(.home), to: shell)
        #expect(await eventually { setup.screens.inputs.count == 3 })
        #expect(
            setup.screens.inputs == [
                "emulator-5554: input tap 10 20", "emulator-5554: input text 'ab'",
                "emulator-5554: input keyevent 3",
            ])
    }

    @Test("closing the tab stops reading the screen; the palette offers to show the device again")
    func closeAndShowAgain() async throws {
        let setup = await setup()
        setup.screens.bringOnline("Pixel_8", as: "emulator-5554")
        let shell = try #require(await setup.model.startDevice(pixel.id))
        #expect(await eventually { setup.screens.opened.count == 1 })
        setup.screens.emit(.frame(Data([0x65]), isKeyframe: true))
        #expect(await eventually { setup.displays.made.count == 1 })
        #expect(setup.model.hiddenDevices.isEmpty)

        setup.store.close(shell)
        #expect(setup.store.screens[shell] == nil)
        #expect(setup.displays.made[0].isClosed)
        #expect(await eventually { setup.screens.terminated == 1 })
        #expect(setup.model.sessions.sessions[shell] != nil, "the emulator's shell stays")
        #expect(setup.model.hiddenDevices.map(\.name) == ["Pixel_8"])
        let items = CommandItemSource(app: setup.model).items()
        #expect(items.contains { $0.action == .command(.showDevice(shell)) })

        setup.model.showDevice(of: shell)
        #expect(setup.store.screens[shell] != nil)
        #expect(await eventually { setup.screens.opened.count == 2 })
        #expect(setup.model.hiddenDevices.isEmpty)
    }

    @Test("closing the emulator's shell tab closes its device tab and forgets the emulator")
    func closesWithItsSession() async throws {
        let setup = await setup()
        let shell = try #require(await setup.model.startDevice(pixel.id))
        #expect(setup.store.screens[shell] != nil)
        await setup.model.sessions.close(shell)
        #expect(await eventually { setup.store.screens[shell] == nil })
        #expect(setup.store.emulators[shell] == nil)
        #expect(setup.model.hiddenDevices.isEmpty)
    }

    @Test("a device that stops answering says so and can be tried again; one that never comes is given up")
    func endedAndRetry() async throws {
        let setup = await setup()
        setup.screens.bringOnline("Pixel_8", as: "emulator-5554")
        let shell = try #require(await setup.model.startDevice(pixel.id))
        let screen = try #require(setup.store.screens[shell])
        #expect(await eventually { setup.screens.opened.count == 1 })
        setup.screens.emit(.ended)
        setup.screens.finish()
        #expect(await eventually { screen.phase == .ended })
        setup.store.retry(shell)
        #expect(screen.phase == .waiting)
        #expect(await eventually { setup.screens.opened.count == 2 })

        // An emulator that never comes online.
        let other = await self.setup()
        other.store.serialAttempts = 3
        let silent = try #require(await other.model.startDevice(pixel.id))
        let waiting = try #require(other.store.screens[silent])
        #expect(await eventually { waiting.phase == .ended })
        #expect(other.screens.opened.isEmpty)
    }

    @Test("a device tab is not stored and gives the side assistant nothing")
    func memoryOnly() async throws {
        let setup = await setup()
        let shell = try #require(await setup.model.startDevice(pixel.id))
        #expect(TabRef.device(shell).stored == nil)
        setup.model.focus(.device(shell))
        #expect(setup.model.frontTab == .device(shell))
        #expect(setup.model.assistantContextSource == nil)
    }
}

/// The real surface: sample buffers from a real recording, the mouse and the keyboard.
@Suite("Device surface", .timeLimit(.minutes(1)))
@MainActor
struct DeviceSurfaceTests {
    /// SPS, PPS and one keyframe of an emulator's screen, recorded at 360×800 by `adb screenrecord`.
    private func recording() throws -> [Data] {
        let url = try #require(
            Bundle.module.url(forResource: "device-screen", withExtension: "h264", subdirectory: "Fixtures"))
        var parser = H264AnnexBParser()
        return parser.append(try Data(contentsOf: url)) + parser.finish()
    }

    @Test("the pictures the surface makes of a real recording are ones the system's decoder takes")
    func decodable() throws {
        let units = try recording()
        #expect(
            units.map(H264AnnexBParser.kind) == [.sequenceParameters, .pictureParameters, .slice(isKeyframe: true)])
        let format = try #require(DeviceSurface.format(sps: units[0], pps: units[1]))
        let size = CMVideoFormatDescriptionGetDimensions(format)
        #expect(size.width == 360 && size.height == 800)
        let sample = try #require(DeviceSurface.sample(units[2], isKeyframe: true, format: format))
        #expect(CMSampleBufferGetTotalSampleSize(sample) == units[2].count + 4)

        var session: VTDecompressionSession?
        VTDecompressionSessionCreate(
            allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: nil,
            outputCallback: nil, decompressionSessionOut: &session)
        let decoder = try #require(session)
        let decoded = OSAllocatedUnfairLock(initialState: (width: 0, height: 0))
        // The handler's arguments: the status first, the decoded picture third.
        VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
            guard $0 == noErr, let image = $2 else { return }
            let size = (CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))
            decoded.withLock { $0 = size }
            _ = ($1, $3, $4)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(decoder)
        let picture = decoded.withLock { $0 }
        #expect(picture.width == 360 && picture.height == 800)
        #expect(DeviceSurface.format(sps: Data(), pps: Data()) == nil)
    }

    /// A surface in a window that is never shown, 180×400 points: half the recording's size.
    private func surfaceInWindow() throws -> (DeviceSurface, DeviceSurfaceView, NSWindow) {
        let surface = DeviceSurface()
        let view = try #require(surface.view as? DeviceSurfaceView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 400), styleMask: .borderless, backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        let units = try recording()
        surface.show(.parameters(sps: units[0], pps: units[1]))
        surface.show(.frame(units[2], isKeyframe: true))
        return (surface, view, window)
    }

    private func mouse(_ type: NSEvent.EventType, x: CGFloat, yFromTop: CGFloat, in window: NSWindow) throws -> NSEvent
    {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 400 - yFromTop), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    @Test("a click is a tap at the device's pixel; a drag is a swipe; beside the picture nothing is sent")
    func mouse() throws {
        let (surface, view, window) = try surfaceInWindow()
        #expect(view.videoSize.width == 360 && view.videoSize.height == 800)
        #expect(view.videoLayer.sampleBufferRenderer.status != .failed, "the video layer took the keyframe")
        var inputs: [DeviceInput] = []
        surface.onInput = { inputs.append($0) }

        view.mouseDown(with: try mouse(.leftMouseDown, x: 90, yFromTop: 200, in: window))
        view.mouseUp(with: try mouse(.leftMouseUp, x: 92, yFromTop: 201, in: window))
        #expect(inputs == [.tap(x: 180, y: 400)])

        view.mouseDown(with: try mouse(.leftMouseDown, x: 90, yFromTop: 300, in: window))
        view.mouseUp(with: try mouse(.leftMouseUp, x: 90, yFromTop: 100, in: window))
        guard case .swipe(let fromX, let fromY, let toX, let toY, _) = try #require(inputs.last) else {
            Issue.record("a drag is a swipe")
            return
        }
        #expect(fromX == 180 && fromY == 600 && toX == 180 && toY == 200)
        #expect(inputs.count == 2)
        surface.close()
        window.close()
    }

    @Test("typed characters are gathered into one text; keys that are not text are the device's keys")
    func keyboard() throws {
        let (surface, view, window) = try surfaceInWindow()
        var inputs: [DeviceInput] = []
        surface.onInput = { inputs.append($0) }
        func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
        view.keyDown(with: try key("a", code: 0))
        view.keyDown(with: try key("b", code: 11))
        #expect(inputs.isEmpty, "typing is gathered for a moment")
        view.keyDown(with: try key("\r", code: 36))
        #expect(inputs == [.text("ab"), .key(.enter)], "text typed before a key goes first")
        view.keyDown(with: try key("c", code: 8))
        view.flushTyped()
        #expect(inputs.last == .text("c"))
        #expect(DeviceSurfaceView.key(forKeyCode: 53) == .back && DeviceSurfaceView.key(forKeyCode: 51) == .delete)
        #expect(DeviceSurfaceView.key(forKeyCode: 126) == .up && DeviceSurfaceView.key(forKeyCode: 0) == nil)
        surface.close()
        window.close()
    }
}
