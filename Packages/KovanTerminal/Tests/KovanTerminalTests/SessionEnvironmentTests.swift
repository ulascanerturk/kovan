import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Session environment")
struct SessionEnvironmentTests {
    private let link = SessionLink(
        sessionID: UUID(uuidString: "7E0C1D2A-0000-4000-8000-000000000001")!,
        token: "token-value",
        socketPath: "/tmp/kovan-test/kovan.sock",
        hookPath: "/tmp/kovan-test/kovan-hook"
    )

    @Test("terminal identity and the session link are set")
    func identityAndLink() {
        let environment = SessionEnvironment.make(inherited: ["LANG": "tr_TR.UTF-8"], link: link, appVersion: "0.1.0")

        #expect(environment["TERM"] == "xterm-256color")
        #expect(environment["COLORTERM"] == "truecolor")
        #expect(environment["TERM_PROGRAM"] == "Kovan")
        #expect(environment["TERM_PROGRAM_VERSION"] == "0.1.0")
        #expect(environment["KOVAN_SESSION_ID"] == "7E0C1D2A-0000-4000-8000-000000000001")
        #expect(environment["KOVAN_TOKEN"] == "token-value")
        #expect(environment["KOVAN_SOCKET"] == "/tmp/kovan-test/kovan.sock")
        #expect(environment["KOVAN_HOOK"] == "/tmp/kovan-test/kovan-hook")
        #expect(environment["LANG"] == "tr_TR.UTF-8")
    }

    @Test("without a link no Kovan variable is set, and stale ones from the parent are dropped")
    func noLink() {
        let inherited = [
            "KOVAN_TOKEN": "stale", "KOVAN_SESSION_ID": "stale", "ITERM_SESSION_ID": "w0t0p0",
            "TERM_SESSION_ID": "abc", "PATH": "/usr/bin",
        ]
        let environment = SessionEnvironment.make(inherited: inherited, link: nil, appVersion: "0.1.0")

        #expect(environment.keys.filter { $0.hasPrefix("KOVAN_") }.isEmpty)
        #expect(environment["ITERM_SESSION_ID"] == nil)
        #expect(environment["TERM_SESSION_ID"] == nil)
        #expect(environment["PATH"] == "/usr/bin")
    }

    @Test("the kovan CLI: its path, and its directory at the end of the search path, once")
    func cli() {
        var withCLI = link
        withCLI.cliPath = "/Applications/Kovan.app/Contents/Helpers/bin/kovan"
        let environment = SessionEnvironment.make(
            inherited: ["PATH": "/opt/homebrew/bin:/usr/bin"], link: withCLI, appVersion: "0.1.0")
        #expect(environment["KOVAN_CLI"] == "/Applications/Kovan.app/Contents/Helpers/bin/kovan")
        #expect(environment["PATH"] == "/opt/homebrew/bin:/usr/bin:/Applications/Kovan.app/Contents/Helpers/bin")

        let again = SessionEnvironment.appending(directory: "/x/bin", to: "/usr/bin:/x/bin")
        #expect(again == "/usr/bin:/x/bin")
        #expect(SessionEnvironment.appending(directory: "/x/bin", to: nil) == "/usr/bin:/bin:/usr/sbin:/sbin:/x/bin")

        let without = SessionEnvironment.make(inherited: ["PATH": "/usr/bin"], link: link, appVersion: "0.1.0")
        #expect(without["KOVAN_CLI"] == nil)
        #expect(without["PATH"] == "/usr/bin")
    }

    @Test("a missing LANG falls back to a UTF-8 locale")
    func languageFallback() {
        let environment = SessionEnvironment.make(inherited: [:], link: nil, appVersion: "0.1.0")
        #expect(environment["LANG"]?.hasSuffix(".UTF-8") == true)
        #expect(SessionEnvironment.defaultLanguage(locale: Locale(identifier: "tr_TR")) == "tr_TR.UTF-8")
        #expect(SessionEnvironment.defaultLanguage(locale: Locale(identifier: "")) == "en_US.UTF-8")
    }

    @Test("profile overrides win and never reach this process's own environment")
    func overrides() {
        let overrides = ["CLAUDE_CONFIG_DIR": "/tmp/kovan-test/profile", "TERM": "xterm-kovan", "API_KEY": "secret"]
        let environment = SessionEnvironment.make(inherited: [:], link: link, appVersion: "0.1.0", overrides: overrides)

        #expect(environment["CLAUDE_CONFIG_DIR"] == "/tmp/kovan-test/profile")
        #expect(environment["TERM"] == "xterm-kovan")
        #expect(environment["API_KEY"] == "secret")
        #expect(ProcessInfo.processInfo.environment["API_KEY"] == nil)
    }

    @Test("tokens are 128 random bits in base64url without padding")
    func tokens() {
        let tokens = (0..<64).map { _ in SessionLink.makeToken() }
        #expect(Set(tokens).count == tokens.count)
        for token in tokens {
            #expect(token.count == 22)
            #expect(token.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        }
    }

    @Test("the login shell starts in login mode")
    func loginShell() {
        let spec = LoginShell.spawnSpec(workingDirectory: URL(fileURLWithPath: "/tmp"), environment: [:])
        #expect(spec.executable.hasPrefix("/"))
        #expect(spec.argv0?.hasPrefix("-") == true)
        #expect(spec.argv0?.dropFirst() == Substring(URL(fileURLWithPath: spec.executable).lastPathComponent))
    }
}
