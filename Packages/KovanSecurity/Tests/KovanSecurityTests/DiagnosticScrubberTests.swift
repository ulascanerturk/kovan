import Testing

@testable import KovanSecurity

@Suite("DiagnosticScrubber")
struct DiagnosticScrubberTests {
    private let scrubber = DiagnosticScrubber(home: "/Users/ada", user: "ada")
    private static let key = "sk-" + "abcdefghijklmnopqrstuvwxyz012345"

    @Test("the home directory becomes ~; where a path leads into the user's folders is not kept")
    func directories() {
        #expect(scrubber.scrub("opened /Users/ada/Projeler/gizli/x.swift") == "opened ~/<path>")
        #expect(scrubber.scrub("home is /Users/ada") == "home is ~")
        #expect(scrubber.scrub("copied from /Users/grace/Desktop/a") == "copied from /Users/<user>")
        #expect(scrubber.scrub("\"/Users/grace\"") == "\"/Users/<user>\"")
        #expect(
            scrubber.scrub("cwd /Volumes/Disk/Development/gizli-proje, branch main")
                == "cwd /Volumes/<path>, branch main")
        #expect(scrubber.scrub("(in ~/Projeler/gizli)") == "(in ~/<path>)")
    }

    @Test("Kovan's own and the system's folders stay readable")
    func knownFolders() {
        let support = "/Users/ada/Library/Application Support/Kovan/kovan.sqlite"
        #expect(scrubber.scrub("db at \(support)") == "db at ~/Library/Application Support/Kovan/kovan.sqlite")
        #expect(
            scrubber.scrub("git at /usr/bin/git, sdk /opt/homebrew/bin") == "git at /usr/bin/git, sdk /opt/homebrew/bin"
        )
        #expect(scrubber.scrub("socket /private/tmp/kovan-1/kovan.sock") == "socket /private/tmp/kovan-1/kovan.sock")
        #expect(scrubber.scrub("took ~/Library") == "took ~/Library")
    }

    @Test("the user's name is taken out as a whole word only")
    func userName() {
        #expect(scrubber.scrub("session of ada started") == "session of <user> started")
        #expect(scrubber.scrub("user=ada, uid 501") == "user=<user>, uid 501")
        #expect(
            scrubber.scrub("adapter loaded; canada; ADA") == "adapter loaded; canada; ADA", "not inside other words")
        // A short name would be found everywhere: it is left alone, its directory still goes.
        let short = DiagnosticScrubber(home: "/Users/al", user: "al")
        #expect(short.scrub("all terminals in /Users/al/x") == "all terminals in ~/<path>")
    }

    @Test("e-mail addresses and secrets are taken out")
    func addressesAndSecrets() {
        #expect(scrubber.scrub("signed in as grace.hopper@example.co.uk today") == "signed in as <email> today")
        #expect(scrubber.scrub("key \(Self.key) end") == "key [REDACTED] end")
        #expect(scrubber.scrub("ANTHROPIC_API_KEY=abc123") == "ANTHROPIC_API_KEY=[REDACTED]")
        #expect(scrubber.scrub("version 2.1.347 @ build 42") == "version 2.1.347 @ build 42", "not an address")
    }

    @Test("scrubbing what was scrubbed changes nothing; plain lines stay as they are")
    func idempotent() {
        let lines = [
            "opened /Users/ada/Projeler/x.swift for ada (ada@example.com) with \(Self.key)",
            "- account 1: claude-code · cloud · hooks installed · CLI 2.1.347",
            "- 12 s ago · session 2 · codex · toolDidRun · shell · ok", "",
        ]
        for line in lines {
            let once = scrubber.scrub(line)
            #expect(scrubber.scrub(once) == once)
        }
        #expect(scrubber.scrub(lines[1]) == lines[1])
        #expect(scrubber.scrub(lines[2]) == lines[2])
        #expect(!scrubber.scrub(lines[0]).contains("ada"))
    }
}
