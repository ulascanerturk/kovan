import Foundation
import KovanCore
import Testing
import os

@testable import KovanUI

/// `DeviceListing` over memory: what a listing finds, and how often it was asked.
final class FakeDevices: DeviceListing {
    private let state = OSAllocatedUnfairLock(initialState: (devices: [LaunchableDevice](), asked: 0))

    var asked: Int { state.withLock { $0.asked } }

    func set(_ devices: [LaunchableDevice]) { state.withLock { $0.devices = devices } }

    func devices() async -> [LaunchableDevice] {
        state.withLock { state in
            state.asked += 1
            return state.devices
        }
    }
}

@Suite("Devices and device tools", .timeLimit(.minutes(1)))
@MainActor
struct DeviceTests {
    private static let udid = "22222222-2222-4222-8222-222222222222"
    private static let emulator = "/Users/ada/Library/Android/sdk/emulator/emulator"
    private let simulator = LaunchableDevice(
        kind: .iosSimulator, identifier: DeviceTests.udid, name: "iPhone 16 Pro", detail: "iOS 18.2")
    private let pixel = LaunchableDevice(
        kind: .androidEmulator, identifier: "Pixel_8", name: "Pixel_8", launcher: DeviceTests.emulator)

    private func fixture(_ devices: [LaunchableDevice]) async -> (StoreFixture, FakeDevices) {
        let fixture = StoreFixture()
        let lister = FakeDevices()
        lister.set(devices)
        fixture.model.devices.lister = lister
        await fixture.model.refreshDevices().value
        return (fixture, lister)
    }

    // MARK: Palette

    @Test("every listed device is a palette command; without a lister there is none")
    func paletteItems() async {
        let (fixture, _) = await fixture([simulator, pixel])
        let items = CommandItemSource(app: fixture.model).items().filter { $0.id.hasPrefix("command:device.") }
        #expect(
            items.map(\.title) == [
                Strings.format("palette.command.openSimulator", "iPhone 16 Pro"),
                Strings.format("palette.command.startEmulator", "Pixel_8"),
            ])
        #expect(items.map(\.subtitle) == ["iOS 18.2", nil])
        #expect(items.first?.action == .command(.startDevice(simulator.id)))

        let bare = StoreFixture()
        await bare.model.refreshDevices().value
        #expect(!CommandItemSource(app: bare.model).items().contains { $0.id.hasPrefix("command:device.") })
    }

    @Test("opening the palette lists the devices again, and its items follow a changed listing")
    func paletteRefresh() async {
        let (fixture, lister) = await fixture([pixel])
        let palette = PaletteModel(app: fixture.model)
        let asked = lister.asked
        lister.set([pixel, simulator])
        palette.present()
        #expect(await eventually { fixture.model.devices.devices.count == 2 })
        #expect(lister.asked == asked + 1)
        await fixture.settle()
        palette.setQuery("iPhone 16")
        let rows = palette.sections.flatMap(\.rows)
        #expect(rows.contains { $0.item.action == .command(.startDevice(simulator.id)) })
    }

    // MARK: Starting

    @Test("starting a device types its commands into a new shell tab of the active group")
    func start() async throws {
        let (fixture, _) = await fixture([simulator, pixel])
        let group = fixture.model.newGroup(named: "g")
        let directory = URL(fileURLWithPath: "/kovan-device-tests/proje")
        _ = try await fixture.model.sessions.openShell(in: group, cwd: directory)

        let shell = try #require(await fixture.model.startDevice(simulator.id))
        let runtime = try #require(fixture.model.sessions.sessions[shell])
        #expect(runtime.meta.groupID == group && runtime.meta.workingDirectory == directory)
        #expect(
            String(bytes: try #require(fixture.host.processes.last).written, encoding: .utf8)
                == "xcrun simctl boot \(Self.udid) && open -a Simulator\n")

        _ = try #require(await fixture.model.startDevice(pixel.id))
        #expect(
            String(bytes: try #require(fixture.host.processes.last).written, encoding: .utf8)
                == "\(Self.emulator) -avd Pixel_8 -no-window\n")
        #expect(fixture.model.sessions.sessions.count == 3, "one tab per device, beside the one that was there")
    }

    @Test("a device that is not listed any more is not started; without a group one is made")
    func startEdges() async throws {
        let (fixture, _) = await fixture([pixel])
        #expect(await fixture.model.startDevice(simulator.id) == nil)
        #expect(fixture.model.sessions.sessions.isEmpty)
        let shell = try #require(await fixture.model.startDevice(pixel.id))
        #expect(fixture.model.workspace.groups.count == 1)
        #expect(fixture.model.sessions.sessions[shell] != nil)
    }

    // MARK: Profile form

    @Test("device tools are off for a new profile, saved when ticked and loaded when the profile is edited")
    func formDeviceTools() throws {
        let fixture = StoreFixture()
        let services = FakeProfileServices()
        let form = ProfileFormModel(app: fixture.model, services: services)
        #expect(form.deviceTools.isEmpty)
        form.setName("Work")
        form.deviceTools = [.mobile]
        form.submit()
        form.approveAndInstall()
        let created = try #require(fixture.model.accounts.accounts.first)
        #expect(created.deviceTools == [.mobile])
        #expect(created.launchServers.map(\.name) == ["kovan", "mobile-mcp"])

        let edit = ProfileFormModel(app: fixture.model, services: services, editing: created)
        #expect(edit.deviceTools == [.mobile])
        edit.deviceTools = [.mobileBuild]
        edit.submit()
        #expect(fixture.model.accounts.account(created.id)?.deviceTools == [.mobileBuild])
        #expect(DeviceTool.allCases.allSatisfy { Strings.text($0.titleKey) != $0.titleKey }, "every tool has a name")
    }
}
