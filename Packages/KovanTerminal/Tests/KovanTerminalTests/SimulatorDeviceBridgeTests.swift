import Foundation
import IOSurface
import KovanCore
import KovanSimulatorWire
import Testing
import os

@testable import KovanTerminal

/// The helper process in memory: records what it was asked and answers "attach" as the test says.
///
/// `@unchecked Sendable`: everything that changes is behind the lock.
final class FakeSimulatorHelper: NSObject, SimulatorBridgeService, @unchecked Sendable {
    struct State {
        var calls: [String] = []
        var status = SimulatorBridgeStatus.attached
        var version = "27.3"
        var surface: IOSurface?
        var closed = 0
        var client: (any SimulatorBridgeClient)?
        var onClosed: (@Sendable () -> Void)?
    }

    let state = OSAllocatedUnfairLock(uncheckedState: State())

    var calls: [String] { state.withLock { $0.calls } }
    var closed: Int { state.withLock { $0.closed } }

    static func surface(width: Int, height: Int) -> IOSurface {
        IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: 4, .pixelFormat: 0x4247_5241 as UInt32,
        ])!
    }

    func attach(udid: String, developerDirectory: String, reply: @escaping @Sendable (IOSurface?, Int, String) -> Void)
    {
        let (surface, status, version) = state.withLock { state in
            state.calls.append("attach \(udid) \(developerDirectory)")
            return (state.surface, state.status, state.version)
        }
        reply(surface, status.rawValue, version)
    }

    private static func text(_ value: Double) -> String { String(format: "%.3f", value) }

    func touch(phase: Int, x: Double, y: Double) {
        state.withLock { $0.calls.append("touch \(phase) \(Self.text(x)) \(Self.text(y))") }
    }

    func swipe(fromX: Double, fromY: Double, toX: Double, toY: Double, milliseconds: Int) {
        let line =
            "swipe \(Self.text(fromX)) \(Self.text(fromY)) \(Self.text(toX)) \(Self.text(toY)) \(milliseconds)"
        state.withLock { $0.calls.append(line) }
    }

    func press(button: Int) {
        state.withLock { $0.calls.append("press \(button)") }
    }

    func key(usage: Int, shift: Bool) {
        state.withLock { $0.calls.append("key \(String(usage, radix: 16))\(shift ? " shift" : "")") }
    }

    /// What the helper would send Kovan.
    func sendFrame() { state.withLockUnchecked { $0.client }?.frameChanged() }
    func sendSurface(_ surface: IOSurface?) { state.withLockUnchecked { $0.client }?.surfaceChanged(surface) }
    /// The helper process ends.
    func end() { state.withLock { $0.onClosed }?() }
}

@Suite("Simulator device bridge", .timeLimit(.minutes(1)))
struct SimulatorDeviceBridgeTests {
    private static let udid = "22222222-2222-4222-8222-222222222222"
    private static let developer = "/Applications/Xcode.app/Contents/Developer"

    private func bridge(
        _ helper: FakeSimulatorHelper, present: Bool = true, developer: String? = SimulatorDeviceBridgeTests.developer,
        booted: Set<String> = [SimulatorDeviceBridgeTests.udid], connects: Bool = true
    ) -> SimulatorDeviceBridge {
        SimulatorDeviceBridge(
            isHelperPresent: { present }, developerDirectory: { developer }, bootedSimulators: { booted },
            connect: { client, onClosed in
                guard connects else { return nil }
                helper.state.withLockUnchecked {
                    $0.client = client
                    $0.onClosed = onClosed
                }
                return SimulatorHelperLink(service: helper, close: { helper.state.withLock { $0.closed += 1 } })
            })
    }

    /// The first `count` events of a screen.
    private func events(_ stream: AsyncStream<DeviceScreenEvent>, _ count: Int) async -> [DeviceScreenEvent] {
        var seen: [DeviceScreenEvent] = []
        for await event in stream {
            seen.append(event)
            if seen.count == count { break }
        }
        return seen
    }

    // MARK: Attaching

    @Test("a booted simulator is found by its identifier; one that is not booted is not")
    func serial() async {
        let bridge = bridge(FakeSimulatorHelper())
        #expect(await bridge.serial(ofVirtualDevice: Self.udid) == Self.udid)
        #expect(await bridge.serial(ofVirtualDevice: "33333333-3333-4333-8333-333333333333") == nil)
    }

    @Test("attaching gives the helper the identifier and the Xcode, and the pane the surface with its size")
    func attach() async throws {
        let helper = FakeSimulatorHelper()
        let surface = FakeSimulatorHelper.surface(width: 1206, height: 2622)
        helper.state.withLock { $0.surface = surface }
        let bridge = bridge(helper)
        #expect(bridge.isAvailable)

        let seen = await events(bridge.screen(of: Self.udid), 1)
        #expect(helper.calls == ["attach \(Self.udid) \(Self.developer)"])
        guard case .surface(let reference) = try #require(seen.first) else {
            Issue.record("expected the surface, got \(seen)")
            return
        }
        #expect(reference.object === surface)
        #expect(reference.width == 1206)
        #expect(reference.height == 2622)
    }

    @Test("an Xcode the helper was not verified with is said before the surface; the pane still works")
    func unverified() async {
        let helper = FakeSimulatorHelper()
        helper.state.withLock {
            $0.surface = FakeSimulatorHelper.surface(width: 100, height: 200)
            $0.status = .unverifiedXcode
            $0.version = "27.4"
        }
        let seen = await events(bridge(helper).screen(of: Self.udid), 2)
        #expect(seen.first == .notice(.unverifiedXcode(version: "27.4")))
        if case .surface = seen.last {} else { Issue.record("expected the surface after the notice, got \(seen)") }
    }

    @Test("frames and a replaced surface reach the pane as they come")
    func frames() async throws {
        let helper = FakeSimulatorHelper()
        helper.state.withLock { $0.surface = FakeSimulatorHelper.surface(width: 100, height: 200) }
        let stream = bridge(helper).screen(of: Self.udid)
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()

        helper.sendFrame()
        #expect(await iterator.next() == .surfaceChanged)
        let larger = FakeSimulatorHelper.surface(width: 300, height: 400)
        helper.sendSurface(larger)
        guard case .surface(let reference) = try #require(await iterator.next()) else {
            Issue.record("expected the new surface")
            return
        }
        #expect(reference.object === larger)
        #expect(reference.width == 300)
        // A simulator that has no surface for a moment says nothing.
        helper.sendSurface(nil)
        helper.sendFrame()
        #expect(await iterator.next() == .surfaceChanged)
    }

    @Test(
        "what cannot work ends the screen and says why",
        arguments: [
            (SimulatorBridgeStatus.frameworksMissing, DeviceScreenNotice.xcodeMissing),
            (SimulatorBridgeStatus.incompatible, DeviceScreenNotice.incompatible),
        ])
    func refused(status: SimulatorBridgeStatus, notice: DeviceScreenNotice) async {
        let helper = FakeSimulatorHelper()
        helper.state.withLock { $0.status = status }
        let seen = await events(bridge(helper).screen(of: Self.udid), 5)
        #expect(seen == [.notice(notice), .ended])
    }

    @Test("a simulator that is not there, or gives no surface, ends the screen without a notice")
    func noDevice() async {
        for status in [SimulatorBridgeStatus.deviceNotFound, .noSurface] {
            let helper = FakeSimulatorHelper()
            helper.state.withLock { $0.status = status }
            #expect(await events(bridge(helper).screen(of: Self.udid), 5) == [.ended])
        }
        // "Attached" without a surface is the same.
        #expect(await events(bridge(FakeSimulatorHelper()).screen(of: Self.udid), 5) == [.ended])
    }

    @Test("without the helper, without an Xcode, or without a connection the pane is told and nothing is asked")
    func unavailable() async {
        let helper = FakeSimulatorHelper()
        let missing = bridge(helper, present: false)
        #expect(!missing.isAvailable)
        #expect(await events(missing.screen(of: Self.udid), 5) == [.notice(.helperUnavailable), .ended])
        #expect(
            await events(bridge(helper, developer: nil).screen(of: Self.udid), 5) == [.notice(.xcodeMissing), .ended])
        #expect(
            await events(bridge(helper, connects: false).screen(of: Self.udid), 5)
                == [.notice(.helperUnavailable), .ended])
        #expect(helper.calls.isEmpty)
    }

    @Test("a helper that ends while the pane is open ends the screen and says so")
    func helperEnds() async {
        let helper = FakeSimulatorHelper()
        helper.state.withLock { $0.surface = FakeSimulatorHelper.surface(width: 100, height: 200) }
        let stream = bridge(helper).screen(of: Self.udid)
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()
        helper.end()
        #expect(await iterator.next() == .notice(.helperUnavailable))
        #expect(await iterator.next() == .ended)
        #expect(await iterator.next() == nil)
    }

    @Test("a pane that stops reading closes its connection and takes no more input")
    func closes() async {
        let helper = FakeSimulatorHelper()
        helper.state.withLock { $0.surface = FakeSimulatorHelper.surface(width: 100, height: 200) }
        let bridge = bridge(helper)
        let reading = Task {
            for await _ in bridge.screen(of: Self.udid) {}
        }
        for _ in 0..<200 where helper.calls.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        await bridge.send(.key(.home), to: Self.udid)
        reading.cancel()
        _ = await reading.value
        for _ in 0..<200 where helper.closed == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(helper.closed == 1)
        await bridge.send(.key(.home), to: Self.udid)
        #expect(helper.calls.filter { $0 == "press 0" }.count == 1)
    }

    // MARK: Input

    @Test("input is given to the helper as fractions of the screen, keys and buttons")
    func input() async {
        let helper = FakeSimulatorHelper()
        helper.state.withLock { $0.surface = FakeSimulatorHelper.surface(width: 100, height: 200) }
        let bridge = bridge(helper)
        // Nothing is attached yet: input goes nowhere.
        await bridge.send(.tap(x: 1, y: 1), to: Self.udid)
        let stream = bridge.screen(of: Self.udid)
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()

        await bridge.send(.touch(.down, x: 0, y: 0), to: Self.udid)
        await bridge.send(.touch(.move, x: 50, y: 100), to: Self.udid)
        await bridge.send(.touch(.up, x: 99, y: 199), to: Self.udid)
        await bridge.send(.touch(.cancel, x: 0, y: 0), to: Self.udid)
        await bridge.send(.tap(x: 50, y: 100), to: Self.udid)
        await bridge.send(.swipe(fromX: 50, fromY: 100, toX: 50, toY: 500, milliseconds: 5), to: Self.udid)
        await bridge.send(.text("Hi ş1"), to: Self.udid)
        await bridge.send(.key(.home), to: Self.udid)
        await bridge.send(.key(.enter), to: Self.udid)
        await bridge.send(.key(.recents), to: Self.udid)
        await bridge.send(.key(.home), to: "another")

        #expect(
            helper.calls.dropFirst() == [
                "touch 0 0.005 0.003", "touch 1 0.505 0.502", "touch 2 0.995 0.998", "touch 2 0.005 0.003",
                "touch 0 0.505 0.502", "touch 2 0.505 0.502",
                "swipe 0.505 0.502 0.505 1.000 50",
                "key b shift", "key c", "key 2c", "key 1e",
                "press 0", "key 28",
            ])
    }

    // MARK: Tools

    @Test("only an Xcode's developer directory is passed on")
    func developerDirectory() {
        func parse(_ text: String) -> String? { SimulatorDeviceBridge.developerDirectory(fromOutput: Data(text.utf8)) }
        #expect(parse("/Applications/Xcode.app/Contents/Developer\n") == "/Applications/Xcode.app/Contents/Developer")
        #expect(parse("/Library/Developer/CommandLineTools\n") == nil)
        #expect(parse("Xcode.app/Contents/Developer") == nil)
        #expect(parse("") == nil)
    }

    @Test("the booted simulators are read from the listing, whatever their runtime")
    func booted() {
        let json = """
            {"devices": {
              "com.apple.CoreSimulator.SimRuntime.iOS-27-3": [
                {"name": "iPhone 17", "udid": "A", "state": "Booted", "isAvailable": true},
                {"name": "iPhone Air", "udid": "B", "state": "Shutdown", "isAvailable": true}],
              "com.apple.CoreSimulator.SimRuntime.watchOS-13-0": [
                {"name": "Watch", "udid": "C", "state": "Booted", "isAvailable": true}]}}
            """
        #expect(SimulatorDeviceBridge.bootedSimulators(fromJSON: Data(json.utf8)) == ["A", "C"])
        #expect(SimulatorDeviceBridge.bootedSimulators(fromJSON: Data("nonsense".utf8)).isEmpty)
    }
}
