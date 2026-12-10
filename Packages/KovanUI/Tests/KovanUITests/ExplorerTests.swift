import Foundation
import KovanCore
import KovanTerminal
import Testing
import os

@testable import KovanUI

/// A directory service the test fills: answers from a table and records every request.
final class FakeDirectoryListing: DirectoryListing {
    private struct State {
        var answers: [String: Result<ExplorerListing, ExplorerError>] = [:]
        var requests: [ExplorerLocation] = []
        var refused: Set<RemoteAccess> = []
        var deniedToLogin: Set<String> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Answers listings of `path` (on any machine), resolved as `resolved` (a `~user` path's real path).
    func set(_ path: String, _ names: [(String, ExplorerEntryKind)], resolved: String? = nil) {
        let listing = ExplorerListing(
            path: resolved ?? path, entries: names.map { ExplorerEntry(name: $0.0, kind: $0.1) })
        state.withLock { $0.answers[path] = .success(listing) }
    }

    /// Lets listings of `path` fail.
    func fail(_ path: String, _ error: ExplorerError) {
        state.withLock { $0.answers[path] = .failure(error) }
    }

    /// Refuses every listing with this access (sudo wants a password, the other login is not accepted).
    func refuse(_ access: RemoteAccess) {
        state.withLock { _ = $0.refused.insert(access) }
    }

    /// The login user may not read `path`; other users may.
    func denyToLogin(_ path: String) {
        state.withLock { _ = $0.deniedToLogin.insert(path) }
    }

    var requests: [ExplorerLocation] { state.withLock { $0.requests } }

    func list(_ location: ExplorerLocation) async throws(ExplorerError) -> ExplorerListing {
        let answer = state.withLock { state -> Result<ExplorerListing, ExplorerError> in
            state.requests.append(location)
            var access = RemoteAccess.login
            if case .remote(_, _, let chosen) = location { access = chosen }
            if state.refused.contains(access) { return .failure(.elevationFailed("refused")) }
            // A remote home directory (no path) answers as "/home/dev".
            let path = location.path ?? "/home/dev"
            if access == .login, state.deniedToLogin.contains(path) { return .failure(.permissionDenied) }
            // A remote listing runs as the login user "dev" unless another user was chosen.
            return (state.answers[path] ?? .failure(.notFound)).map { listing in
                var listing = listing
                if location.isRemote { listing.user = access.user ?? "dev" }
                return listing
            }
        }
        return try answer.get()
    }
}

@Suite("Explorer tree")
@MainActor
struct ExplorerTreeTests {
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(10))
    }

    private func names(_ tree: ExplorerTree) -> [String] {
        tree.rows.map { row in
            let indent = String(repeating: "  ", count: row.depth)
            switch row.content {
            case .entry(let entry, let open):
                return indent + entry.name + (entry.isDirectory ? (open ? "/-" : "/+") : "")
            case .loading: return indent + "…"
            case .failure: return indent + "!"
            case .empty: return indent + "(empty)"
            case .truncated: return indent + "(more)"
            }
        }
    }

    @Test("the root is listed when shown; folders expand and collapse on toggle")
    func expandAndCollapse() async {
        let service = FakeDirectoryListing()
        service.set("/p", [("src", .directory), ("README.md", .file)])
        service.set("/p/src", [("empty", .directory), ("main.swift", .file)])
        service.set("/p/src/empty", [])
        let tree = ExplorerTree()

        tree.show(.local(path: "/p"), using: service)
        await settle()
        #expect(names(tree) == ["src/+", "README.md"])

        tree.toggle("/p/src")
        await settle()
        #expect(names(tree) == ["src/-", "  empty/+", "  main.swift", "README.md"])

        tree.toggle("/p/src/empty")
        await settle()
        #expect(names(tree) == ["src/-", "  empty/-", "    (empty)", "  main.swift", "README.md"])

        tree.toggle("/p/src")
        #expect(names(tree) == ["src/+", "README.md"])
    }

    @Test("a folder that cannot be listed shows the failure under it; the root's failure is the tree's")
    func failures() async {
        let service = FakeDirectoryListing()
        service.set("/p", [("locked", .directory)])
        service.fail("/p/locked", .permissionDenied)
        let tree = ExplorerTree()
        tree.show(.local(path: "/p"), using: service)
        await settle()
        tree.toggle("/p/locked")
        await settle()
        #expect(names(tree) == ["locked/-", "  !"])

        tree.show(.local(path: "/gone"), using: service)
        await settle()
        #expect(tree.root.error == .notFound)
        #expect(tree.rows.isEmpty)
    }

    @Test("moving the root keeps expanded folders below it and drops the rest")
    func rootMoves() async {
        let service = FakeDirectoryListing()
        service.set("/p", [("a", .directory), ("b", .directory)])
        service.set("/p/a", [("x", .directory)])
        service.set("/p/a/x", [("f", .file)])
        service.set("/p/b", [])
        let tree = ExplorerTree()
        tree.show(.local(path: "/p"), using: service)
        await settle()
        tree.toggle("/p/a")
        tree.toggle("/p/b")
        await settle()
        tree.toggle("/p/a/x")
        await settle()

        tree.show(.local(path: "/p/a"), using: service)
        await settle()
        #expect(tree.expanded == ["/p/a/x"])
        #expect(names(tree) == ["x/-", "  f"])
    }

    @Test("a local tree lists again when a command finished, at once when shown and on showing when hidden")
    func contentChanges() async {
        let service = FakeDirectoryListing()
        service.set("/p", [("a.txt", .file)])
        let tree = ExplorerTree()
        tree.show(.local(path: "/p"), using: service)
        await settle()
        service.set("/p", [("a.txt", .file), ("b.txt", .file)])

        tree.contentMayHaveChanged()
        await settle()
        #expect(names(tree) == ["a.txt", "b.txt"])

        tree.hide()
        service.set("/p", [("c.txt", .file)])
        let before = service.requests.count
        tree.contentMayHaveChanged()
        await settle()
        #expect(service.requests.count == before)
        tree.show(.local(path: "/p"), using: service)
        await settle()
        #expect(names(tree) == ["c.txt"])
    }

    @Test("a remote root waits for the user's consent and is not listed again by itself")
    func remoteConsent() async {
        let service = FakeDirectoryListing()
        service.set("/home/dev", [("app", .directory)])
        let target = SSHTarget(destination: "dev@build-01")
        let tree = ExplorerTree()

        tree.show(.remote(target, path: nil), using: service)
        await settle()
        #expect(tree.needsRemoteConsent)
        #expect(service.requests.isEmpty)
        tree.refresh()
        await settle()
        #expect(service.requests.isEmpty)

        tree.allowRemote()
        await settle()
        #expect(!tree.needsRemoteConsent)
        #expect(tree.rootPath == "/home/dev")
        #expect(names(tree) == ["app/+"])

        let count = service.requests.count
        tree.contentMayHaveChanged()
        tree.show(.remote(target, path: nil), using: service)
        await settle()
        #expect(service.requests.count == count)

        // Another machine asks again.
        tree.show(.remote(SSHTarget(destination: "other"), path: "/srv"), using: service)
        #expect(tree.needsRemoteConsent)
    }

    @Test("expanding a remote folder lists it on the same machine")
    func remoteChild() async {
        let service = FakeDirectoryListing()
        service.set("/srv", [("app", .directory)])
        service.set("/srv/app", [("main.py", .file)])
        let target = SSHTarget(destination: "host", options: ["-p", "2222"])
        let tree = ExplorerTree()
        tree.show(.remote(target, path: "/srv"), using: service)
        tree.allowRemote()
        await settle()
        tree.toggle("/srv/app")
        await settle()
        #expect(service.requests.last == .remote(target, path: "/srv/app"))
        #expect(names(tree) == ["app/-", "  main.py"])
    }
}

@Suite("Explorer in the session store")
@MainActor
struct ExplorerSessionTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests")

    private func open(_ fixture: StoreFixture) async throws -> SessionRuntime {
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        return try #require(fixture.model.sessions.sessions[id])
    }

    @Test("an ssh command in the foreground makes the explorer remote; its end makes it local again")
    func sshForeground() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        let watcher = fixture.host.processes[0].watcher
        #expect(runtime.explorerLocation == .local(path: home.path))

        watcher.setForeground(
            ProcessInfoSnapshot(
                pid: 90, parentPID: 4242, name: "ssh", arguments: ["ssh", "-p", "2222", "dev@build-01"]))
        await fixture.settle()
        let target = SSHTarget(destination: "dev@build-01", options: ["-p", "2222"])
        #expect(runtime.remoteTarget == target)
        #expect(runtime.foregroundProcess?.arguments == [])
        #expect(runtime.explorerLocation == .remote(target, path: nil))

        fixture.engines.engines[0].emit(.remoteWorkingDirectory(host: "build-01", path: "/srv/app"))
        await fixture.settle()
        #expect(runtime.explorerLocation == .remote(target, path: "/srv/app"))
        #expect(runtime.meta.workingDirectory == home)

        watcher.setForeground(nil)
        await fixture.settle()
        #expect(runtime.remoteTarget == nil)
        #expect(runtime.remoteDirectory == nil)
        #expect(runtime.explorerLocation == .local(path: home.path))
    }

    @Test("a remote directory reported just before the ssh command is recognised is kept")
    func remoteDirectoryFirst() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        fixture.engines.engines[0].emit(.remoteWorkingDirectory(host: "box", path: "/root"))
        await fixture.settle()
        fixture.host.processes[0].watcher.setForeground(
            ProcessInfoSnapshot(pid: 91, parentPID: 4242, name: "ssh", arguments: ["ssh", "box"]))
        await fixture.settle()
        #expect(runtime.explorerLocation == .remote(SSHTarget(destination: "box"), path: "/root"))
    }

    @Test("a foreground program other than an interactive ssh leaves the explorer local")
    func otherForeground() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        fixture.host.processes[0].watcher.setForeground(
            ProcessInfoSnapshot(pid: 92, parentPID: 4242, name: "ssh", arguments: ["ssh", "-N", "-L", "1:a:1", "box"]))
        await fixture.settle()
        #expect(runtime.remoteTarget == nil)
    }

    @Test("inserting a path types it quoted, with a space and without running it")
    func insertPath() async throws {
        let fixture = StoreFixture()
        let runtime = try await open(fixture)
        fixture.model.insertPath("/tmp/it's here", into: runtime.id)
        #expect(String(bytes: fixture.host.processes[0].written, encoding: .utf8) == "'/tmp/it'\\''s here' ")
    }

    @Test("the inspector tab survives a relaunch; a file without it opens the session tab")
    func inspectorTab() async throws {
        let storage = MemoryStorage()
        let preferences = MemoryWindowPreferences()
        let (first, _) = makeModel(storage)
        first.layout.preferences = preferences
        first.layout.saveDelay = .milliseconds(1)
        await first.restore()
        first.inspectorTab = .explorer
        await first.shutdown()
        #expect(preferences.stored?.inspectorTab == .explorer)

        let (second, _) = makeModel(storage)
        second.layout.preferences = preferences
        await second.restore()
        #expect(second.inspectorTab == .explorer)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-window-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("window.json")
        try Data(#"{"inspectorWidth":350}"#.utf8).write(to: file)
        #expect(FileWindowPreferences(fileURL: file).load()?.inspectorTab == .session)
        FileWindowPreferences(fileURL: file).save(WindowPreferences(inspectorWidth: 350, inspectorTab: .explorer))
        #expect(FileWindowPreferences(fileURL: file).load()?.inspectorTab == .explorer)
    }

    @Test("control characters of untrusted names are shown as replacement characters")
    func displayText() {
        #expect("a\u{1B}[31mb\nc".explorerDisplayText == "a\u{FFFD}[31mb\u{FFFD}c")
        #expect("dosya-ş.txt".explorerDisplayText == "dosya-ş.txt")
    }
}
