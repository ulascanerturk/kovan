import Foundation
import KovanCore
import Testing
import os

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

    /// The locales a test pretends the system has.
    private static let shipped: Set<String> = ["en_US.UTF-8", "tr_TR.UTF-8", "de_DE.UTF-8", "pt_BR.UTF-8", "C"]

    @Test("a missing LANG falls back to a UTF-8 locale the system has")
    func languageFallback() {
        let environment = SessionEnvironment.make(inherited: [:], link: nil, appVersion: "0.1.0")
        #expect(environment["LANG"]?.hasSuffix(".UTF-8") == true)
        #expect(environment["LANG"].map(SessionEnvironment.isInstalledLocale) == true)
    }

    @Test(
        "the default LANG is the system's language and region, the language alone, or en_US — whichever exists",
        arguments: [
            ("tr_TR", "tr_TR.UTF-8"),  // language and region ship together
            ("en_TR", "en_US.UTF-8"),  // English in Türkiye: no en_TR, the language's own region
            ("de_TR", "de_DE.UTF-8"),
            ("pt_TR", "pt_BR.UTF-8"),
            ("ku_TR", "en_US.UTF-8"),  // neither the pair nor the language's own region ships
            ("en", "en_US.UTF-8"),  // no region at all
            ("", "en_US.UTF-8"),  // no language at all
        ])
    func defaultLanguage(identifier: String, expected: String) {
        let language = SessionEnvironment.defaultLanguage(
            locale: Locale(identifier: identifier), isInstalled: Self.shipped.contains)
        #expect(language == expected)
    }

    @Test("an inherited LANG stays when the system has it and is replaced when it does not")
    func inheritedLanguage() {
        let english = Locale(identifier: "en_TR")
        func language(_ inherited: String?) -> String {
            SessionEnvironment.language(inherited: inherited, locale: english, isInstalled: Self.shipped.contains)
        }
        #expect(language("tr_TR.UTF-8") == "tr_TR.UTF-8")
        #expect(language("C") == "C")
        #expect(language("en_TR.UTF-8") == "en_US.UTF-8")
        #expect(language("") == "en_US.UTF-8")
        #expect(language(nil) == "en_US.UTF-8")

        let environment = SessionEnvironment.make(inherited: ["LANG": "en_TR.UTF-8"], link: nil, appVersion: "0.1.0")
        #expect(environment["LANG"] != "en_TR.UTF-8")
    }

    @Test("the C library knows the locales macOS ships and rejects a language and region it has no data for")
    func installedLocales() {
        #expect(SessionEnvironment.isInstalledLocale("en_US.UTF-8"))
        #expect(SessionEnvironment.isInstalledLocale("tr_TR.UTF-8"))
        #expect(!SessionEnvironment.isInstalledLocale("en_TR.UTF-8"))
        #expect(!SessionEnvironment.isInstalledLocale(""))
    }

    @Test("locales are checked from several threads at once without the C library loading two together")
    func concurrentLocaleChecks() async {
        // Without the lock these 400 loads corrupt the heap and the process dies (20 of 20 runs). Four
        // threads of their own and ten locales: the loads are short and no thread of a shared pool waits
        // on the lock, so tests that measure time beside this one are not held up.
        let names = [
            "en_US.UTF-8", "tr_TR.UTF-8", "de_DE.UTF-8", "fr_FR.UTF-8", "ja_JP.UTF-8",
            "es_ES.UTF-8", "it_IT.UTF-8", "pt_BR.UTF-8", "ru_RU.UTF-8", "en_TR.UTF-8",
        ]
        let installed = OSAllocatedUnfairLock(initialState: 0)
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<4 {
                group.addTask {
                    await withCheckedContinuation { continuation in
                        let thread = Thread {
                            for round in 0..<100 {
                                let name = names[(round + worker) % names.count]
                                if SessionEnvironment.isInstalledLocale(name) { installed.withLock { $0 += 1 } }
                            }
                            continuation.resume()
                        }
                        thread.start()
                    }
                }
            }
        }
        // Nine of the ten exist; en_TR does not.
        #expect(installed.withLock { $0 } == 360)
    }

    @Test(
        "a program started with the default LANG reads and writes UTF-8",
        arguments: ["en_TR", "tr_TR", "de_CH", "ja_TR", ""])
    func childCharacterSet(identifier: String) async throws {
        let language = SessionEnvironment.defaultLanguage(locale: Locale(identifier: identifier))
        // Not Foundation's `Process`: beside the PTY tests its `waitUntilExit` holds a pool thread for seconds.
        let outcome = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: "/usr/bin/locale"), arguments: ["charmap"], input: Data(),
            timeout: .seconds(10), outputLimit: 1024, environment: ["PATH": "/usr/bin:/bin", "LANG": language])

        let characterSet = String(bytes: outcome.standardOutput, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(characterSet == "UTF-8", "LANG=\(language)")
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
