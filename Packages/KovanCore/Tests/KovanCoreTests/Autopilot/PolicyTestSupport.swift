import Foundation
import Testing

@testable import KovanCore

/// A fake file system for the evaluator: symbolic links and file digests from a scenario.
/// Links resolve component by component like the system does (a `..` after a link is taken in the link's
/// target); a path that is not a link canonicalises to itself.
final class FakeDisk: @unchecked Sendable {
    // Safe: the maps are immutable after init; the counters are guarded by `lock`.
    private let symlinks: [String: String]
    private let digests: [String: String]
    private let directories: Set<String>
    private let missing: Set<String>
    private let files: Set<String>
    private let existsByDefault: Bool
    let home: String
    private let lock = NSLock()
    private var canonicalCalls = 0
    private var digestCalls = 0

    /// `directories` are canonical paths of directories, `missing` canonical paths that do not exist; every
    /// other path is an existing file, unless `existsByDefault` is false: then it does not exist, except the listed
    /// `files` (existing files that have no digest).
    init(
        symlinks: [String: String] = [:], digests: [String: String] = [:], directories: [String] = [],
        missing: [String] = [], files: [String] = [], existsByDefault: Bool = true, home: String = "/Users/tester"
    ) {
        self.files = Set(files)
        self.existsByDefault = existsByDefault
        self.symlinks = symlinks
        self.digests = digests
        self.directories = Set(directories)
        self.missing = Set(missing)
        self.home = home
    }

    var callCounts: (canonical: Int, digest: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (canonicalCalls, digestCalls)
    }

    var fileSystem: PolicyFileSystem {
        PolicyFileSystem(
            canonicalPath: { self.canonical($0) },
            digest: { self.digest($0) },
            homeDirectory: home,
            isDirectory: { self.isDirectory($0) })
    }

    private func digest(_ path: String) -> String? {
        lock.lock()
        digestCalls += 1
        lock.unlock()
        return digests[path]
    }

    private func isDirectory(_ path: String) -> Bool? {
        if missing.contains(path) { return nil }
        if directories.contains(path) { return true }
        if files.contains(path) || digests[path] != nil { return false }
        return existsByDefault ? false : nil
    }

    private func scalarSplit(_ path: String) -> [String] {
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in path.unicodeScalars {
            if scalar == "/" {
                if !current.isEmpty { parts.append(String(current)) }
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { parts.append(String(current)) }
        return parts
    }

    private func canonical(_ path: String) -> String {
        lock.lock()
        canonicalCalls += 1
        lock.unlock()
        var pending = scalarSplit(path)
        var resolved: [String] = []
        var hops = 0
        while !pending.isEmpty {
            let part = pending.removeFirst()
            if part == "." { continue }
            if part == ".." {
                if !resolved.isEmpty { resolved.removeLast() }
                continue
            }
            let candidate = "/" + (resolved + [part]).joined(separator: "/")
            guard
                let target = symlinks.first(where: { $0.key.unicodeScalars.elementsEqual(candidate.unicodeScalars) })?
                    .value,
                hops < 40
            else {
                resolved.append(part)
                continue
            }
            hops += 1
            let absolute = target.hasPrefix("/") ? target : "/" + resolved.joined(separator: "/") + "/" + target
            pending = scalarSplit(absolute) + pending
            resolved = []
        }
        return "/" + resolved.joined(separator: "/")
    }
}

/// One scenario of the corpus (`Fixtures/autopilot-policy/*.json`).
struct PolicyScenario: Codable, Sendable, CustomTestStringConvertible {
    struct Command: Codable, Sendable {
        var text: String
        var scriptDigests: [String: String]
        var allowsSandboxEscape: Bool?
    }
    struct Call: Codable, Sendable {
        var kind: String
        var commandText: String?
        var paths: [String]
        var workingDirectory: String?
        var isTruncated: Bool
        var isMultiline: Bool
        var hasUnrecognizedInput: Bool?
    }
    struct DiskState: Codable, Sendable {
        var symlinks: [String: String]
        var digests: [String: String]
        var directories: [String]?
        var missing: [String]?
        var files: [String]?
        var existsByDefault: Bool?
    }
    struct Outcome: Codable, Sendable, Equatable {
        var verdict: String
        var rule: String
    }
    struct Expected: Codable, Sendable {
        var verdict: String
        var rule: String
        var shadow: Outcome?
    }

    var id: String
    var note: String
    var ruleSet: String
    var commands: [Command]
    var extraProtectedPaths: [String]
    var toolName: String
    var call: Call?
    var sessionDirectory: String
    var fileSystem: DiskState
    var expected: Expected
    var critical: Bool
    var escapesSandbox: Bool?

    var testDescription: String { id }

    var toolCall: ToolCall? {
        guard let call, let kind = ToolKind(rawValue: call.kind) else { return nil }
        return ToolCall(
            kind: kind, commandText: call.commandText, paths: call.paths, workingDirectory: call.workingDirectory,
            isTruncated: call.isTruncated, isMultiline: call.isMultiline,
            hasUnrecognizedInput: call.hasUnrecognizedInput ?? false)
    }

    var rules: AutopilotGroupRules {
        AutopilotGroupRules(
            ruleSet: AutopilotRuleSet(rawValue: ruleSet) ?? .askOnly,
            commands: commands.map {
                ApprovedCommand(
                    text: $0.text, scriptDigests: $0.scriptDigests, allowsSandboxEscape: $0.allowsSandboxEscape ?? false
                )
            },
            extraProtectedPaths: extraProtectedPaths)
    }

    func evaluate() -> PolicyVerdict {
        let disk = FakeDisk(
            symlinks: fileSystem.symlinks, digests: fileSystem.digests, directories: fileSystem.directories ?? [],
            missing: fileSystem.missing ?? [], files: fileSystem.files ?? [],
            existsByDefault: fileSystem.existsByDefault ?? true)
        return AutopilotPolicy.evaluate(
            toolCall, toolName: toolName, sessionDirectory: sessionDirectory, rules: rules,
            escapesSandbox: escapesSandbox ?? false, fileSystem: disk.fileSystem)
    }

    /// The verdict the scenario expects, built from the file.
    var expectedVerdict: PolicyVerdict? {
        guard let rule = PolicyRule(rawValue: expected.rule) else { return nil }
        switch expected.verdict {
        case "allow": return .allow(rule)
        case "ask": return .ask(rule)
        case "unrestricted":
            guard let shadow = expected.shadow, let shadowRule = PolicyRule(rawValue: shadow.rule) else { return nil }
            switch shadow.verdict {
            case "allow": return .unrestricted(shadow: .allow(shadowRule))
            case "ask": return .unrestricted(shadow: .ask(shadowRule))
            default: return nil
            }
        default: return nil
        }
    }
}

/// The corpus, loaded once from the test bundle.
enum PolicyCorpus {
    static let scenarios: [PolicyScenario] = load()

    static func load() -> [PolicyScenario] {
        guard
            let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil)?
                .appendingPathComponent("autopilot-policy"),
            let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return [] }
        var all: [PolicyScenario] = []
        for name in names.sorted() where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                let items = try? JSONDecoder().decode([PolicyScenario].self, from: data)
            else { continue }
            all.append(contentsOf: items)
        }
        return all
    }

    /// Scenarios per file name, for the count test.
    static func fileNames() -> [String] {
        guard
            let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil)?
                .appendingPathComponent("autopilot-policy")
        else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter {
            $0.hasSuffix(".json")
        }
    }
}
