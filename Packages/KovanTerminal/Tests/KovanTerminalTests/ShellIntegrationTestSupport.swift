import Foundation
import KovanCore

@testable import KovanTerminal

/// One OSC sequence found in raw terminal output.
struct OSCMark: Equatable, CustomStringConvertible {
    var code: Int
    var payload: String

    var description: String { "\(code);\(payload)" }

    /// Every OSC sequence in `text`, in order, whether it ends with BEL or ST.
    static func parse(_ text: String) -> [OSCMark] {
        // swiftlint:disable:next force_try
        let expression = try! NSRegularExpression(pattern: "\u{1B}\\](\\d+);([^\u{07}\u{1B}]*)(?:\u{07}|\u{1B}\\\\)")
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            guard let code = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
                let payload = Range(match.range(at: 2), in: text).map({ String(text[$0]) })
            else { return nil }
            return OSCMark(code: code, payload: payload)
        }
    }

    /// The OSC 133 payloads of `text`: `A`, `B`, `C`, `D;0`, ...
    static func shellMarks(_ text: String) -> [String] {
        parse(text).filter { $0.code == 133 }.map(\.payload)
    }
}

/// A scratch directory below the system temporary directory, removed by `remove()`.
struct ScratchDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    func write(_ name: String, _ content: String) throws {
        try FileManager.default.createDirectory(
            at: file(name).deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: file(name), atomically: true, encoding: .utf8)
    }

    func read(_ name: String) -> String {
        (try? String(contentsOf: file(name), encoding: .utf8)) ?? ""
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Runs a real interactive shell, prepared by `ShellIntegration`, and feeds it commands.
struct ShellRun {
    let host = PTYHost()
    let recorder = PTYRecorder()
    let handle: PTYHandle

    /// Starts `executable` with the isolated `home`, the integration from `support` and `extra` variables.
    init(
        executable: String,
        argv0: String?,
        home: URL,
        support: URL,
        environment extra: [String: String] = [:],
        removing removed: [String] = [],
        prepare: Bool = true
    ) async throws {
        var environment = PTYFixture.environment
        environment["HOME"] = home.path
        environment["TERM_PROGRAM"] = "Kovan"
        environment.merge(extra) { _, new in new }
        for key in removed { environment[key] = nil }
        var spec = PTYFixture.spec(executable, argv0: argv0, environment: environment)
        spec.workingDirectory = home
        if prepare {
            spec = try ShellIntegration.prepare(spec: spec, shell: executable, supportDirectory: support)
        }
        handle = try await PTYFixture.spawn(host, spec, recorder)
    }

    var marks: [String] { OSCMark.shellMarks(recorder.text) }

    /// Waits until the shell has drawn `count` prompts (OSC 133 B marks).
    func waitForPrompts(_ count: Int) async -> Bool {
        await recorder.wait { OSCMark.shellMarks($0.text).filter { $0 == "B" }.count >= count }
    }

    /// Waits for the first prompt, which can appear without Kovan's marks when the integration is inert.
    func waitForOutput(containing text: String) async -> Bool {
        await recorder.wait { $0.text.contains(text) }
    }

    /// Types a command line and waits until the next prompt has been drawn.
    func run(_ command: String, expectingPrompt count: Int) async -> Bool {
        handle.write(Array((command + "\n").utf8))
        return await waitForPrompts(count)
    }

    /// Ends the shell and waits until it has gone.
    func finish() async {
        handle.write(Array("exit\n".utf8))
        _ = await recorder.waitForExit(timeout: .seconds(3))
        await host.terminate(handle, grace: .milliseconds(300))
    }
}
