import Foundation
import Testing

@testable import KovanCore

@Suite("ssh command line")
struct SSHCommandLineTests {
    @Test("the destination and the connection options are kept, in order")
    func keepsConnectionOptions() {
        let target = SSHCommandLine.parse(
            ["ssh", "-p", "2222", "-i", "~/.ssh/work", "-J", "bastion", "-4", "-l", "deploy", "build-01"])
        #expect(target?.destination == "build-01")
        #expect(target?.options == ["-p", "2222", "-i", "~/.ssh/work", "-J", "bastion", "-4", "-l", "deploy"])
    }

    @Test("clustered flags and attached values are read like OpenSSH reads them")
    func clusters() {
        let target = SSHCommandLine.parse(["/usr/bin/ssh", "-4Cp2222", "-vv", "dev@host"])
        #expect(target == SSHTarget(destination: "dev@host", options: ["-4", "-C", "-p", "2222"]))
    }

    @Test("forwarding, escape character and logging options are dropped")
    func dropsForwarding() {
        let target = SSHCommandLine.parse(
            [
                "ssh", "-L", "8080:localhost:80", "-R9000:localhost:9000", "-D", "1080", "-A", "-X", "-t",
                "-e", "none", "-E", "/tmp/log", "host",
            ])
        #expect(target == SSHTarget(destination: "host", options: []))
    }

    @Test("-o options that forward, run commands or change the multiplexing role are dropped")
    func filtersConfigOptions() {
        let target = SSHCommandLine.parse(
            [
                "ssh", "-o", "Port=2200", "-o", "LocalForward 8080 localhost:80", "-oControlMaster=yes",
                "-o", "RemoteCommand=tmux attach", "-o", "ProxyJump=bastion", "host",
            ])
        #expect(target?.options == ["-o", "Port=2200", "-o", "ProxyJump=bastion"])
    }

    @Test("a remote command after the destination does not change the destination")
    func remoteCommand() {
        #expect(SSHCommandLine.parse(["ssh", "host", "tail", "-f", "/var/log/x"])?.destination == "host")
        #expect(SSHCommandLine.parse(["ssh", "--", "host"])?.destination == "host")
    }

    @Test(
        "commands that open no remote shell yield no target",
        arguments: [
            ["ssh", "-N", "-L", "1:a:1", "host"], ["ssh", "-W", "a:22", "jump"], ["ssh", "-O", "check", "host"],
            ["ssh", "-G", "host"], ["ssh", "-V"], ["ssh"], ["ssh", "-p"], ["scp", "a", "host:b"],
        ])
    func notAShell(arguments: [String]) {
        #expect(SSHCommandLine.parse(arguments) == nil)
    }

    @Test("the display name drops an ssh:// scheme")
    func displayName() {
        #expect(SSHTarget(destination: "ssh://dev@host:2222").displayName == "dev@host:2222")
        #expect(SSHTarget(destination: "dev@host").displayName == "dev@host")
    }
}

@Suite("Explorer types")
struct ExplorerTypesTests {
    @Test("directories come first, then names in Finder's order")
    func order() {
        let entries = [
            ExplorerEntry(name: "b.txt", kind: .file), ExplorerEntry(name: "Src", kind: .directory),
            ExplorerEntry(name: "a10", kind: .file), ExplorerEntry(name: "a2", kind: .file),
            ExplorerEntry(name: ".env", kind: .file), ExplorerEntry(name: "docs", kind: .directory),
        ]
        #expect(
            entries.sorted(by: ExplorerEntry.explorerOrder).map(\.name)
                == ["docs", "Src", ".env", "a2", "a10", "b.txt"])
    }

    @Test("paths are joined, split and compared without doubled separators")
    func paths() {
        #expect(ExplorerPath.join("/", "etc") == "/etc")
        #expect(ExplorerPath.join("/home/dev", "app") == "/home/dev/app")
        #expect(ExplorerPath.lastComponent("/home/dev/app/") == "app")
        #expect(ExplorerPath.lastComponent("/") == "/")
        #expect(ExplorerPath.isWithin("/a/b/c", "/a/b"))
        #expect(!ExplorerPath.isWithin("/a/bc", "/a/b"))
        #expect(ExplorerPath.shellQuoted("it's here") == "'it'\\''s here'")
    }

    @Test("a location keeps its machine when it moves to a child directory")
    func locations() {
        let remote = ExplorerLocation.remote(SSHTarget(destination: "host"), path: "/srv")
        #expect(remote.appending("app") == .remote(SSHTarget(destination: "host"), path: "/srv/app"))
        #expect(ExplorerLocation.remote(SSHTarget(destination: "host"), path: nil).appending("x") == nil)
        #expect(ExplorerLocation.local(path: "/tmp").appending("x") == .local(path: "/tmp/x"))
        #expect(remote.isRemote && !ExplorerLocation.local(path: "/").isRemote)
    }
}

@Suite("User switches inside ssh")
struct RemoteUserTests {
    @Test("another user replaces the destination's user and drops -l, keeping the other options")
    func replacingUser() {
        let target = SSHTarget(destination: "dev@build-01", options: ["-p", "2222", "-l", "dev", "-i", "k"])
        #expect(
            target.replacingUser("root") == SSHTarget(destination: "root@build-01", options: ["-p", "2222", "-i", "k"]))
        #expect(SSHTarget(destination: "myserver").replacingUser("root").destination == "root@myserver")
        #expect(SSHTarget(destination: "ssh://dev@host:22").replacingUser("root").destination == "ssh://root@host:22")
    }

    @Test("only plain user names are passed on", arguments: ["root", "deploy_1", "a.b-c", "www-data"])
    func validNames(name: String) {
        #expect(SSHTarget.isValidUserName(name))
    }

    @Test(
        "names that could be options or shell syntax are refused",
        arguments: ["", "-oProxy", "a b", "a;b", "$(x)", "~", "ş"])
    func invalidNames(name: String) {
        #expect(!SSHTarget.isValidUserName(name))
    }

    @Test("Debian and RHEL prompt titles give the user and the directory")
    func promptTitles() {
        #expect(
            RemotePrompt.identity(fromTitle: "root@build-01: ~")
                == RemotePromptIdentity(user: "root", host: "build-01", directory: "~root"))
        #expect(RemotePrompt.identity(fromTitle: "dev@build-01: ~/app/src")?.directory == "~dev/app/src")
        #expect(RemotePrompt.identity(fromTitle: "root@web1:/etc/nginx")?.directory == "/etc/nginx")
        #expect(RemotePrompt.identity(fromTitle: "(jail)dev@box: /srv")?.user == "dev")
        #expect(RemotePrompt.identity(fromTitle: "dev@box: ~deploy/x")?.directory == "~deploy/x")
    }

    @Test(
        "titles that are not prompts are ignored",
        arguments: ["vim", "ssh dev@host", "file.txt (~/x) - VIM", "dev@host", "a;b@host: ~", "dev@host: relative", ""])
    func notPrompts(title: String) {
        #expect(RemotePrompt.identity(fromTitle: title) == nil)
    }

    @Test("the parent of a path stops at the root")
    func parent() {
        #expect(ExplorerPath.parent("/srv/app/src") == "/srv/app")
        #expect(ExplorerPath.parent("/srv") == "/")
        #expect(ExplorerPath.parent("/") == "/")
    }

    @Test("a remote location keeps its access when it moves")
    func accessKept() {
        let location = ExplorerLocation.remote(SSHTarget(destination: "h"), path: "/root", access: .sudo(user: "root"))
        #expect(
            location.appending("x")
                == .remote(SSHTarget(destination: "h"), path: "/root/x", access: .sudo(user: "root")))
        #expect(RemoteAccess.direct(user: "root").user == "root")
        #expect(RemoteAccess.login.user == nil)
    }
}
