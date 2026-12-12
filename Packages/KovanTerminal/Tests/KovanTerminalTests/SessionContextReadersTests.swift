import Darwin
import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Listening port scanner")
struct ListeningPortScannerTests {
    /// A TCP socket of this process on the loopback interface, bound to a free port; listening or not.
    private func socket(listening: Bool) throws -> (descriptor: Int32, port: UInt16) {
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(descriptor >= 0)
        // Tests running alongside fork terminals; without this a shell started meanwhile keeps the socket.
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try #require(bound == 0)
        if listening { try #require(listen(descriptor, 1) == 0) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        return (descriptor, UInt16(bigEndian: address.sin_port))
    }

    @Test("a socket this process listens on is found under it; one that only bound is not")
    func ownSockets() throws {
        let listening = try socket(listening: true)
        let bound = try socket(listening: false)
        // Closed once each: a second close would close whatever descriptor a concurrent test got the number for.
        defer { close(bound.descriptor) }
        let ports = ListeningPortScanner.ports(underRoot: getpid())
        #expect(ports.contains(listening.port))
        #expect(!ports.contains(bound.port))
        #expect(ports == ports.sorted() && Set(ports).count == ports.count)

        close(listening.descriptor)
        // This process only: a child forked before the descriptor became close-on-exec may still hold it.
        #expect(!ListeningPortScanner.listeningPorts(of: getpid()).contains(listening.port), "closed, gone")
    }

    @Test("a process that does not exist has no ports")
    func missingProcess() {
        #expect(ListeningPortScanner.listeningPorts(of: -1).isEmpty)
        #expect(ListeningPortScanner.ports(underRoot: 999_999).isEmpty)
    }
}

@Suite("GitHub pull request reader")
struct GitHubPullRequestReaderTests {
    private func parse(_ json: String) -> PullRequestInfo? {
        GitHubPullRequestReader.parse(Data(json.utf8))
    }

    @Test("an open pull request is read; a draft is marked; closed and merged ones are none")
    func states() {
        #expect(
            parse(#"{"number":482,"title":"Ödeme doğrulaması","state":"OPEN","isDraft":false}"#)
                == PullRequestInfo(number: 482, title: "Ödeme doğrulaması", isDraft: false))
        #expect(parse(#"{"number":7,"title":"wip","state":"OPEN","isDraft":true}"#)?.isDraft == true)
        #expect(parse(#"{"number":7,"title":"x","state":"MERGED","isDraft":false}"#) == nil)
        #expect(parse(#"{"number":7,"title":"x","state":"CLOSED"}"#) == nil)
    }

    @Test("what does not fit is none; a title loses its control characters and its length")
    func untrusted() {
        for text in [
            "", "no pull requests found", "[]", #"{"title":"x","state":"OPEN"}"#, #"{"number":0,"state":"OPEN"}"#,
        ] {
            #expect(parse(text) == nil, "\(text)")
        }
        let long = String(repeating: "a", count: 500)
        let info = parse(#"{"number":1,"title":"bad\u001b[31mtitle\#(long)","state":"OPEN"}"#)
        #expect(info?.title.hasPrefix("bad[31mtitle") == true)
        #expect(info?.title.count == GitHubPullRequestReader.titleLimit)
        #expect(info?.isDraft == false, "a missing draft flag is not a draft")
    }

    @Test("gh runs without prompts and with only the GitHub variables Kovan has")
    func environment() {
        let inherited = [
            "GH_TOKEN": "t", "GITHUB_TOKEN": "g", "GH_HOST": "github.example", "AWS_SECRET": "no", "PATH": "/x",
        ]
        let environment = GitHubPullRequestReader.environment(
            inherited: inherited, git: URL(fileURLWithPath: "/opt/tools/bin/git"))
        #expect(environment["GH_PROMPT_DISABLED"] == "1")
        #expect(environment["GH_NO_UPDATE_NOTIFIER"] == "1")
        #expect(environment["GH_TOKEN"] == "t" && environment["GITHUB_TOKEN"] == "g")
        #expect(environment["GH_HOST"] == "github.example")
        #expect(environment["AWS_SECRET"] == nil)
        #expect(environment["PATH"]?.hasPrefix("/opt/tools/bin:") == true, "gh finds the same git")
    }

    @Test("without gh there is never a pull request")
    func noCLI() async {
        #expect(
            await GitHubPullRequestReader(gh: nil).openPullRequest(in: FileManager.default.temporaryDirectory) == nil)
        #expect(!GitHubPullRequestReader.candidates.contains("/usr/bin/gh"))
    }
}

@Suite("Working tree summary")
struct WorkingTreeSummaryTests {
    @Test("numstat lines add up; a binary file counts as a file without lines; junk is skipped")
    func numstat() {
        let root = URL(fileURLWithPath: "/repo")
        let text = "10\t2\tsrc/a.swift\n0\t5\tsrc/b.swift\n-\t-\timg/logo.png\n3\t1\told.txt => new.txt\nnot a line\n\n"
        let summary = GitWorkingTreeReader.summary(numstat: text, root: root)
        #expect(summary == WorkingTreeSummary(root: root, files: 4, additions: 13, deletions: 8))
        #expect(GitWorkingTreeReader.summary(numstat: "", root: root).isClean)
    }

    @Test(
        "the summary of a throwaway repository counts tracked lines and untracked files",
        .enabled(if: GitLocator.find() != nil))
    func repository() async throws {
        let git = try #require(GitLocator.find())
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("kovan-summary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func run(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = git
            process.arguments =
                [
                    "-C", root.path, "-c", "user.name=K", "-c", "user.email=k@example.invalid", "-c",
                    "commit.gpgsign=false",
                ]
                + arguments
            process.environment = ["HOME": root.path, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try run("init", "--quiet")
        try Data("a\nb\nc\n".utf8).write(to: root.appendingPathComponent("tracked.txt"))
        try run("add", "--all")
        try run("commit", "--quiet", "-m", "first")
        try Data("a\nB\nc\nd\n".utf8).write(to: root.appendingPathComponent("tracked.txt"))
        try Data("one\ntwo\n".utf8).write(to: root.appendingPathComponent("new.txt"))

        let summary = try await GitWorkingTreeReader(git: git).summary(of: root).get()
        #expect(summary.files == 2 && summary.untracked == 1)
        #expect(summary.additions == 2 && summary.deletions == 1, "the untracked file's lines are not counted")
        #expect(await GitWorkingTreeReader(git: nil).summary(of: root) == .failure(.gitNotFound))
    }
}
