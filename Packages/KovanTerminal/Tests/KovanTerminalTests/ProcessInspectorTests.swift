import Darwin
import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("ProcessInspector", .serialized)
struct ProcessInspectorTests {
    /// Polls until `produce` returns a value or the deadline passes.
    private func poll<T>(timeout: Duration = .seconds(30), _ produce: @Sendable () -> T?) async -> T? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let value = produce() { return value }
            if ContinuousClock.now >= deadline { return nil }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func end(_ handle: PTYHandle, on host: PTYHost) async {
        await host.terminate(handle, grace: .milliseconds(300))
    }

    @Test("the foreground process of sh -c 'sleep 30' is sleep with its argument")
    func foregroundOfSleep() async throws {
        let host = PTYHost()
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-c", "sleep 30"]), PTYRecorder())

        let found = await poll { ProcessInspector.foreground(of: handle).flatMap { $0.name == "sleep" ? $0 : nil } }
        let sleep = try #require(found)
        #expect(sleep.arguments == ["sleep", "30"])
        #expect(sleep.executablePath == "/bin/sleep")
        #expect(sleep.parentPID > 0)
        await end(handle, on: host)
    }

    @Test("the tree holds the shell and its child, with a working directory")
    func treeAndWorkingDirectory() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-inspector-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let host = PTYHost()
        var spec = PTYFixture.spec("/bin/sh", ["-c", "sleep 30 & wait"])
        spec.workingDirectory = directory
        let handle = try await PTYFixture.spawn(host, spec, PTYRecorder())

        let tree = await poll { () -> [ProcessInfoSnapshot]? in
            let tree = ProcessInspector.tree(root: handle.processID)
            return tree.contains { $0.name == "sleep" } ? tree : nil
        }
        let found = try #require(tree)
        #expect(found.first?.pid == handle.processID)
        let sleep = try #require(found.first { $0.name == "sleep" })
        #expect(sleep.parentPID == handle.processID)
        #expect(found.first?.workingDirectory?.resolvingSymlinksInPath() == directory.resolvingSymlinksInPath())
        #expect(sleep.workingDirectory?.resolvingSymlinksInPath() == directory.resolvingSymlinksInPath())
        await end(handle, on: host)
    }

    @Test("isDescendant is true for a grandchild and false for unrelated, parent, root and dead pids")
    func descendantChecks() async throws {
        let host = PTYHost()
        let script = "/bin/sh -c 'sleep 30; :' & wait"
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-c", script]), PTYRecorder())

        let grandchild = await poll { () -> Int32? in
            let tree = ProcessInspector.tree(root: handle.processID)
            return tree.first { $0.name == "sleep" && $0.parentPID != handle.processID }?.pid
        }
        let pid = try #require(grandchild)
        #expect(ProcessInspector.isDescendant(pid, of: handle.processID))
        #expect(!ProcessInspector.isDescendant(handle.processID, of: pid))
        #expect(!ProcessInspector.isDescendant(handle.processID, of: handle.processID))
        #expect(!ProcessInspector.isDescendant(getppid(), of: handle.processID))
        #expect(!ProcessInspector.isDescendant(getpid(), of: handle.processID))
        #expect(!ProcessInspector.isDescendant(1, of: handle.processID))
        // A sibling session is unrelated even though both live under this test process.
        let sibling = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sleep", ["30"]), PTYRecorder())
        #expect(!ProcessInspector.isDescendant(pid, of: sibling.processID))
        #expect(!ProcessInspector.isDescendant(sibling.processID, of: handle.processID))
        await end(sibling, on: host)
        await end(handle, on: host)

        // After the whole tree is gone neither the dead pid nor the dead root match.
        #expect(!ProcessInspector.isDescendant(pid, of: handle.processID))
        #expect(ProcessInspector.snapshot(pid: handle.processID) == nil)
        #expect(ProcessInspector.tree(root: handle.processID).isEmpty)
    }

    @Test("a pid that does not exist yields nil and an unreadable process a partial snapshot")
    func missingAndUnreadable() {
        #expect(ProcessInspector.snapshot(pid: 2_000_000_000) == nil)
        #expect(ProcessInspector.snapshot(pid: -4) == nil)
        #expect(!ProcessInspector.isDescendant(2_000_000_000, of: getpid()))
        // launchd belongs to root: the basics are readable, the details may not be.
        let launchd = ProcessInspector.snapshot(pid: 1)
        #expect(launchd?.pid == 1)
        #expect(launchd?.name.isEmpty == false)
    }

    @Test("this process can be described, including its own arguments")
    func ownSnapshot() throws {
        let me = try #require(ProcessInspector.snapshot(pid: getpid()))
        #expect(me.parentPID == getppid())
        #expect(me.executablePath != nil)
        #expect(me.workingDirectory != nil)
        #expect(!me.arguments.isEmpty)
    }

    @Test("KERN_PROCARGS2 parsing keeps only argv, bounded, and never reads the environment")
    func argumentParsing() {
        var buffer: [UInt8] = withUnsafeBytes(of: Int32(2)) { Array($0) }
        buffer += Array("/bin/echo".utf8) + [0, 0, 0]
        buffer += Array("echo".utf8) + [0] + Array("hi".utf8) + [0]
        buffer += Array("SECRET=hunter2".utf8) + [0]
        let arguments = ProcessArguments.parse(buffer, length: buffer.count)
        #expect(arguments == ["echo", "hi"])
        #expect(ProcessArguments.parse([1, 0], length: 2) == nil)
    }

    @Test("the tree of a missing root is empty and a closed handle has no foreground")
    func closedHandle() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/usr/bin/true"), recorder)
        _ = await recorder.waitForExit()
        await host.terminate(handle, grace: .milliseconds(200))
        #expect(ProcessInspector.foreground(of: handle) == nil)
        #expect(ProcessInspector.foreground(group: nil, root: handle.processID) == nil)
    }
}
