import Foundation
import KovanCore

/// Reads `kovan browser <action> …` (design §11.5, ADR-0029, ADR-0039).
enum BrowserInvocation {
    /// The options that belong to one action; `--snapshot` and `--accept` go by ``BrowserAction``'s own lists.
    private static let ownOptions: [String: Set<String>] = [
        "open": ["--new"], "fill": ["--submit"], "wait": ["--text", "--gone", "--url", "--timeout"],
    ]
    private static let valueOptions: Set<String> = ["--text", "--gone", "--url", "--timeout"]
    private static let flagOptions: Set<String> = ["--submit", "--new", "--snapshot", "--accept"]
    /// The actions that take no word.
    private static let wordless: Set<String> = ["reload", "back", "tabs", "console", "wait"]

    static func parse(_ arguments: [String], currentDirectory: String) throws(UsageError) -> Invocation {
        let options = try Options(
            arguments, command: "browser", values: valueOptions, flags: flagOptions.union(["--json"]))
        guard let action = options.positionals.first else { throw refuse("browser needs an action") }
        let words = Array(options.positionals.dropFirst())
        try checkOptions(options, of: action)
        let json = options.flag("--json")
        if action == "screenshot" {
            guard words.count == 1, ["jpg", "jpeg"].contains((words[0] as NSString).pathExtension.lowercased()) else {
                throw refuse("screenshot needs a file to write, ending in .jpg")
            }
            return .screenshot(
                path: InvocationParser.absolutePath(words[0], currentDirectory: currentDirectory), json: json)
        }
        var fields = try fields(of: action, words)
        fields["action"] = .text(action)
        for (option, field) in [
            ("--snapshot", "snapshot"), ("--accept", "accept"), ("--submit", "submit"), ("--new", "newTab"),
        ] where options.flag(option) {
            fields[field] = .flag(true)
        }
        if action == "wait" { fields.merge(try waitFields(options)) { _, new in new } }
        return .request(command: "browser", arguments: fields, json: json)
    }

    private static func refuse(_ message: String) -> UsageError { UsageError(message, command: "browser") }

    /// Refuses an option the action does not take, so a slip is not silently ignored.
    private static func checkOptions(_ options: Options, of action: String) throws(UsageError) {
        var allowed = ownOptions[action] ?? []
        if BrowserAction.withSnapshot.contains(action) { allowed.insert("--snapshot") }
        if BrowserAction.withDialogs.contains(action) { allowed.insert("--accept") }
        let given =
            valueOptions.filter { options.value($0) != nil } + flagOptions.filter { options.flag($0) }
        if let extra = given.sorted().first(where: { !allowed.contains($0) }) {
            throw refuse("\(extra) does not go with \(action)")
        }
    }

    /// The fields an action's words stand for.
    private static func fields(of action: String, _ words: [String]) throws(UsageError) -> [String: ControlValue] {
        switch action {
        case "open":
            guard words.count <= 1 else { throw refuse("open takes one port or address") }
            return words.first.map { ["address": .text($0)] } ?? [:]
        case "snapshot":
            guard words.count <= 1, words.allSatisfy(BrowserAction.isReference) else {
                throw refuse("snapshot takes one reference of a snapshot, like e12")
            }
            return words.first.map { ["ref": .text($0)] } ?? [:]
        case "click":
            guard words.count == 1, BrowserAction.isReference(words[0]) else {
                throw refuse("click needs a reference of a snapshot, like e12")
            }
            return ["ref": .text(words[0])]
        case "fill":
            guard let ref = words.first, BrowserAction.isReference(ref), words.count >= 2 else {
                throw refuse("fill needs a reference and a text: kovan browser fill e3 \"text\"")
            }
            return ["ref": .text(ref), "text": .text(words.dropFirst().joined(separator: " "))]
        case "press":
            guard (1...2).contains(words.count), BrowserKey(words[0]) != nil,
                words.dropFirst().allSatisfy(BrowserAction.isReference)
            else {
                throw refuse("press needs a key, like Enter, ArrowDown or Control+k, and at most one reference")
            }
            return words.count == 2
                ? ["key": .text(words[0]), "ref": .text(words[1])] : ["key": .text(words[0])]
        case "tab", "close":
            guard words.count <= 1, words.allSatisfy(BrowserAction.isTab), action == "close" || !words.isEmpty else {
                throw refuse("\(action) takes a tab of kovan browser tabs, like t2")
            }
            return words.first.map { ["tab": .text($0)] } ?? [:]
        case _ where wordless.contains(action):
            guard words.isEmpty else { throw refuse("unexpected argument \(words[0])") }
            return [:]
        default:
            throw refuse("unknown browser action \(action)")
        }
    }

    /// The condition and the timeout of `kovan browser wait`.
    private static func waitFields(_ options: Options) throws(UsageError) -> [String: ControlValue] {
        var fields: [String: ControlValue] = [:]
        let conditions = ["--text", "--gone", "--url"].filter { options.value($0) != nil }
        guard conditions.count <= 1 else { throw refuse("wait takes one of --text, --gone, --url") }
        if let name = conditions.first, let value = options.value(name) {
            fields[String(name.dropFirst(2))] = .text(value)
        }
        if let timeout = options.value("--timeout") {
            guard let seconds = Double(timeout), seconds > 0 else { throw refuse("--timeout is a number of seconds") }
            fields["timeout"] = .text(String(seconds))
        }
        return fields
    }
}
