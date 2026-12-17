import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// An in-memory `RemoteHostRepository`, standing in for the database across a relaunch.
actor MemoryRemoteHosts: RemoteHostRepository {
    var hosts: [RemoteHostID: RemoteHost] = [:]

    func loadHosts() -> [RemoteHost] { hosts.values.sorted { $0.sortIndex < $1.sortIndex } }
    func upsert(_ host: RemoteHost) { hosts[host.id] = host }
    func delete(_ id: RemoteHostID) { hosts[id] = nil }
}

@Suite("Remote host store")
@MainActor
struct RemoteHostStoreTests {
    @Test("a saved profile is trimmed and placed last; a profile that cannot be saved is reported and left out")
    func save() {
        let store = RemoteHostStore()
        #expect(store.save(RemoteHost(displayName: " Üretim ", host: " prod\n", user: " ")).isEmpty)
        #expect(store.save(RemoteHost(displayName: "Yedek", host: "backup")).isEmpty)
        #expect(store.hosts.map(\.displayName) == ["Üretim", "Yedek"])
        #expect(store.hosts.map(\.sortIndex) == [0, 1])
        #expect(store.hosts[0].host == "prod")
        #expect(store.hosts[0].user == nil)

        #expect(store.save(RemoteHost(displayName: "üretim", host: "x")) == [.duplicateName])
        #expect(store.save(RemoteHost(displayName: "Kötü", host: "-oProxyCommand=x")) == [.invalidHost])
        #expect(store.hosts.count == 2)
    }

    @Test("editing a profile keeps its place; removing one tells the listener first")
    func editAndRemove() {
        let store = RemoteHostStore()
        store.save(RemoteHost(displayName: "A", host: "a"))
        store.save(RemoteHost(displayName: "B", host: "b"))
        var first = store.hosts[0]
        first.displayName = "A2"
        first.sortIndex = 99
        first.reconnects = true
        #expect(store.save(first).isEmpty)
        #expect(store.hosts.map(\.displayName) == ["A2", "B"])
        #expect(store.hosts[0].sortIndex == 0)
        #expect(store.host(first.id)?.reconnects == true)

        var told: [RemoteHostID] = []
        store.onWillRemove = { told.append($0) }
        store.remove(first.id)
        #expect(told == [first.id])
        #expect(store.hosts.map(\.displayName) == ["B"])
        #expect(store.host(first.id) == nil)
    }

    @Test("profiles are written as they change and come back at the next launch")
    func persistence() async throws {
        let storage = MemoryStorage()
        let remote = MemoryRemoteHosts()
        func model() -> AppModel {
            let dependencies = SessionDependencies(
                host: FakeHost(), makeEngine: { FakeEngine() },
                shellSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $1, environment: [:]) },
                appearance: TerminalTheme.dark)
            return AppModel(
                workspace: WorkspaceStore(), sessions: SessionStore(dependencies: dependencies),
                accounts: AccountStore(),
                persistence: PersistencePorts(
                    workspace: storage, sessions: storage, accounts: storage, remoteHosts: remote))
        }
        let first = model()
        await first.restore()
        first.remoteHosts.save(RemoteHost(displayName: "Üretim", host: "prod", connectsAtLaunch: true))
        first.remoteHosts.save(RemoteHost(displayName: "Silinecek", host: "x"))
        first.remoteHosts.remove(first.remoteHosts.hosts[1].id)
        await first.shutdown()
        #expect(await remote.hosts.count == 1)

        let second = model()
        await second.restore()
        #expect(second.remoteHosts.hosts.map(\.displayName) == ["Üretim"])
        #expect(second.remoteHosts.hosts[0].connectsAtLaunch)
    }
}

@Suite("Remote host sessions")
@MainActor
struct RemoteSessionTests {
    /// A model with one group and a profile that reconnects.
    @MainActor
    struct Setup {
        let fixture: StoreFixture
        let group: GroupID
        let host: RemoteHost

        var model: AppModel { fixture.model }
        var sessions: SessionStore { fixture.model.sessions }
    }

    private func setup(reconnects: Bool = true) -> Setup {
        let fixture = StoreFixture()
        let group = fixture.model.newGroup(named: "sunucular")
        fixture.model.remoteHosts.save(
            RemoteHost(
                displayName: "Üretim API", host: "api.example.com", user: "deploy", port: 2222, reconnects: reconnects))
        return Setup(fixture: fixture, group: group, host: fixture.model.remoteHosts.hosts[0])
    }

    /// Ends the process started last with an exit status.
    private func exit(_ setup: Setup, _ code: Int32) async {
        setup.fixture.host.exit(setup.fixture.host.specs.count - 1, .exited(code: code))
        await setup.fixture.settle()
    }

    @Test("a tab opened with a profile runs ssh with the profile's arguments and is named after it")
    func open() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])

        let spec = try #require(setup.fixture.host.specs.first)
        #expect(spec.executable == "/usr/bin/ssh")
        #expect(
            spec.arguments == [
                "-p", "2222", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=3", "deploy@api.example.com",
            ])
        #expect(runtime.meta.remoteHostID == setup.host.id)
        #expect(runtime.meta.agent == .none)
        #expect(runtime.meta.title == "Üretim API")
        #expect(setup.sessions.isRemote(id))
        #expect(setup.sessions.remoteHost(of: id) == setup.host)
        #expect(setup.sessions.sessions(of: setup.host.id).map(\.id) == [id])
        #expect(setup.sessions.activeSessionID == id)

        // The remote shell's title does not rename the tab.
        setup.sessions.handle(.title("deploy@api: ~"), for: id)
        #expect(runtime.meta.title == "Üretim API")
    }

    @Test("the explorer knows the machine from the profile, and a foreground report does not take it away")
    func remoteTarget() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])
        #expect(runtime.remoteTarget?.destination == "deploy@api.example.com")
        #expect(runtime.remoteTarget?.options.prefix(2) == ["-p", "2222"])
        #expect(runtime.explorerLocation.isRemote)

        // The watcher sees no command in a tab whose own process is ssh.
        setup.fixture.host.processes[0].watcher.setForeground(nil)
        await setup.fixture.settle()
        #expect(runtime.remoteTarget != nil)

        await exit(setup, 0)
        #expect(runtime.remoteTarget == nil)
        #expect(!runtime.explorerLocation.isRemote)
    }

    @Test("a session the user ended is not connected again")
    func cleanExit() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        await exit(setup, 0)
        let runtime = try #require(setup.sessions.sessions[id])
        #expect(runtime.status == .exited)
        #expect(runtime.pendingReconnect == nil)
        #expect(!runtime.reconnectGaveUp)
        #expect(setup.fixture.reconnectGate.durations.isEmpty)
        #expect(setup.sessions.canRestart(id))

        // Nor one whose remote command failed.
        try await setup.sessions.restart(id, resume: false)
        await exit(setup, 1)
        #expect(runtime.pendingReconnect == nil)
    }

    @Test("a profile that does not reconnect leaves a failed connection alone")
    func reconnectOff() async throws {
        let setup = setup(reconnects: false)
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        #expect(setup.fixture.host.specs[0].arguments == ["-p", "2222", "deploy@api.example.com"])
        await exit(setup, 255)
        #expect(setup.sessions.sessions[id]?.pendingReconnect == nil)
        #expect(setup.fixture.reconnectGate.durations.isEmpty)
    }

    @Test("ssh's own error is tried again after the wait; the attempt starts ssh in the same tab")
    func reconnect() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])
        let started = setup.fixture.clock.now

        await exit(setup, 255)
        let pending = try #require(runtime.pendingReconnect)
        #expect(pending.attempt == 1)
        #expect(pending.maxAttempts == 5)
        #expect(pending.startsAt == started.addingTimeInterval(2))
        #expect(await eventually { setup.fixture.reconnectGate.durations == [.seconds(2)] })
        #expect(setup.fixture.host.specs.count == 1, "nothing starts before the wait is over")

        setup.fixture.reconnectGate.release()
        #expect(await eventually { setup.fixture.host.specs.count == 2 })
        #expect(await eventually { runtime.process != nil })
        #expect(runtime.pendingReconnect == nil)
        #expect(setup.fixture.host.specs[1] == setup.fixture.host.specs[0])
        #expect(runtime.remoteTarget != nil)
        #expect(setup.sessions.sessions.count == 1)
    }

    @Test("the waits grow — 2, 5, 15, 30, 60 seconds — and after five attempts in a row the tab gives up")
    func givesUp() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])

        for attempt in 1...5 {
            await exit(setup, 255)
            #expect(runtime.pendingReconnect?.attempt == attempt)
            #expect(await eventually { setup.fixture.reconnectGate.durations.count == attempt })
            setup.fixture.reconnectGate.release()
            #expect(await eventually { setup.fixture.host.specs.count == attempt + 1 && runtime.process != nil })
        }
        #expect(setup.fixture.reconnectGate.durations == [2, 5, 15, 30, 60].map { Duration.seconds($0) })

        await exit(setup, 255)
        #expect(runtime.pendingReconnect == nil)
        #expect(runtime.reconnectGaveUp)
        #expect(setup.fixture.reconnectGate.durations.count == 5, "no sixth wait")

        // The user's own "connect" starts over.
        try await setup.sessions.restart(id, resume: false)
        #expect(!runtime.reconnectGaveUp)
        await exit(setup, 255)
        #expect(runtime.pendingReconnect?.attempt == 1)
    }

    @Test("a connection that stayed up for half a minute makes the attempts count from one again")
    func stableConnection() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])
        await exit(setup, 255)
        setup.fixture.reconnectGate.release()
        #expect(await eventually { setup.fixture.host.specs.count == 2 && runtime.process != nil })

        // Dropped right away: the second attempt.
        await exit(setup, 255)
        #expect(runtime.pendingReconnect?.attempt == 2)
        setup.fixture.reconnectGate.release()
        #expect(await eventually { setup.fixture.host.specs.count == 3 && runtime.process != nil })

        // Dropped after it worked for a while: the first again.
        setup.fixture.clock.advance(31)
        await exit(setup, 255)
        #expect(runtime.pendingReconnect?.attempt == 1)
    }

    @Test("\"connect now\" skips the wait; \"stop\" gives the attempts up")
    func nowAndStop() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])

        await exit(setup, 255)
        try await setup.sessions.reconnectNow(id)
        #expect(setup.fixture.host.specs.count == 2)
        #expect(runtime.pendingReconnect == nil)
        // The wait that was skipped starts nothing when it ends.
        setup.fixture.reconnectGate.release()
        await setup.fixture.settle()
        #expect(setup.fixture.host.specs.count == 2)

        // The attempt made by hand still counts: the next one is the second.
        await exit(setup, 255)
        #expect(runtime.pendingReconnect?.attempt == 2)
        setup.sessions.stopReconnecting(id)
        #expect(runtime.pendingReconnect == nil)
        setup.fixture.reconnectGate.release()
        await setup.fixture.settle()
        #expect(setup.fixture.host.specs.count == 2)
        #expect(setup.sessions.canRestart(id))

        // Nothing waits: "connect now" does nothing.
        try await setup.sessions.reconnectNow(id)
        #expect(setup.fixture.host.specs.count == 2)
    }

    @Test("closing the tab while it waits starts nothing")
    func closeWhileWaiting() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        await exit(setup, 255)
        await setup.sessions.close(id)
        setup.fixture.reconnectGate.release()
        await setup.fixture.settle()
        #expect(setup.fixture.host.specs.count == 1)
        #expect(setup.sessions.sessions.isEmpty)
    }

    @Test("a tab whose profile was removed stops trying and cannot be started again")
    func profileRemoved() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        let runtime = try #require(setup.sessions.sessions[id])
        await exit(setup, 255)
        #expect(runtime.pendingReconnect != nil)

        setup.model.remoteHosts.remove(setup.host.id)
        #expect(runtime.pendingReconnect == nil)
        #expect(setup.sessions.sessions[id] != nil, "the tab stays")
        #expect(setup.sessions.remoteHost(of: id) == nil)
        setup.fixture.reconnectGate.release()
        await setup.fixture.settle()
        #expect(setup.fixture.host.specs.count == 1)
        await #expect(throws: SessionError.noRemoteHost) {
            try await setup.sessions.restart(id, resume: false)
        }
    }

    @Test("an edited profile is what the next connection uses")
    func editedProfile() async throws {
        let setup = setup()
        let id = try await setup.sessions.openRemote(setup.host, in: setup.group)
        await exit(setup, 0)
        var edited = setup.host
        edited.port = 22
        edited.reconnects = false
        setup.model.remoteHosts.save(edited)
        try await setup.sessions.restart(id, resume: false)
        #expect(setup.fixture.host.specs[1].arguments == ["-p", "22", "deploy@api.example.com"])
    }

    @Test("the line under the terminal counts the seconds down")
    func waitingText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingReconnect(attempt: 2, maxAttempts: 5, startsAt: now.addingTimeInterval(4.2))
        #expect(
            RemoteEndedSessionView.waitingText(pending, at: now) == Strings.format("remote.reconnect.waiting", 5, 2, 5))
        #expect(
            RemoteEndedSessionView.waitingText(pending, at: now.addingTimeInterval(60))
                == Strings.format("remote.reconnect.waiting", 0, 2, 5))
    }
}

@Suite("Remote hosts at launch")
@MainActor
struct RemoteLaunchTests {
    private func model(_ storage: MemoryStorage, _ remote: MemoryRemoteHosts) -> (AppModel, FakeHost) {
        let host = FakeHost()
        let dependencies = SessionDependencies(
            host: host, makeEngine: { FakeEngine() },
            shellSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $1, environment: [:]) },
            appearance: TerminalTheme.dark)
        let model = AppModel(
            workspace: WorkspaceStore(), sessions: SessionStore(dependencies: dependencies), accounts: AccountStore(),
            persistence: PersistencePorts(workspace: storage, sessions: storage, accounts: storage, remoteHosts: remote)
        )
        return (model, host)
    }

    @Test("a remote machine's tab comes back ended and does not connect by being shown")
    func restoredTabWaits() async throws {
        let storage = MemoryStorage()
        let remote = MemoryRemoteHosts()
        let (first, _) = model(storage, remote)
        await first.restore()
        let group = first.newGroup(named: "g")
        first.remoteHosts.save(RemoteHost(displayName: "Üretim", host: "prod"))
        let id = try await first.sessions.openRemote(first.remoteHosts.hosts[0], in: group)
        await first.shutdown()

        let (second, host) = model(storage, remote)
        await second.restore()
        #expect(second.sessions.activeSessionID == id)
        #expect(second.sessions.sessions[id]?.meta.remoteHostID == second.remoteHosts.hosts[0].id)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(host.specs.isEmpty, "being in front does not connect")
        #expect(second.sessions.sessions[id]?.status == .exited)
        #expect(second.sessions.canRestart(id))

        // Nothing is marked "connect at launch".
        for task in second.connectLaunchHosts() { await task.value }
        #expect(host.specs.isEmpty)
    }

    @Test("profiles marked \"connect at launch\" connect: the tab they left, or a new one")
    func connectAtLaunch() async throws {
        let storage = MemoryStorage()
        let remote = MemoryRemoteHosts()
        let (first, _) = model(storage, remote)
        await first.restore()
        let group = first.newGroup(named: "g")
        first.remoteHosts.save(RemoteHost(displayName: "Kalan", host: "kept", connectsAtLaunch: true))
        first.remoteHosts.save(RemoteHost(displayName: "Yeni", host: "fresh", connectsAtLaunch: true))
        first.remoteHosts.save(RemoteHost(displayName: "Elle", host: "manual"))
        let kept = try await first.sessions.openRemote(first.remoteHosts.hosts[0], in: group)
        let manual = try await first.sessions.openRemote(first.remoteHosts.hosts[2], in: group)
        first.sessions.focus(manual)
        await first.shutdown()

        let (second, host) = model(storage, remote)
        await second.restore()
        #expect(second.sessions.activeSessionID == manual)
        for task in second.connectLaunchHosts() { await task.value }

        #expect(Set(host.specs.map { $0.arguments.last ?? "" }) == ["kept", "fresh"])
        #expect(second.sessions.sessions[kept]?.process != nil, "the tab of the last launch connects again")
        #expect(second.sessions.sessions.count == 3, "one new tab, for the profile that had none")
        #expect(second.sessions.sessions[manual]?.process == nil)
        #expect(second.sessions.activeSessionID == manual, "the tab in front stays in front")

        // Asked again while they are connected: nothing more is opened.
        for task in second.connectLaunchHosts() { await task.value }
        #expect(host.specs.count == 2)
        #expect(second.sessions.sessions.count == 3)
    }
}

@Suite("Remote hosts screen")
@MainActor
struct RemoteHostsScreenTests {
    private func screen(configHosts: [String] = []) -> (RemoteHostsScreenModel, StoreFixture) {
        let fixture = StoreFixture()
        fixture.model.newGroup(named: "g")
        return (RemoteHostsScreenModel(app: fixture.model, configHosts: { configHosts }), fixture)
    }

    @Test("the form saves a profile; a problem keeps it open and names the field")
    func form() async throws {
        let (screen, fixture) = screen()
        await screen.present(creating: true).value
        let form = try #require(screen.form)
        form.name = "Üretim"
        form.host = "api.example.com"
        form.port = "abc"
        #expect(!screen.saveForm())
        #expect(form.issues == [.invalidPort])
        #expect(form.has(.invalidPort))
        #expect(!form.has(.emptyName, .invalidHost))
        #expect(screen.form != nil)

        form.port = " 2222 "
        form.user = "deploy"
        form.reconnects = true
        #expect(screen.saveForm())
        #expect(screen.form == nil)
        let saved = fixture.model.remoteHosts.hosts
        #expect(saved.count == 1)
        #expect(saved[0].address == "deploy@api.example.com:2222")
        #expect(saved[0].reconnects)

        // Editing shows the stored values and keeps the identity.
        screen.beginEdit(saved[0])
        let edit = try #require(screen.form)
        #expect(edit.port == "2222")
        edit.port = ""
        edit.name = "Üretim API"
        #expect(screen.saveForm())
        #expect(fixture.model.remoteHosts.hosts.map(\.displayName) == ["Üretim API"])
        #expect(fixture.model.remoteHosts.hosts[0].id == saved[0].id)
        #expect(fixture.model.remoteHosts.hosts[0].port == nil)
    }

    @Test("names of the ssh configuration are offered until a profile connects to them; one click adds one")
    func suggestions() async {
        let (screen, fixture) = screen(configHosts: ["prod", "staging", "db-1"])
        fixture.model.remoteHosts.save(RemoteHost(displayName: "Üretim", host: "prod"))
        await screen.present().value
        #expect(screen.suggestions == ["staging", "db-1"])

        screen.addSuggestion("staging")
        #expect(screen.suggestions == ["db-1"])
        let added = fixture.model.remoteHosts.hosts.last
        #expect(added?.displayName == "staging")
        #expect(added?.host == "staging")
        #expect(added?.sshArguments() == ["staging"], "every setting stays in the ssh configuration")

        // A name a profile already uses as its display name: the form, to choose another.
        fixture.model.remoteHosts.save(RemoteHost(displayName: "db-1", host: "10.0.0.9"))
        screen.addSuggestion("db-1")
        #expect(screen.form?.host == "db-1")
        #expect(screen.form?.issues == [.duplicateName])
    }

    @Test("connecting closes the screen and opens the tab; removing asks first and keeps open tabs")
    func connectAndRemove() async throws {
        let (screen, fixture) = screen()
        var dismissed = 0
        screen.onDismiss = { dismissed += 1 }
        fixture.model.remoteHosts.save(RemoteHost(displayName: "Üretim", host: "prod"))
        let host = fixture.model.remoteHosts.hosts[0]

        await screen.connect(host).value
        #expect(dismissed == 1)
        #expect(fixture.host.specs.map(\.arguments) == [["prod"]])
        #expect(screen.openSessionCount(of: host) == 1)

        screen.beginRemove(host)
        #expect(screen.removal == host)
        #expect(screen.handleKey(.escape))
        #expect(screen.removal == nil)
        #expect(fixture.model.remoteHosts.hosts.count == 1)

        screen.beginRemove(host)
        screen.confirmRemoval()
        #expect(fixture.model.remoteHosts.hosts.isEmpty)
        #expect(fixture.model.sessions.sessions.count == 1, "the open tab stays")
    }

    @Test("esc steps back: form, then the screen; other keys are not the screen's")
    func keys() async {
        let (screen, _) = screen()
        var dismissed = 0
        screen.onDismiss = { dismissed += 1 }
        await screen.present().value
        screen.beginCreate()
        #expect(!screen.handleKey(.return))
        #expect(screen.handleKey(.escape))
        #expect(screen.form == nil)
        #expect(dismissed == 0)
        #expect(screen.handleKey(.escape))
        #expect(dismissed == 1)
    }

    @Test("every problem has a sentence in both languages")
    func issueTexts() {
        let issues: [RemoteHostIssue] = [
            .emptyName, .duplicateName, .emptyHost, .invalidHost, .invalidUser, .invalidPort, .invalidIdentityFile,
            .invalidStartDirectory, .invalidStartCommand,
        ]
        for issue in issues {
            for language in ["en", "tr"] {
                let text = Strings.text(issue.messageKey, language: language)
                #expect(text != issue.messageKey && !text.isEmpty, "\(issue) in \(language)")
            }
        }
    }
}

@Suite("Remote hosts in the palette")
@MainActor
struct RemoteHostPaletteTests {
    @Test("each profile has a command that connects to it, found by its name, its address and \"ssh\"")
    func commands() async throws {
        let fixture = StoreFixture()
        fixture.model.newGroup(named: "g")
        fixture.model.remoteHosts.save(RemoteHost(displayName: "Üretim API", host: "api.example.com", user: "deploy"))
        let host = fixture.model.remoteHosts.hosts[0]
        let palette = PaletteModel(app: fixture.model)
        palette.present(scope: .commands)

        func commandTitles() -> [String] { palette.sections.flatMap(\.rows).map(\.item.title) }
        let title = Strings.format("palette.command.connectRemote", "Üretim API")
        #expect(commandTitles().contains(title))
        #expect(commandTitles().contains(Strings.text("palette.command.remoteHosts")))
        for query in ["uretim", "example.com", "ssh"] {
            palette.setQuery(query)
            #expect(commandTitles().contains(title), "\(query)")
        }

        let item = try #require(palette.sections.flatMap(\.rows).map(\.item).first { $0.title == title })
        #expect(item.action == .command(.connectRemoteHost(host.id)))
        #expect(item.subtitle == "deploy@api.example.com")
        palette.run(item.id)
        #expect(await eventually { fixture.host.specs.count == 1 })
        #expect(fixture.host.specs[0].arguments == ["deploy@api.example.com"])

        var opened = 0
        fixture.model.onOpenRemoteHosts = { opened += 1 }
        palette.present(scope: .commands)
        palette.run("command:palette.command.remoteHosts")
        #expect(opened == 1)
    }
}
