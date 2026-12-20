import Foundation

/// The autopilot's ceiling (ADR-0036): a pure allow-list evaluator.
///
/// The autopilot may approve a tool call by itself only when this evaluator says `.allow`; every other
/// request stays with the user. Nothing here reads the disk, the clock or the environment: what it needs
/// to know about files comes in through ``PolicyFileSystem``. The failure direction is always `.ask`.
///
/// The command rules in short:
/// - A shell command is compared with each listed line after one normalisation: ASCII space and tab are
///   trimmed at both ends and, when the command holds no quote character, runs of them collapse to one space.
///   Nothing else is normalised; other whitespace and invisible characters never match.
/// - An agent's command matches a line when it equals it, or equals it plus one trailing ` 2>&1`. The listed
///   text is never stripped: a line that itself ends with `2>&1` matches that text and that text plus one more
///   ` 2>&1`, nothing else.
public enum AutopilotPolicy {
    /// The rule version, stored with every decision; it grows whenever a rule changes.
    public static let version = 1

    /// Decides what the autopilot may do with a tool call.
    ///
    /// - Parameters:
    ///   - call: The structured input; nil when the adapter could not supply one.
    ///   - toolName: The tool's name as the CLI reports it. It never influences the verdict: only the kind does.
    ///   - sessionDirectory: The session's working directory (the worktree for a worktree session); the project.
    ///   - rules: The rules of the session's tab group.
    ///   - escapesSandbox: True when approving a shell request runs the command outside the CLI's sandbox (every
    ///     Codex request). Every listed line that matches must then allow it, else `ask.sandbox-escape`.
    ///     Reads and edits are not affected.
    ///   - fileSystem: What the evaluator may know about the disk.
    /// - Returns: `.allow`, `.ask`, or for the `unrestricted` rule set `.unrestricted` with the shadow verdict.
    public static func evaluate(
        _ call: ToolCall?, toolName: String, sessionDirectory: String, rules: AutopilotGroupRules,
        escapesSandbox: Bool = false, fileSystem: PolicyFileSystem
    ) -> PolicyVerdict {
        let input = Input(
            call: call, sessionDirectory: sessionDirectory, rules: rules, escapesSandbox: escapesSandbox,
            fileSystem: fileSystem)
        if rules.ruleSet == .unrestricted {
            return .unrestricted(shadow: decide(input, ruleSet: .safeDevelopment))
        }
        return decide(input, ruleSet: rules.ruleSet).verdict
    }

    /// The strings of a command line that might name a file, built generously: shell words without quotes and
    /// escapes, the pieces between every delimiter, the text after `=` and after a short option, and the inside of
    /// a word that holds a whole command. A string may name no file at all; callers check what exists. The
    /// evaluator uses it for "every existing project file of a listed line needs a digest" and for "a listed script
    /// is protected from edits"; a list editor should use it to find the files whose digests it must record.
    public static func fileCandidates(inCommand command: String) -> [String] {
        PolicyCommandText.fileCandidates(in: command)
    }

    private struct Input {
        let call: ToolCall?
        let sessionDirectory: String
        let rules: AutopilotGroupRules
        let escapesSandbox: Bool
        let fileSystem: PolicyFileSystem
    }

    /// Steps 2 to 7 of the evaluation order for the given rule set (never `.unrestricted`).
    private static func decide(_ input: Input, ruleSet: AutopilotRuleSet) -> PolicyShadow {
        guard let call = input.call, !call.isTruncated, !call.hasUnrecognizedInput else { return .ask(.unstructured) }
        if ruleSet == .askOnly || ruleSet == .unrestricted { return .ask(.ruleSet) }
        switch call.kind {
        case .network: return .ask(.networkTool)
        case .mcp: return .ask(.mcpTool)
        case .other: return .ask(.unknownTool)
        case .read: return decideRead(call, input)
        case .edit: return ruleSet == .safeDevelopment ? decideEdit(call, input) : .ask(.ruleSet)
        case .shell: return ruleSet == .safeDevelopment ? decideShell(call, input) : .ask(.ruleSet)
        }
    }

    /// The first failing check of the path list (no path, a path outside the project, then `blocked`), or the
    /// resolved paths.
    private static func checkPaths(
        _ call: ToolCall, _ project: PolicyProject, _ blocked: (ResolvedPolicyPath) -> Bool
    ) -> (verdict: PolicyShadow?, paths: [ResolvedPolicyPath]) {
        guard !call.paths.isEmpty else { return (.ask(.noTarget), []) }
        var resolved: [ResolvedPolicyPath] = []
        for path in call.paths {
            guard let item = project.resolve(path, base: call.workingDirectory), item.isInside else {
                return (.ask(.outsideProject), [])
            }
            resolved.append(item)
        }
        return (resolved.contains(where: blocked) ? .ask(.protectedPath) : nil, resolved)
    }

    private static func decideRead(_ call: ToolCall, _ input: Input) -> PolicyShadow {
        let project = PolicyProject(sessionDirectory: input.sessionDirectory, fileSystem: input.fileSystem)
        let checked = checkPaths(call, project) { project.isSecretPath($0) }
        if let verdict = checked.verdict { return verdict }
        // A directory (or a path that is not known to exist) names no single file: a search below it could return
        // the content of a file that a read of its own path would have asked about.
        let knownFiles = checked.paths.allSatisfy { path in
            path.canonicals.allSatisfy { input.fileSystem.isDirectory($0) == false }
        }
        return knownFiles ? .allow(.readInProject) : .ask(.noTarget)
    }

    private static func decideEdit(_ call: ToolCall, _ input: Input) -> PolicyShadow {
        let project = PolicyProject(sessionDirectory: input.sessionDirectory, fileSystem: input.fileSystem)
        let protection = PolicyProject.Protection(project: project, rules: input.rules)
        return checkPaths(call, project) { protection.isProtected($0) }.verdict ?? .allow(.editInProject)
    }

    private static func decideShell(_ call: ToolCall, _ input: Input) -> PolicyShadow {
        guard let command = call.commandText, !command.isEmpty else { return .ask(.unstructured) }
        if call.isMultiline || PolicyCommandText.hasControlCharacter(command, exceptTab: true) {
            return .ask(.compoundCommand)
        }
        let matched = input.rules.commands.filter { PolicyCommandText.matches(command: command, listed: $0.text) }
        guard !matched.isEmpty else {
            return .ask(PolicyCommandText.looksCompound(command) ? .compoundCommand : .unmatched)
        }
        let project = PolicyProject(sessionDirectory: input.sessionDirectory, fileSystem: input.fileSystem)
        guard let root = project.root,
            let directory = project.resolve(call.workingDirectory ?? input.sessionDirectory, base: nil),
            directory.isInside
        else { return .ask(.outsideProject) }
        // Relative names in the line (a Makefile, a script) mean the files of the directory it runs in; only the
        // project root is the directory whose files the digests and the user's approval cover.
        guard directory.canonicals.allSatisfy({ PolicyText.equal($0, root) }) else { return .ask(.workingDirectory) }
        // Order: working directory, then the sandbox question, then the script checks; each only ever turns an
        // allow into an ask.
        if input.escapesSandbox, !matched.allSatisfy(\.allowsSandboxEscape) { return .ask(.sandboxEscape) }
        for listed in matched {
            if let failure = checkScripts(of: listed, project: project, root: root) { return failure }
        }
        return .allow(.listedCommand)
    }

    /// Every file of the line must still have the approved content, and a file of the line that has no digest
    /// although it exists is not approved (the settings may have forgotten to record it).
    private static func checkScripts(of listed: ApprovedCommand, project: PolicyProject, root: String)
        -> PolicyShadow?
    {
        var covered: [String] = []
        for (relative, approved) in listed.scriptDigests {
            guard !PolicyProject.isAbsolutePath(relative), let script = project.resolve(relative, base: root),
                script.isInside, let current = project.fileSystem.digest(script.lexical),
                PolicyText.equal(current, approved)
            else { return .ask(.scriptChanged) }
            covered.append(script.lexical)
        }
        for word in fileCandidates(inCommand: listed.text) {
            guard let file = project.resolve(word, base: root), file.isInside else { continue }
            if covered.contains(where: { PolicyText.equal($0, file.lexical) }) { continue }
            if project.fileSystem.digest(file.lexical) != nil { return .ask(.scriptChanged) }
        }
        return nil
    }

}
