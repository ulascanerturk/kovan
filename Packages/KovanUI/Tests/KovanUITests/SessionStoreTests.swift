import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

@Suite("SessionStore")
@MainActor
struct SessionStoreTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests")

    @Test("opening a shell creates a focused session named after the shell and starts its process")
    func openShell() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)

        let session = try #require(fixture.model.sessions.sessions[id])
        #expect(session.meta.title == "zsh")
        #expect(session.meta.agent == .none)
        #expect(session.meta.purpose == .shell)
        #expect(session.status == .starting)
        #expect(fixture.model.sessions.activeSessionID == id)
        #expect(session.isVisible)
        #expect(fixture.host.specs.map(\.workingDirectory) == [home])
        #expect((session.surface as? FakeSurface)?.appearance == TerminalTheme.dark)
    }

    @Test("process output is fed to the engine and the first output makes a plain shell idle")
    func outputAndIdle() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)

        fixture.host.output(0, "% ")
        await fixture.settle()

        #expect(fixture.engines.engines[0].fedText == "% ")
        #expect(fixture.model.sessions.sessions[id]?.status == .idle)
    }

    @Test("keys from the engine reach the process, and grid size changes resize it")
    func inputAndResize() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        try await fixture.model.sessions.openShell(in: group, cwd: home)
        let engine = fixture.engines.engines[0]

        engine.type("ls\r")
        engine.emit(TerminalSize(cols: 120, rows: 40))
        await fixture.settle()

        #expect(fixture.host.processes[0].written == Array("ls\r".utf8))
        #expect(fixture.host.processes[0].sizes == [TerminalSize(cols: 120, rows: 40)])
    }

    @Test("the terminal's title and directory update the session until the user renames it")
    func titleAndDirectory() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let engine = fixture.engines.engines[0]

        engine.emit(.title("vim notes.md"))
        engine.emit(.workingDirectory(URL(fileURLWithPath: "/tmp/proje")))
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id]?.meta.title == "vim notes.md")
        #expect(fixture.model.sessions.sessions[id]?.meta.workingDirectory.path == "/tmp/proje")

        fixture.model.sessions.rename(id, to: "  Notlar  ")
        engine.emit(.title("zsh"))
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id]?.meta.title == "Notlar")
    }

    @Test("shell integration marks drive the status; a finished command stays completed until it is viewed")
    func shellIntegrationStatus() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let first = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let second = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let engine = fixture.engines.engines[0]
        #expect(fixture.model.sessions.activeSessionID == second)

        engine.emit(.promptStart)
        engine.emit(.commandExecuted)
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[first]?.status == .running)
        #expect(fixture.model.sessions.runningCount == 1)

        engine.emit(.commandFinished(exitCode: 0))
        await fixture.settle()
        let session = try #require(fixture.model.sessions.sessions[first])
        #expect(session.status == .completed)
        #expect(session.meta.hasUnreadCompletion)

        fixture.model.sessions.focus(first)
        #expect(session.status == .idle)
        #expect(!session.meta.hasUnreadCompletion)
    }

    @Test("a failing command marks the session failed")
    func failedCommand() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let engine = fixture.engines.engines[0]

        engine.emit(.commandExecuted)
        engine.emit(.commandFinished(exitCode: 2))
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id]?.status == .failed)
    }

    @Test("when the process ends the session is exited and keeps no process")
    func processExit() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()

        let session = try #require(fixture.model.sessions.sessions[id])
        #expect(session.status == .exited)
        #expect(session.process == nil)
    }

    @Test("closing stops the process, removes the session and focuses a sibling")
    func close() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let first = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let second = try await fixture.model.sessions.openShell(in: group, cwd: home)

        await fixture.model.sessions.close(second)

        #expect(fixture.host.stopCount == 1)
        #expect(fixture.model.sessions.sessions[second] == nil)
        #expect(fixture.model.sessions.activeSessionID == first)
        #expect(fixture.model.sessions.sessions[first]?.isVisible == true)

        await fixture.model.sessions.closeAll()
        #expect(fixture.model.sessions.sessions.isEmpty)
        #expect(fixture.model.sessions.activeSessionID == nil)
    }

    @Test("only the focused session is visible and unpaused")
    func focusVisibility() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let first = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let second = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let sessions = fixture.model.sessions

        #expect(sessions.sessions[first]?.isVisible == false)
        #expect(sessions.sessions[first]?.surface.isRenderingPaused == true)
        #expect(sessions.sessions[second]?.surface.isRenderingPaused == false)

        sessions.focus(first)
        #expect(sessions.sessions[first]?.isVisible == true)
        #expect(sessions.sessions[second]?.isVisible == false)
    }

    @Test("a manual purpose sticks; returning to automatic restores the classifier's choice")
    func purpose() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let sessions = fixture.model.sessions

        sessions.setPurpose(id, .deploy)
        #expect(sessions.sessions[id]?.meta.purpose == .deploy)
        #expect(sessions.sessions[id]?.meta.purposeSource == .manual)

        sessions.setPurpose(id, nil)
        #expect(sessions.sessions[id]?.meta.purpose == .shell)
        #expect(sessions.sessions[id]?.meta.purposeSource == .automatic)
    }
}
