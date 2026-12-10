import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Local directory reader")
struct LocalDirectoryReaderTests {
    private func makeTree() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-explorer-\(UUID())")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root.appendingPathComponent("src/inner"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        for name in ["README.md", ".env", ".DS_Store", "a10.txt", "a2.txt"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        try fileManager.createSymbolicLink(
            atPath: root.appendingPathComponent("link-to-src").path, withDestinationPath: "src")
        try fileManager.createSymbolicLink(
            atPath: root.appendingPathComponent("dangling").path, withDestinationPath: "nowhere")
        return root
    }

    @Test("entries are sorted directories first, excluded names are left out, links are classified")
    func lists() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let listing = try LocalDirectoryReader.list(root.path)
        #expect(listing.path == root.path)
        #expect(
            listing.entries.map(\.name) == ["link-to-src", "src", ".env", "a2.txt", "a10.txt", "dangling", "README.md"])
        #expect(listing.entries.first { $0.name == "link-to-src" }?.kind == .directory)
        #expect(listing.entries.first { $0.name == "dangling" }?.kind == .symlink)
        #expect(listing.entries.first { $0.name == "README.md" }?.kind == .file)
        #expect(!listing.isTruncated)
    }

    @Test("a missing directory or a file is not found")
    func missing() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: ExplorerError.notFound) { try LocalDirectoryReader.list(root.path + "/nope") }
        #expect(throws: ExplorerError.notFound) { try LocalDirectoryReader.list(root.path + "/README.md") }
    }

    @Test("an unreadable directory is reported as denied")
    func denied() throws {
        let root = try makeTree()
        let locked = root.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        #expect(throws: ExplorerError.permissionDenied) { try LocalDirectoryReader.list(locked.path) }
    }

    @Test("long lists are cut to the maximum and say so")
    func truncation() {
        let entries = (0..<(ExplorerLimits.maximumEntries + 3)).map { ExplorerEntry(name: "f\($0)", kind: .file) }
        let listing = ExplorerLimits.finish(path: "/x", entries: entries)
        #expect(listing.entries.count == ExplorerLimits.maximumEntries)
        #expect(listing.isTruncated)
    }
}

@Suite("Remote directory reader")
struct RemoteDirectoryReaderTests {
    @Test("Kovan's options come before the user's, the destination after --, the remote side runs sh -s")
    func arguments() throws {
        let target = SSHTarget(destination: "dev@build-01", options: ["-p", "2222", "-o", "BatchMode=no"])
        let arguments = try #require(RemoteDirectoryReader.arguments(for: target))
        let batch = arguments.firstIndex(of: "BatchMode=yes")
        let userBatch = arguments.firstIndex(of: "BatchMode=no")
        #expect(batch != nil && userBatch != nil && batch! < userBatch!)
        #expect(arguments.suffix(3) == ["--", "dev@build-01", "sh -s"])
        for option in ["ControlMaster=no", "ClearAllForwardings=yes", "RequestTTY=no", "PermitLocalCommand=no"] {
            #expect(arguments.contains(option))
        }
    }

    @Test("the script runs in a POSIX shell and lists a quoted path or the home directory")
    func script() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kovan remote 'q' \(UUID())")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("dir"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("file one"))
        try Data().write(to: root.appendingPathComponent(".hidden"))
        try FileManager.default.createSymbolicLink(
            atPath: root.appendingPathComponent("dangling").path, withDestinationPath: "nowhere")
        defer { try? FileManager.default.removeItem(at: root) }

        let listing = try RemoteDirectoryReader.parse(runScript(path: root.path).output, truncated: false)
        #expect(listing.path == root.resolvingSymlinksInPath().path || listing.path == root.path)
        #expect(listing.entries.map(\.name) == ["dir", ".hidden", "dangling", "file one"])
        #expect(listing.entries.map(\.kind) == [.directory, .file, .symlink, .file])

        #expect(runScript(path: root.path + "/missing").status == RemoteDirectoryReader.notFoundStatus)
        let home = try RemoteDirectoryReader.parse(runScript(path: nil).output, truncated: false)
        #expect(home.path.hasPrefix("/"))
        #expect(home.user == NSUserName())
    }

    @Test("text a remote rc file printed before the marker is skipped; unknown records are ignored")
    func parsesNoisyOutput() throws {
        var output = Data("Welcome to build-01\n".utf8)
        for record in ["KOVAN-LIST-1", "dev", "/srv/app", "dsrc", "fpackage.json", "x???", "lbin", ""] {
            output.append(Data(record.utf8))
            output.append(0)
        }
        let listing = try RemoteDirectoryReader.parse(output, truncated: false)
        #expect(listing.path == "/srv/app")
        #expect(
            listing.entries == [
                ExplorerEntry(name: "src", kind: .directory), ExplorerEntry(name: "bin", kind: .symlink),
                ExplorerEntry(name: "package.json", kind: .file),
            ])
        #expect(throws: ExplorerError.failed("unexpected output")) {
            try RemoteDirectoryReader.parse(Data("no marker".utf8), truncated: false)
        }
    }

    @Test("~, ~/x and ~user/x resolve on the remote side; an unknown or unsafe user is not found")
    func tildePaths() throws {
        let user = NSUserName()
        let home = try RemoteDirectoryReader.parse(runScript(path: nil).output, truncated: false).path
        let tilde = try RemoteDirectoryReader.parse(runScript(path: "~").output, truncated: false)
        #expect(tilde.path == home)
        let named = try RemoteDirectoryReader.parse(runScript(path: "~\(user)").output, truncated: false)
        #expect(named.path == home)
        #expect(runScript(path: "~kovan-no-such-user-\(UUID().uuidString.prefix(6))").status == 12)
        #expect(runScript(path: "~$(touch /tmp/kovan-pwn)").status == 12)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/kovan-pwn"))
    }

    @Test("sudo runs the script as the user with that user's home; direct logs in as the user")
    func accessArguments() throws {
        let target = SSHTarget(destination: "dev@build-01", options: ["-p", "2222", "-l", "dev"])
        let sudo = try #require(RemoteDirectoryReader.arguments(for: target, access: .sudo(user: "root")))
        #expect(sudo.suffix(3) == ["--", "dev@build-01", "sudo -n -H -u root sh -s"])
        let direct = try #require(RemoteDirectoryReader.arguments(for: target, access: .direct(user: "root")))
        #expect(direct.suffix(3) == ["--", "root@build-01", "sh -s"])
        #expect(!direct.contains("-l"))
        #expect(RemoteDirectoryReader.arguments(for: target, access: .sudo(user: "root; rm -rf /")) == nil)
    }

    @Test("a refused sudo or a refused login as the other user is an elevation failure")
    func elevationFailures() {
        let sudo = Data("sudo: a password is required\n".utf8)
        #expect(
            RemoteDirectoryReader.failure(status: 1, standardError: sudo, access: .sudo(user: "root"))
                == .elevationFailed("sudo: a password is required"))
        let denied = Data("root@host: Permission denied (publickey).\n".utf8)
        #expect(
            RemoteDirectoryReader.failure(status: 255, standardError: denied, access: .direct(user: "root"))
                == .elevationFailed("root@host: Permission denied (publickey)."))
        // ssh's own failure under sudo is still a connection failure.
        let refused = Data("ssh: connect to host x port 22: Connection refused\n".utf8)
        #expect(
            RemoteDirectoryReader.failure(status: 255, standardError: refused, access: .sudo(user: "root"))
                == .connectionFailed("ssh: connect to host x port 22: Connection refused"))
    }

    @Test("a cut stream drops its last, possibly partial record and is marked truncated")
    func truncatedOutput() throws {
        var output = Data()
        for record in ["KOVAN-LIST-1", "dev", "/srv", "fa", "fbro"] {
            output.append(Data(record.utf8))
            output.append(0)
        }
        let listing = try RemoteDirectoryReader.parse(output.dropLast(), truncated: true)
        #expect(listing.entries.map(\.name) == ["a"])
        #expect(listing.isTruncated)
    }

    @Test("exit statuses and ssh's messages map to explorer errors")
    func failures() {
        #expect(RemoteDirectoryReader.failure(status: 12, standardError: Data()) == .notFound)
        #expect(RemoteDirectoryReader.failure(status: 13, standardError: Data()) == .permissionDenied)
        #expect(
            RemoteDirectoryReader.failure(
                status: 255, standardError: Data("dev@host: Permission denied (publickey,password).\n".utf8))
                == .authenticationRequired)
        #expect(
            RemoteDirectoryReader.failure(
                status: 255, standardError: Data("ssh: connect to host x port 22: Connection refused\n".utf8))
                == .connectionFailed("ssh: connect to host x port 22: Connection refused"))
    }

    /// Runs the listing script locally with `/bin/sh`, as `sh -s` would on the remote side.
    private func runScript(path: String?) -> (status: Int32, output: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-s"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try? process.run()
        try? input.fileHandleForWriting.write(contentsOf: Data(RemoteDirectoryReader.script(path: path).utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}

@Suite("Bounded process")
struct BoundedProcessTests {
    @Test("output beyond the limit stops the process and is reported as truncated")
    func outputLimit() async throws {
        let outcome = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: "/usr/bin/yes"), arguments: [], input: Data(),
            timeout: .seconds(5), outputLimit: 1000)
        #expect(outcome.truncated)
        #expect(outcome.standardOutput.count == 1000)
        #expect(!outcome.timedOut)
    }

    @Test("a process that takes too long is stopped")
    func timeout() async throws {
        let outcome = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], input: Data(),
            timeout: .milliseconds(200), outputLimit: 1000)
        #expect(outcome.timedOut)
    }

    @Test("input is delivered and output read to the end")
    func roundTrip() async throws {
        let outcome = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: "/bin/cat"), arguments: [], input: Data("merhaba".utf8),
            timeout: .seconds(5), outputLimit: 1000)
        #expect(outcome.status == 0)
        #expect(String(bytes: outcome.standardOutput, encoding: .utf8) == "merhaba")
    }
}
