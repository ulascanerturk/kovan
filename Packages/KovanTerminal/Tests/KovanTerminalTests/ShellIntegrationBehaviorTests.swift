import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

/// Real shells on real PTYs. `HOME` (and `ZDOTDIR`) always point at scratch directories, so the developer's own
/// startup files are never read.
@Suite("Shell integration: behaviour", .serialized)
struct ShellIntegrationBehaviorTests {
    private static let expectedCycle = ["A", "B", "C", "D;0", "A", "B", "C", "D;1", "A", "B", "C", "D;0", "A", "B"]

    // MARK: zsh

    @Test("zsh: marks for true, false and cd, with the new directory as OSC 7", arguments: [nil, "-zsh"] as [String?])
    func zshMarks(argv0: String?) async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        try scratch.write("home/.zshrc", "PS1='[%?]$ '\n")
        try FileManager.default.createDirectory(at: scratch.file("home/sp ace é"), withIntermediateDirectories: false)
        let shell = try await ShellRun(
            executable: "/bin/zsh", argv0: argv0, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("true", expectingPrompt: 2))
        #expect(await shell.run("false", expectingPrompt: 3))
        #expect(await shell.run("cd /tmp", expectingPrompt: 4))
        await shell.finish()

        #expect(Array(shell.marks.prefix(Self.expectedCycle.count)) == Self.expectedCycle)
        let directories = OSCMark.parse(shell.recorder.text).filter { $0.code == 7 }.map(\.payload)
        #expect(directories.count >= 4)
        #expect(directories.last?.hasPrefix("file://") == true)
        #expect(directories.last?.hasSuffix("/tmp") == true)
        let titles = OSCMark.parse(shell.recorder.text).filter { $0.code == 2 }.map(\.payload)
        #expect(titles.contains("cd /tmp") && titles.contains("false"))
        // $? reaches the user's prompt: it was 1 after `false`.
        #expect(shell.recorder.text.contains("[1]$ "))
    }

    @Test("zsh: the working directory is percent-encoded byte by byte")
    func zshEncodesDirectory() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        try scratch.write("home/.zshrc", "")
        try FileManager.default.createDirectory(at: scratch.file("home/sp ace é"), withIntermediateDirectories: false)
        let shell = try await ShellRun(
            executable: "/bin/zsh", argv0: nil, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("cd 'sp ace é'", expectingPrompt: 2))
        await shell.finish()

        let last = OSCMark.parse(shell.recorder.text).last { $0.code == 7 }?.payload
        #expect(last?.hasSuffix("/sp%20ace%20%C3%A9") == true)
    }

    @Test("zsh: the user's own files run in order with the user's ZDOTDIR, and their hooks keep working")
    func zshUserFiles() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let user = scratch.file("userzsh")
        let log = scratch.file("log").path
        for name in ["zshenv", "zprofile", "zshrc", "zlogin"] {
            try scratch.write("userzsh/.\(name)", "print -r -- \"\(name) ZDOTDIR=$ZDOTDIR\" >> '\(log)'\n")
        }
        try scratch.write(
            "userzsh/.zshrc",
            """
            print -r -- "zshrc ZDOTDIR=$ZDOTDIR HISTFILE=$HISTFILE" >> '\(log)'
            mypre() { print -r -- "precmd" >> '\(log)' }
            precmd_functions+=(mypre)
            mypreexec() { print -r -- "preexec $1" >> '\(log)' }
            preexec_functions+=(mypreexec)
            """)
        let shell = try await ShellRun(
            executable: "/bin/zsh", argv0: "-zsh", home: scratch.file("home"), support: scratch.file("support"),
            environment: ["ZDOTDIR": user.path])

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("true", expectingPrompt: 2))
        #expect(await shell.run("print -r -- RESTORED=$ZDOTDIR", expectingPrompt: 3))
        await shell.finish()

        let lines = scratch.read("log").split(separator: "\n").map(String.init)
        #expect(
            Array(lines.prefix(5)) == [
                "zshenv ZDOTDIR=\(user.path)", "zprofile ZDOTDIR=\(user.path)",
                "zshrc ZDOTDIR=\(user.path) HISTFILE=\(user.path)/.zsh_history", "zlogin ZDOTDIR=\(user.path)",
                "precmd",
            ], "\(lines)")
        #expect(lines.contains("preexec true"))
        #expect(shell.recorder.text.contains("RESTORED=\(user.path)"))
        // The user's code never sees Kovan's stub directory.
        #expect(!scratch.read("log").contains("shell-integration"))
    }

    @Test("zsh without a ZDOTDIR: files come from HOME and ZDOTDIR is unset again for the user")
    func zshHomeFiles() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let log = scratch.file("log").path
        try scratch.write("home/.zshenv", "print -r -- \"zshenv\" >> '\(log)'\n")
        try scratch.write("home/.zshrc", "print -r -- \"zshrc ${ZDOTDIR-unset}\" >> '\(log)'\n")
        let shell = try await ShellRun(
            executable: "/bin/zsh", argv0: nil, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("print -r -- AFTER=${ZDOTDIR-unset}", expectingPrompt: 2))
        await shell.finish()

        #expect(scratch.read("log") == "zshenv\nzshrc unset\n")
        #expect(shell.recorder.text.contains("AFTER=unset"))
    }

    @Test("zsh: a prompt theme that rewrites PS1 every time cannot drop the end mark")
    func zshThemeRewritesPrompt() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        try scratch.write("home/.zshrc", "themed() { PS1='themed> ' }\nprecmd_functions+=(themed)\n")
        let shell = try await ShellRun(
            executable: "/bin/zsh", argv0: nil, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("false", expectingPrompt: 2))
        await shell.finish()
        #expect(Array(shell.marks.prefix(6)) == ["A", "B", "C", "D;1", "A", "B"])
    }

    @Test("zsh: a non-interactive login shell runs the user's zshenv, zprofile and zlogin and ends with their ZDOTDIR")
    func zshNonInteractiveLogin() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let user = scratch.file("userzsh")
        let log = scratch.file("log").path
        for name in ["zshenv", "zprofile", "zlogin"] {
            try scratch.write("userzsh/.\(name)", "print -r -- \"\(name)\" >> '\(log)'\n")
        }
        let support = scratch.file("support")
        var spec = PTYFixture.spec(
            "/bin/zsh", ["-l", "-c", "print -r -- FINAL=$ZDOTDIR >> '\(log)'"],
            environment: PTYFixture.environment.merging(["HOME": scratch.file("home").path, "ZDOTDIR": user.path]) {
                $1
            })
        spec = try ShellIntegration.prepare(spec: spec, shell: "/bin/zsh", supportDirectory: support)
        let host = PTYHost()
        let recorder = PTYRecorder()
        _ = try await PTYFixture.spawn(host, spec, recorder)

        #expect(await recorder.waitForExit() == .exited(code: 0))
        #expect(scratch.read("log") == "zshenv\nzprofile\nzlogin\nFINAL=\(user.path)\n")
    }

    @Test("zsh: inert when TERM_PROGRAM is not Kovan or the opt-out is set", arguments: ["unset", "optout"])
    func zshInert(variant: String) async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        try scratch.write("home/.zshrc", "PS1='ready> '\n")
        let shell = try await ShellRun(
            executable: "/bin/zsh", argv0: nil, home: scratch.file("home"), support: scratch.file("support"),
            environment: variant == "optout" ? ["KOVAN_SHELL_INTEGRATION": "0"] : [:],
            removing: variant == "unset" ? ["TERM_PROGRAM"] : [])

        #expect(await shell.waitForOutput(containing: "ready> "))
        shell.handle.write(Array("true\n".utf8))
        #expect(await shell.recorder.wait { $0.text.components(separatedBy: "ready> ").count >= 3 })
        await shell.finish()
        #expect(OSCMark.parse(shell.recorder.text).filter { [7, 133].contains($0.code) }.isEmpty)
    }

    // MARK: bash

    @Test(
        "bash: marks for true, false and cd, with the new directory as OSC 7", arguments: [nil, "-bash"] as [String?])
    func bashMarks(argv0: String?) async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        // A login shell reads the profile (which loads .bashrc, like most real setups); the other reads .bashrc.
        try scratch.write("home/.bashrc", "PS1='[$?]$ '\n")
        try scratch.write("home/.bash_profile", "[ -r \"$HOME/.bashrc\" ] && . \"$HOME/.bashrc\"\n")
        let shell = try await ShellRun(
            executable: "/bin/bash", argv0: argv0, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("true", expectingPrompt: 2))
        #expect(await shell.run("false", expectingPrompt: 3))
        #expect(await shell.run("cd /tmp", expectingPrompt: 4))
        #expect(await shell.run("echo status=$?", expectingPrompt: 5))
        await shell.finish()

        #expect(Array(shell.marks.prefix(Self.expectedCycle.count)) == Self.expectedCycle)
        let directories = OSCMark.parse(shell.recorder.text).filter { $0.code == 7 }.map(\.payload)
        #expect(directories.last?.hasSuffix("/tmp") == true)
        let titles = OSCMark.parse(shell.recorder.text).filter { $0.code == 2 }.map(\.payload)
        #expect(titles.contains("false") && titles.contains("cd /tmp"))
        #expect(shell.recorder.text.contains("[1]$ "))
        // `$?` seen by a command is the previous command's, although the DEBUG trap ran in between.
        #expect(shell.recorder.text.contains("status=0"))
    }

    @Test("bash: a login shell reads the profile in the login order, a plain one reads .bashrc")
    func bashStartupFiles() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let log = scratch.file("log").path
        try scratch.write("home/.bash_profile", "echo profile >> '\(log)'\n")
        try scratch.write("home/.profile", "echo wrong-profile >> '\(log)'\n")
        try scratch.write("home/.bashrc", "echo bashrc >> '\(log)'\n")

        let login = try await ShellRun(
            executable: "/bin/bash", argv0: "-bash", home: scratch.file("home"), support: scratch.file("support"))
        #expect(await login.waitForPrompts(1))
        await login.finish()
        #expect(scratch.read("log") == "profile\n")

        try? FileManager.default.removeItem(atPath: log)
        let plain = try await ShellRun(
            executable: "/bin/bash", argv0: nil, home: scratch.file("home"), support: scratch.file("support"))
        #expect(await plain.waitForPrompts(1))
        await plain.finish()
        #expect(scratch.read("log") == "bashrc\n")
    }

    @Test("bash: PROMPT_COMMAND (a string ending in `;`) and an existing DEBUG trap keep working")
    func bashUserHooks() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let log = scratch.file("log").path
        try scratch.write(
            "home/.bashrc",
            """
            PS1='$ '
            PROMPT_COMMAND="echo prompt-command >> '\(log)';"
            trap "echo user-trap >> '\(log)'" DEBUG
            """)
        let shell = try await ShellRun(
            executable: "/bin/bash", argv0: nil, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("true", expectingPrompt: 2))
        await shell.finish()

        let lines = scratch.read("log").split(separator: "\n")
        #expect(lines.contains("prompt-command"))
        #expect(lines.contains("user-trap"))
        #expect(Array(shell.marks.prefix(6)) == ["A", "B", "C", "D;0", "A", "B"])
    }

    @Test("bash: an empty line at the prompt reports no command and the directory is percent-encoded")
    func bashEmptyLineAndEncoding() async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        try scratch.write("home/.bashrc", "PS1='$ '\n")
        try FileManager.default.createDirectory(at: scratch.file("home/sp ace é"), withIntermediateDirectories: false)
        let shell = try await ShellRun(
            executable: "/bin/bash", argv0: nil, home: scratch.file("home"), support: scratch.file("support"))

        #expect(await shell.waitForPrompts(1))
        #expect(await shell.run("", expectingPrompt: 2))
        #expect(await shell.run("cd 'sp ace é'", expectingPrompt: 3))
        await shell.finish()

        #expect(Array(shell.marks.prefix(7)) == ["A", "B", "A", "B", "C", "D;0", "A"])
        let last = OSCMark.parse(shell.recorder.text).last { $0.code == 7 }?.payload
        #expect(last?.hasSuffix("/sp%20ace%20%C3%A9") == true)
    }

    @Test("bash: inert when TERM_PROGRAM is not Kovan or the opt-out is set", arguments: ["unset", "optout"])
    func bashInert(variant: String) async throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        try scratch.write("home/.bashrc", "PS1='ready> '\n")
        let shell = try await ShellRun(
            executable: "/bin/bash", argv0: nil, home: scratch.file("home"), support: scratch.file("support"),
            environment: variant == "optout" ? ["KOVAN_SHELL_INTEGRATION": "0"] : [:],
            removing: variant == "unset" ? ["TERM_PROGRAM"] : [])

        #expect(await shell.waitForOutput(containing: "ready> "))
        shell.handle.write(Array("true\n".utf8))
        #expect(await shell.recorder.wait { $0.text.components(separatedBy: "ready> ").count >= 3 })
        await shell.finish()
        #expect(OSCMark.parse(shell.recorder.text).filter { [7, 133].contains($0.code) }.isEmpty)
    }
}
