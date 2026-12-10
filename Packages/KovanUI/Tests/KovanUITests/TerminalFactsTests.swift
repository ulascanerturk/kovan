import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// The foreground process and the alternate screen as facts of the runtime.
@Suite("Terminal facts in the runtime")
@MainActor
struct TerminalFactsTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests")

    private func open(_ fixture: StoreFixture) async throws -> SessionRuntime {
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        return try #require(fixture.model.sessions.sessions[id])
    }

    @Test("the alternate screen signal toggles the flag and leaves the status alone")
    func alternateScreen() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        let before = runtime.status
        #expect(!runtime.isAlternateScreenActive)

        fixture.engines.engines[0].emit(.alternateScreen(true))
        await fixture.settle()
        #expect(runtime.isAlternateScreenActive)
        #expect(runtime.status == before)

        fixture.engines.engines[0].emit(.alternateScreen(false))
        await fixture.settle()
        #expect(!runtime.isAlternateScreenActive)
    }

    @Test("the flag is cleared when the process ends inside a full-screen program")
    func alternateScreenClearedOnExit() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        fixture.engines.engines[0].emit(.alternateScreen(true))
        await fixture.settle()
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        #expect(!runtime.isAlternateScreenActive)
    }

    @Test("a foreground change from the host reaches the runtime, without arguments")
    func foregroundChange() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        let watcher = fixture.host.processes[0].watcher
        #expect(runtime.foregroundProcess == nil)

        watcher.setForeground(
            ProcessInfoSnapshot(pid: 77, parentPID: 4242, name: "vim", arguments: ["vim", "secret.txt"]))
        await fixture.settle()
        #expect(runtime.foregroundProcess?.name == "vim")
        #expect(runtime.foregroundProcess?.arguments == [])

        watcher.setForeground(nil)
        await fixture.settle()
        #expect(runtime.foregroundProcess == nil)
    }

    @Test("output and input are reported as activity, and visibility switches the mode")
    func activityAndMode() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        let watcher = fixture.host.processes[0].watcher
        #expect(watcher.modes == [.active])

        fixture.host.output(0, "% ")
        await fixture.settle()
        #expect(watcher.activityCount >= 1)
        let afterOutput = watcher.activityCount

        fixture.engines.engines[0].type("ls\r")
        await fixture.settle()
        #expect(watcher.activityCount > afterOutput)

        let group = fixture.model.workspace.createGroup(name: "other")
        _ = try await fixture.model.sessions.openShell(in: group, cwd: home)
        await fixture.settle()
        #expect(!runtime.isVisible)
        #expect(watcher.modes.last == .background)

        fixture.model.sessions.focus(runtime.id)
        await fixture.settle()
        #expect(watcher.modes.last == .active)
    }

    @Test("the watcher stops and the foreground clears when the process ends")
    func endsWithProcess() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        let watcher = fixture.host.processes[0].watcher
        watcher.setForeground(ProcessInfoSnapshot(pid: 77, parentPID: 4242, name: "sleep"))
        await fixture.settle()
        #expect(runtime.foregroundProcess?.name == "sleep")

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        #expect(watcher.isStopped)
        #expect(runtime.foregroundProcess == nil)
    }
}
