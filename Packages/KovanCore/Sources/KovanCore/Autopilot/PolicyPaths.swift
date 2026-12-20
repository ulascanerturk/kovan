import Foundation

/// A path as the evaluator sees it: the forms it can take on disk.
struct ResolvedPolicyPath {
    /// Absolute, `.` and `..` resolved lexically.
    let lexical: String
    /// Every form that matters: the lexical path, its canonical form and, when the input had `..`, the canonical
    /// form of the path with `..` kept (a link followed by `..` leads elsewhere than the lexical reading).
    let forms: [String]
    /// The canonical forms only (links resolved).
    let canonicals: [String]
    /// True when every canonical form is inside the project.
    let isInside: Bool
}

/// Path containment and protection for ``AutopilotPolicy``.
struct PolicyProject {
    /// Directory names whose contents an edit never reaches by rule (compared after folding).
    static let protectedDirectories: Set<String> = [
        ".git", ".kovan", ".claude", ".codex", ".agents", ".gemini", ".github", ".husky", ".githooks", ".vscode",
        ".cursor",
    ]
    /// File names an edit never reaches by rule (compared after folding).
    static let protectedFileNames: Set<String> = [
        "claude.md", "agents.md", "agents.override.md", "gemini.md", ".mcp.json", "claude.local.md", ".envrc",
        ".gitmodules", ".npmrc",
        ".netrc",
    ]

    let sessionDirectory: String
    let fileSystem: PolicyFileSystem
    /// The canonical project directory; nil when there is no usable project (the session directory is not
    /// absolute, is `/`, or is the home directory or an ancestor of it): everything is then outside.
    let root: String?
    /// The session directory as given, resolved lexically (the way the CLI may name paths); nil with `root`.
    let lexicalRoot: String?

    init(sessionDirectory: String, fileSystem: PolicyFileSystem) {
        self.sessionDirectory = sessionDirectory
        self.fileSystem = fileSystem
        var root: String?
        var lexicalRoot: String?
        if sessionDirectory.hasPrefix("/"), PolicyText.isUsablePath(sessionDirectory) {
            let lexical = Self.normalise(sessionDirectory)
            let canonical = fileSystem.canonicalPath(lexical)
            let home = fileSystem.canonicalPath(Self.normalise(fileSystem.homeDirectory))
            if Self.isAbsolutePath(canonical), PolicyText.isUsablePath(canonical),
                Self.isAbsolutePath(fileSystem.homeDirectory), Self.isAbsolutePath(home)
            {
                let candidate = Self.normalise(canonical)
                if Self.isProject(candidate, home: Self.normalise(home)) {
                    root = candidate
                    lexicalRoot = lexical
                }
            }
        }
        self.root = root
        self.lexicalRoot = lexicalRoot
    }

    /// Whether a canonical directory can be a project: at least three components (not `/Volumes`, `/private`,
    /// `/Applications`, `/private/tmp`), not the home directory or one of its ancestors, and not inside a
    /// dot-directory of the home directory (`~/.ssh`, `~/.config/x`) or inside `~/Library`.
    static func isProject(_ directory: String, home: String) -> Bool {
        let parts = PolicyText.components(directory)
        guard parts.count >= 3, !contains(directory, home) else { return false }
        let homeParts = PolicyText.components(home)
        guard parts.count > homeParts.count, contains(home, directory) else { return true }
        let first = parts[homeParts.count]
        return !first.unicodeScalars.starts(with: ".".unicodeScalars) && PolicyText.fold(first) != "library"
    }

    static func isAbsolutePath(_ path: String) -> Bool { path.unicodeScalars.first == "/" }

    // MARK: Lexical helpers

    /// Resolves `.`, empty components and (unless `keepingParent`) `..` of an absolute path, by scalars.
    static func normalise(_ path: String, keepingParent: Bool = false) -> String {
        var parts: [String] = []
        for part in PolicyText.components(path) {
            if PolicyText.equal(part, ".") { continue }
            if PolicyText.equal(part, ".."), !keepingParent {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(part)
        }
        return PolicyText.join(parts)
    }

    static func contains(_ root: String, _ path: String) -> Bool {
        PolicyText.hasComponentPrefix(path, root)
    }

    /// The components of `path` below `root`; nil when `path` is not inside.
    static func components(of path: String, below root: String) -> [String]? {
        guard contains(root, path) else { return nil }
        return Array(PolicyText.components(path).dropFirst(PolicyText.components(root).count))
    }

    /// The components of a form below the project (canonical or as given); nil when it is under neither.
    func projectComponents(of form: String) -> [String]? {
        guard let root, let lexicalRoot else { return nil }
        return Self.components(of: form, below: root) ?? Self.components(of: form, below: lexicalRoot)
    }

    /// True for an absolute, usable word whose lexical forms (with `..` resolved and with `..` kept) lie under neither
    /// spelling of the project: `/dev/null`, `/usr/bin/env`. Such a word names nothing of the project even when the
    /// file system cannot canonicalise it. Every other word that cannot be resolved is not known to be harmless.
    func isLexicallyOutside(_ word: String) -> Bool {
        guard Self.isAbsolutePath(word), PolicyText.isUsablePath(word) else { return false }
        return projectComponents(of: Self.normalise(word)) == nil
            && projectComponents(of: Self.normalise(word, keepingParent: true)) == nil
    }

    // MARK: Resolution

    /// Makes `path` absolute against `base` (the session directory when nil) and resolves it. Nil when the path is
    /// not usable (empty, `~`, surrounding whitespace, control or invisible scalars), the canonical form the file
    /// system returns is not an absolute path, or there is no project.
    func resolve(_ path: String, base: String?) -> ResolvedPolicyPath? {
        guard let root, let absolute = absolute(path, base: base) else { return nil }
        let lexical = Self.normalise(absolute)
        guard let canonical = canonical(lexical) else { return nil }
        var forms = [lexical]
        var canonicals = [canonical]
        if canonical != lexical { forms.append(canonical) }
        if PolicyText.components(absolute).contains(where: { PolicyText.equal($0, "..") }) {
            guard let kept = self.canonical(Self.normalise(absolute, keepingParent: true)) else { return nil }
            if !forms.contains(kept) { forms.append(kept) }
            if !canonicals.contains(kept) { canonicals.append(kept) }
        }
        return ResolvedPolicyPath(
            lexical: lexical, forms: forms, canonicals: canonicals,
            isInside: canonicals.allSatisfy { Self.contains(root, $0) })
    }

    /// The file system's canonical form, or nil when it is not a usable absolute path.
    func canonical(_ path: String) -> String? {
        let result = fileSystem.canonicalPath(path)
        guard Self.isAbsolutePath(result), PolicyText.isUsablePath(result) else { return nil }
        return Self.normalise(result)
    }

    private func absolute(_ path: String, base: String?) -> String? {
        guard PolicyText.isUsablePath(path) else { return nil }
        if Self.isAbsolutePath(path) { return path }
        var directory = base ?? sessionDirectory
        guard PolicyText.isUsablePath(directory) else { return nil }
        if !Self.isAbsolutePath(directory) { directory = sessionDirectory + "/" + directory }
        guard Self.isAbsolutePath(directory) else { return nil }
        return directory + "/" + path
    }

    // MARK: Protection

    /// True for a name that may hold a secret or is read-sensitive: starts with `.env`, ends with `.env`,
    /// `.npmrc`, `.netrc`, ends with `.pem` or `.key` (after folding).
    static func isSecretName(_ name: String) -> Bool {
        let folded = PolicyText.fold(name)
        return folded.hasPrefix(".env") || folded.hasSuffix(".env") || folded == ".npmrc" || folded == ".netrc"
            || folded.hasSuffix(".pem") || folded.hasSuffix(".key")
    }

    /// True when the component list holds a secret name, or `config` directly inside `.git`.
    static func hasSecretComponent(_ parts: [String]) -> Bool {
        let folded = parts.map(PolicyText.fold)
        if parts.contains(where: isSecretName) { return true }
        return zip(folded, folded.dropFirst()).contains { $0 == ".git" && $1 == "config" }
    }

    /// True when a read of this path must be asked.
    func isSecretPath(_ path: ResolvedPolicyPath) -> Bool {
        guard root != nil else { return true }
        return path.forms.contains { Self.hasSecretComponent(projectComponents(of: $0) ?? []) }
    }

    /// The protected paths of one evaluation: the built-in names plus the rules' additions.
    struct Protection {
        let project: PolicyProject
        /// Folded absolute paths protected exactly (listed scripts).
        let exact: [String]
        /// Folded absolute directories protected with everything under them.
        let prefixes: [String]

        init(project: PolicyProject, rules: AutopilotGroupRules) {
            self.project = project
            var exact: [String] = []
            var prefixes: [String] = []
            if let root = project.root {
                for command in rules.commands {
                    for key in command.scriptDigests.keys {
                        exact.append(contentsOf: Self.forms(of: key, project: project, root: root))
                    }
                    // Every string of the line that may name a file: a listed script is protected even when the
                    // settings forgot to record it.
                    for word in PolicyCommandText.fileCandidates(in: command.text) {
                        exact.append(contentsOf: Self.forms(of: word, project: project, root: root))
                    }
                }
                for extra in rules.extraProtectedPaths {
                    prefixes.append(contentsOf: Self.forms(of: extra, project: project, root: root))
                }
            }
            self.exact = exact
            self.prefixes = prefixes
        }

        /// The folded lexical and canonical absolute forms of a project-relative entry.
        private static func forms(of relative: String, project: PolicyProject, root: String) -> [String] {
            let joined = PolicyProject.isAbsolutePath(relative) ? relative : root + "/" + relative
            let lexical = PolicyProject.normalise(joined)
            var result = [PolicyText.fold(lexical)]
            if let canonical = project.canonical(lexical) { result.append(PolicyText.fold(canonical)) }
            return result
        }

        /// True when any form of the path is protected.
        func isProtected(_ path: ResolvedPolicyPath) -> Bool {
            guard project.root != nil else { return true }
            for form in path.forms {
                // A form under neither spelling of the project is an alias of a canonical form that is checked
                // on its own (the caller has verified that the canonical forms are inside).
                let parts = project.projectComponents(of: form) ?? []
                for part in parts {
                    let folded = PolicyText.fold(part)
                    if PolicyProject.protectedDirectories.contains(folded)
                        || PolicyProject.protectedFileNames.contains(folded) || PolicyProject.isSecretName(part)
                    {
                        return true
                    }
                }
                if PolicyProject.hasSecretComponent(parts) { return true }
                let foldedForm = PolicyText.fold(form)
                if exact.contains(where: { PolicyText.equal($0, foldedForm) }) { return true }
                if prefixes.contains(where: { PolicyText.hasComponentPrefix(foldedForm, $0) }) { return true }
            }
            return false
        }
    }
}
