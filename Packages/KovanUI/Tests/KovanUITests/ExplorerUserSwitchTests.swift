import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// Waits until the tree has nothing in flight (listings, an elevation attempt), at most two seconds;
/// tests run in parallel, so a fixed pause is not enough.
@MainActor
private func settle(_ tree: ExplorerTree, until condition: @MainActor () -> Bool = { true }) async {
    let deadline = ContinuousClock.now + .seconds(2)
    while ContinuousClock.now < deadline {
        for _ in 0..<5 { await Task.yield() }
        let busy =
            tree.root.isLoading || tree.nodes.values.contains(where: \.isLoading)
            || tree.elevations.values.contains(.trying)
        if !busy, condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@Suite("Explorer: user switch inside ssh")
@MainActor
struct ExplorerUserSwitchTests {
    private let target = SSHTarget(destination: "dev@build-01")

    /// A tree whose remote shell switched to root, in root's home, the machine already allowed.
    private func switchedToRoot(_ service: FakeDirectoryListing) async -> ExplorerTree {
        service.set("/home/dev", [("app", .directory)])
        service.set("~root", [("secret.key", .file)], resolved: "/root")
        service.denyToLogin("~root")
        let tree = ExplorerTree()
        tree.show(.remote(target, path: "~root"), remoteUser: "root", using: service)
        tree.allowRemote()
        await settle(tree) { tree.loginUsers[target] != nil }
        return tree
    }

    @Test("root's home unreadable as the login user: the login user is learned and the switch offered")
    func offersSwitch() async {
        let service = FakeDirectoryListing()
        let tree = await switchedToRoot(service)
        #expect(tree.root.error == .permissionDenied)
        #expect(tree.loginUsers[target] == "dev")
        #expect(tree.switchedUser == RemoteGrant(target: target, user: "root"))
        #expect(tree.offersElevation)
    }

    @Test("passwordless sudo works: the tree lists as root through sudo")
    func sudoGranted() async {
        let service = FakeDirectoryListing()
        let tree = await switchedToRoot(service)
        tree.allowElevation()
        await settle(tree) { tree.root.listing != nil }
        #expect(tree.elevations[RemoteGrant(target: target, user: "root")] == .granted(.sudo(user: "root")))
        #expect(tree.location == .remote(target, path: "~root", access: .sudo(user: "root")))
        #expect(tree.root.listing?.user == "root")
        #expect(tree.rows.map(\.path) == ["/root/secret.key"])
        #expect(!tree.offersElevation)
    }

    @Test("sudo refused, a login as root accepted: the tree lists through the direct login")
    func directGranted() async {
        let service = FakeDirectoryListing()
        service.refuse(.sudo(user: "root"))
        let tree = await switchedToRoot(service)
        tree.allowElevation()
        await settle(tree) { tree.root.listing != nil }
        #expect(tree.location == .remote(target, path: "~root", access: .direct(user: "root")))
        #expect(tree.root.listing?.path == "/root")
    }

    @Test("neither way let in: the failure is shown and the tree goes on as the login user")
    func bothRefused() async {
        let service = FakeDirectoryListing()
        service.refuse(.sudo(user: "root"))
        service.refuse(.direct(user: "root"))
        let tree = await switchedToRoot(service)
        tree.allowElevation()
        await settle(tree)
        #expect(tree.elevations[RemoteGrant(target: target, user: "root")] == .failed(.elevationFailed("refused")))
        #expect(tree.location == .remote(target, path: "~root"))
        #expect(tree.offersElevation)
    }

    @Test("declining keeps the login user and stops asking; leaving the switched shell lists as login again")
    func declineAndReturn() async {
        let service = FakeDirectoryListing()
        let tree = await switchedToRoot(service)
        tree.declineElevation()
        #expect(!tree.offersElevation)

        tree.allowElevation()  // nothing to allow any more: declined stays
        tree.show(.remote(target, path: "~dev"), remoteUser: "dev", using: service)
        service.set("~dev", [("app", .directory)], resolved: "/home/dev")
        tree.refresh()
        await settle(tree) { tree.root.listing != nil }
        #expect(tree.switchedUser == nil)
        #expect(tree.location == .remote(target, path: "~dev"))
        #expect(tree.rows.map(\.path) == ["/home/dev/app"])
    }

    @Test("a granted way is kept for the session: switching back to root lists through it at once")
    func grantKept() async {
        let service = FakeDirectoryListing()
        let tree = await switchedToRoot(service)
        tree.allowElevation()
        await settle(tree)
        tree.show(.remote(target, path: "/home/dev"), remoteUser: "dev", using: service)
        await settle(tree)
        tree.show(.remote(target, path: "~root"), remoteUser: "root", using: service)
        await settle(tree)
        #expect(tree.location == .remote(target, path: "~root", access: .sudo(user: "root")))
    }
}

@Suite("Explorer: prompt titles in the session store")
@MainActor
struct ExplorerPromptTitleTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests")

    private func openWithSSH(_ fixture: StoreFixture) async throws -> SessionRuntime {
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let runtime = try #require(fixture.model.sessions.sessions[id])
        fixture.host.processes[0].watcher.setForeground(
            ProcessInfoSnapshot(pid: 90, parentPID: 4242, name: "ssh", arguments: ["ssh", "dev@build-01"]))
        await fixture.settle()
        return runtime
    }

    @Test("a prompt title inside ssh gives the remote user and follows cd; sudo -i switches the user")
    func titleFollowsUser() async throws {
        let fixture = StoreFixture()
        let runtime = try await openWithSSH(fixture)
        let target = SSHTarget(destination: "dev@build-01")
        fixture.engines.engines[0].emit(.title("dev@build-01: ~/app"))
        await fixture.settle()
        #expect(runtime.remoteUser == "dev")
        #expect(runtime.explorerLocation == .remote(target, path: "~dev/app"))

        fixture.engines.engines[0].emit(.title("root@build-01: ~"))
        await fixture.settle()
        #expect(runtime.remoteUser == "root")
        #expect(runtime.explorerLocation == .remote(target, path: "~root"))

        // A program's own title changes nothing.
        fixture.engines.engines[0].emit(.title("vim"))
        await fixture.settle()
        #expect(runtime.remoteUser == "root")
    }

    @Test("once the remote shell reports OSC 7, the title gives only the user")
    func osc7Wins() async throws {
        let fixture = StoreFixture()
        let runtime = try await openWithSSH(fixture)
        fixture.engines.engines[0].emit(.remoteWorkingDirectory(host: "build-01", path: "/srv/app"))
        fixture.engines.engines[0].emit(.title("root@build-01: ~"))
        await fixture.settle()
        #expect(runtime.remoteDirectory == "/srv/app")
        #expect(runtime.remoteUser == "root")
    }

    @Test("a prompt title just before ssh is recognised is adopted; a local one without ssh is not")
    func titleBeforeRecognition() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let runtime = try #require(fixture.model.sessions.sessions[id])
        fixture.engines.engines[0].emit(.title("me@mac: ~"))
        await fixture.settle()
        #expect(runtime.remoteUser == nil)

        fixture.engines.engines[0].emit(.title("root@box: /etc"))
        await fixture.settle()
        fixture.host.processes[0].watcher.setForeground(
            ProcessInfoSnapshot(pid: 91, parentPID: 4242, name: "ssh", arguments: ["ssh", "box"]))
        await fixture.settle()
        #expect(runtime.remoteUser == "root")
        #expect(runtime.remoteDirectory == "/etc")

        fixture.host.processes[0].watcher.setForeground(nil)
        await fixture.settle()
        #expect(runtime.remoteUser == nil)
        #expect(runtime.remoteDirectory == nil)
    }
}

@Suite("Explorer: keyboard")
@MainActor
struct ExplorerKeyboardTests {
    /// /p: a/ (x.txt, y.txt), b/ (empty), c.txt
    private func tree() async -> ExplorerTree {
        let service = FakeDirectoryListing()
        service.set("/p", [("a", .directory), ("b", .directory), ("c.txt", .file)])
        service.set("/p/a", [("x.txt", .file), ("y.txt", .file)])
        service.set("/p/b", [])
        let tree = ExplorerTree()
        tree.show(.local(path: "/p"), using: service)
        await settle(tree) { tree.root.listing != nil }
        return tree
    }

    @Test("↑ ↓ Home End Page move over entries; with nothing selected ↓ starts at the top, ↑ at the bottom")
    func moves() async {
        let tree = await tree()
        tree.moveSelection(.up)
        #expect(tree.selection == "/p/c.txt")
        tree.select(nil)
        tree.moveSelection(.down)
        #expect(tree.selection == "/p/a")
        tree.moveSelection(.down)
        #expect(tree.selection == "/p/b")
        tree.moveSelection(.last)
        #expect(tree.selection == "/p/c.txt")
        tree.moveSelection(.down)
        #expect(tree.selection == "/p/c.txt")
        tree.moveSelection(.pageUp)
        #expect(tree.selection == "/p/a")
        tree.moveSelection(.pageDown)
        #expect(tree.selection == "/p/c.txt")
        tree.moveSelection(.first)
        #expect(tree.selection == "/p/a")
    }

    @Test("→ expands, then enters; ← goes to the parent, then collapses")
    func rightAndLeft() async {
        let tree = await tree()
        tree.select("/p/a")
        tree.expandOrEnter()
        await settle(tree)
        #expect(tree.expanded == ["/p/a"])
        #expect(tree.selection == "/p/a")
        tree.expandOrEnter()
        #expect(tree.selection == "/p/a/x.txt")
        tree.moveSelection(.down)
        #expect(tree.selection == "/p/a/y.txt")
        tree.collapseOrParent()
        #expect(tree.selection == "/p/a")
        tree.collapseOrParent()
        #expect(tree.expanded.isEmpty)
        tree.collapseOrParent()
        #expect(tree.selection == "/p/a")  // the root's entries have no parent row
    }

    @Test("⏎ toggles a folder and hands a file back to open; → on an empty folder stays")
    func activate() async {
        let tree = await tree()
        tree.select("/p/b")
        #expect(tree.activateSelection() == nil)
        await settle(tree)
        #expect(tree.expanded == ["/p/b"])
        tree.expandOrEnter()
        #expect(tree.selection == "/p/b")
        tree.select("/p/c.txt")
        #expect(tree.activateSelection()?.path == "/p/c.txt")
    }

    @Test("collapsing a folder with the selection inside moves the selection to the folder")
    func collapseKeepsSelectionVisible() async {
        let tree = await tree()
        tree.toggle("/p/a")
        await settle(tree)
        tree.select("/p/a/y.txt")
        tree.toggle("/p/a")
        #expect(tree.selection == "/p/a")
    }
}
