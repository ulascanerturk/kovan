import Foundation

/// The pure helpers behind the autopilot's rules screen (F7-UI-03, ADR-0036 "kurallar ekranı"): validating what
/// the user types into the command list and the extra protected paths, and working out which files a listed line
/// points at so the screen can record and show their digests.
///
/// Like ``AutopilotPolicy`` it reads the disk only through ``PolicyFileSystem`` and works on Unicode scalars. The
/// evaluator stays the judge: the screen asks it before saving a line, and the helpers here are built so that
/// whatever they accept, it accepts too.
public enum AutopilotRulesEditing {
    // MARK: Command lines

    /// The longest command line, in Unicode scalars, the list accepts.
    public static let commandLengthLimit = 4096

    /// Why a command line cannot be added to the list.
    public enum CommandIssue: Sendable, Equatable {
        /// Nothing is left after trimming.
        case empty
        /// More than ``commandLengthLimit`` scalars.
        case tooLong
        /// A line break or another control character (a tab excepted): no request would ever match it.
        case controlCharacter
        /// A zero-width, format, separator, non-ASCII space, unassigned or private-use scalar: the user cannot see it.
        case invisibleCharacter
        /// The line holds a quote or a backslash and a run of two or more blanks or a tab: the matcher never collapses
        /// it, so it would be listed as typed and could hide text behind a long run of blanks.
        case repeatedBlank
        /// The line holds shell expansion (`$`, a backtick, `*`, `?`, `[`, `{`, a word starting with `~`) or a
        /// directory change (`cd`, `pushd`, `popd`): the evaluator cannot tell which file such a line runs.
        case shellExpansion
        /// Equal, after the evaluator's own whitespace normalisation, to a line of the list; also when Swift's
        /// `String` equality (canonical equivalence) calls the two equal.
        case duplicate
    }

    /// The text the list stores: the form the evaluator compares (ASCII space and tab trimmed at both ends and, when
    /// the text holds no quote character and no backslash, runs of them collapsed to one space). Nothing else changes.
    public static func listedText(_ text: String) -> String {
        String(String.UnicodeScalarView(PolicyCommandText.normalised(text)))
    }

    /// The first reason the text cannot be listed, or nil. The checks run on ``listedText(_:)``, in the order of
    /// ``CommandIssue``'s cases. `make test` and `make test 2>&1` are different lines.
    ///
    /// - Parameters:
    ///   - text: What the user typed.
    ///   - existing: The lines already in the list.
    public static func commandIssue(_ text: String, existing: [ApprovedCommand]) -> CommandIssue? {
        let listed = listedText(text)
        guard !listed.isEmpty else { return .empty }
        guard listed.unicodeScalars.count <= commandLengthLimit else { return .tooLong }
        if PolicyCommandText.hasControlCharacter(listed, exceptTab: true) { return .controlCharacter }
        if listed.unicodeScalars.contains(where: {
            $0 != "\t" && (PolicyCommandText.isUnusual($0) || PolicyText.isInvisibleWhenListed($0))
        }) {
            return .invisibleCharacter
        }
        if PolicyCommandText.holdsQuoting(listed), hasBlankRunOrTab(listed) { return .repeatedBlank }
        if PolicyCommandText.hasExpansion(listed) { return .shellExpansion }
        let form = listedText(listed)
        if existing.contains(where: { listedText($0.text) == form }) { return .duplicate }
        return nil
    }

    // MARK: Files of a command line

    /// A project file a command line points at, with the digest of its current content.
    public struct ListedFile: Sendable, Equatable {
        /// The key the list stores: the path relative to the project root.
        public var path: String
        /// The content digest the file system reported.
        public var digest: String

        /// Creates a listed file.
        public init(path: String, digest: String) {
            self.path = path
            self.digest = digest
        }
    }

    /// What ``files(ofCommand:sessionDirectory:fileSystem:)`` found.
    public struct CommandFiles: Sendable, Equatable {
        /// Every existing project file of the line with its current digest, in first-seen order.
        public var files: [ListedFile]
        /// Words that point at a project file that cannot be recorded (its content cannot be digested, it leads out
        /// of the project through a link, or its key would not resolve back to the same path). The line must be
        /// refused while this is not empty.
        public var unusable: [String]

        /// Creates a result.
        public init(files: [ListedFile], unusable: [String]) {
            self.files = files
            self.unusable = unusable
        }
    }

    /// The project files a command line points at, found the way the evaluator looks for them
    /// (``AutopilotPolicy/fileCandidates(inCommand:)``), with the digests to record.
    ///
    /// A command built from `listedText` and a `scriptDigests` made from `files` passes the evaluator when
    /// `unusable` is empty. A word that is a missing path, a directory, or lexically outside the project needs
    /// nothing and is left out.
    ///
    /// - Parameters:
    ///   - ofCommand: The command line.
    ///   - sessionDirectory: The directory the session was started in: the project.
    ///   - fileSystem: What may be known about the disk.
    /// - Returns: nil when there is no usable project.
    public static func files(ofCommand command: String, sessionDirectory: String, fileSystem: PolicyFileSystem)
        -> CommandFiles?
    {
        let project = PolicyProject(sessionDirectory: sessionDirectory, fileSystem: fileSystem)
        guard let root = project.root else { return nil }
        var files: [ListedFile] = []
        var unusable: [String] = []
        func reject(_ word: String) {
            if !unusable.contains(where: { PolicyText.equal($0, word) }) { unusable.append(word) }
        }
        for word in AutopilotPolicy.fileCandidates(inCommand: command) {
            guard word.unicodeScalars.count <= PolicyCommandText.wordLengthLimit else {
                reject(word)  // longer than a path can be: kept whole by the candidates
                continue
            }
            guard let file = project.resolve(word, base: root) else {
                // Not resolvable: only an absolute word outside the project by its spelling is known to be harmless.
                if !project.isLexicallyOutside(word) { reject(word) }
                continue
            }
            guard file.isInside else {
                if project.projectComponents(of: file.lexical) != nil { reject(word) }
                continue
            }
            guard let digest = fileSystem.digest(file.lexical) else {
                if fileSystem.isDirectory(file.lexical) == false { reject(word) }
                continue
            }
            guard let parts = PolicyProject.components(of: file.lexical, below: root), !parts.isEmpty else {
                reject(word)
                continue
            }
            let key = parts.joined(separator: "/")
            guard let back = project.resolve(key, base: root), PolicyText.equal(back.lexical, file.lexical) else {
                reject(word)
                continue
            }
            if !files.contains(where: { PolicyText.equal($0.path, key) }) {
                files.append(ListedFile(path: key, digest: digest))
            }
        }
        return CommandFiles(files: files, unusable: unusable)
    }

    /// How a file of a listed line stands now, compared with what was approved.
    public enum FileState: Sendable, Equatable {
        /// The current digest equals the approved one.
        case unchanged
        /// The file exists with another content; `current` is its digest now.
        case changed(current: String)
        /// A recorded file that no longer exists.
        case missing
        /// A file the line points at that has no recorded digest; `current` is its digest now.
        case unrecorded(current: String)
        /// A file that cannot be checked: unreadable or too large, a key that does not lead into the project or that no
        /// word of the line names in this project (the evaluator asks about it), or a word that points at a project
        /// file that cannot be recorded.
        case unusable
    }

    /// One row of the rules screen's file list.
    public struct FileStatus: Sendable, Equatable {
        /// The project-relative key, or the word of the line for an unusable one.
        public var path: String
        /// The approved digest; nil when none is recorded.
        public var approved: String?
        /// How the file stands.
        public var state: FileState

        /// Creates a status row.
        public init(path: String, approved: String?, state: FileState) {
            self.path = path
            self.approved = approved
            self.state = state
        }
    }

    /// The state of every file of a listed line: each recorded key (sorted), then the files the text points at that
    /// are not recorded, then the words that cannot be recorded.
    ///
    /// - Parameters:
    ///   - of: The listed command.
    ///   - sessionDirectory: The directory the session was started in: the project.
    ///   - fileSystem: What may be known about the disk.
    /// - Returns: nil when there is no usable project.
    public static func fileStates(of command: ApprovedCommand, sessionDirectory: String, fileSystem: PolicyFileSystem)
        -> [FileStatus]?
    {
        let project = PolicyProject(sessionDirectory: sessionDirectory, fileSystem: fileSystem)
        guard let root = project.root else { return nil }
        var statuses: [FileStatus] = []
        var recorded: [String] = []
        // The same set the evaluator uses: a recorded key counts only when a word of the line names it here.
        let named = AutopilotPolicy.namedPaths(
            of: AutopilotPolicy.fileCandidates(inCommand: command.text).compactMap { project.resolve($0, base: root) })
        for key in command.scriptDigests.keys.sorted(by: scalarsLess) {
            let approved = command.scriptDigests[key]
            guard !PolicyProject.isAbsolutePath(key), let script = project.resolve(key, base: root), script.isInside,
                named.contains(where: { PolicyText.equal($0, script.lexical) })
            else {
                statuses.append(FileStatus(path: key, approved: approved, state: .unusable))
                continue
            }
            recorded.append(script.lexical)
            let state: FileState
            if let current = fileSystem.digest(script.lexical) {
                state = approved.map { PolicyText.equal($0, current) } == true ? .unchanged : .changed(current: current)
            } else {
                state = fileSystem.isDirectory(script.lexical) == nil ? .missing : .unusable
            }
            statuses.append(FileStatus(path: key, approved: approved, state: state))
        }
        guard let found = files(ofCommand: command.text, sessionDirectory: sessionDirectory, fileSystem: fileSystem)
        else { return statuses }
        for file in found.files {
            guard let resolved = project.resolve(file.path, base: root) else { continue }
            if recorded.contains(where: { PolicyText.equal($0, resolved.lexical) }) { continue }
            statuses.append(FileStatus(path: file.path, approved: nil, state: .unrecorded(current: file.digest)))
        }
        for word in found.unusable where !statuses.contains(where: { PolicyText.equal($0.path, word) }) {
            statuses.append(FileStatus(path: word, approved: nil, state: .unusable))
        }
        return statuses
    }

    // MARK: Extra protected paths

    /// Why an extra protected path cannot be added.
    public enum ProtectedPathIssue: Error, Sendable, Equatable {
        /// The text is empty.
        case empty
        /// A `*`, `?`, `[`, `]`, `{` or `}`: entries are paths, not patterns.
        case pattern
        /// Starts with `~`.
        case homeRelative
        /// Starts or ends with whitespace.
        case surroundingWhitespace
        /// A control, format or zero-width scalar.
        case invisibleCharacter
        /// Starts with `/`: the rules apply to many projects, so a path is written relative to the project root.
        case absolute
        /// Leaves the project through `..`.
        case outsideProject
        /// Equal, after normalising and folding, to an entry of the list.
        case duplicate
    }

    /// Validates an extra protected path and returns the entry to store: components joined by `/`, with empty and
    /// `.` components dropped and `..` resolved (`./a//b/` is `a/b`; nothing left is `.`).
    ///
    /// - Parameters:
    ///   - text: What the user typed.
    ///   - existing: The entries already in the list.
    public static func protectedPath(_ text: String, existing: [String]) -> Result<String, ProtectedPathIssue> {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.first, let last = scalars.last else { return .failure(.empty) }
        if first.properties.isWhitespace || last.properties.isWhitespace { return .failure(.surroundingWhitespace) }
        if first == "~" { return .failure(.homeRelative) }
        if first == "/" { return .failure(.absolute) }
        if scalars.contains(where: PolicyText.isInvisibleWhenListed)
            || PolicyText.components(text).contains(where: { PolicyText.fold($0).isEmpty })
        {
            return .failure(.invisibleCharacter)
        }
        if scalars.contains(where: { patternScalars.contains($0) }) { return .failure(.pattern) }
        guard let parts = normalisedComponents(text) else { return .failure(.outsideProject) }
        let entry = parts.isEmpty ? "." : parts.joined(separator: "/")
        let folded = PolicyText.fold(entry)
        for other in existing {
            let otherParts = normalisedComponents(other) ?? []
            let otherEntry = otherParts.isEmpty ? "." : otherParts.joined(separator: "/")
            if PolicyText.equal(PolicyText.fold(otherEntry), folded) { return .failure(.duplicate) }
        }
        return .success(entry)
    }

    /// True when the entry protects the whole project: after folding, no component is left but `.` or one that folds
    /// to nothing (`""`, `"."`, `"./"`, `"/"`, a lone combining mark), or `..` components cancel every other
    /// component or climb above the project (`"x/.."`, `".."`). Absolute entries are not judged.
    public static func protectsEverything(_ entry: String) -> Bool {
        var depth = 0
        for part in PolicyText.components(entry) {
            let folded = PolicyText.fold(part)
            if folded.isEmpty || folded == "." { continue }
            if folded == ".." {
                if depth == 0 { return true }
                depth -= 1
            } else {
                depth += 1
            }
        }
        return depth == 0
    }

    /// The directory names every edit is asked about, as the evaluator holds them; sorted.
    public static var builtInProtectedDirectories: [String] { PolicyProject.protectedDirectories.sorted() }

    /// The file names every edit is asked about, as the evaluator holds them (folded); sorted.
    public static var builtInProtectedFileNames: [String] { PolicyProject.protectedFileNames.sorted() }

    // MARK: Helpers

    private static let patternScalars: Set<Unicode.Scalar> = Set("*?[]{}".unicodeScalars)

    /// A tab, or two ASCII spaces in a row.
    private static func hasBlankRunOrTab(_ text: String) -> Bool {
        var previousSpace = false
        for scalar in text.unicodeScalars {
            if scalar == "\t" { return true }
            if scalar == " " {
                if previousSpace { return true }
                previousSpace = true
            } else {
                previousSpace = false
            }
        }
        return false
    }

    /// Splits on `/`, drops empty and `.` components and resolves `..` against the ones before it; nil when a `..`
    /// has nothing to pop.
    private static func normalisedComponents(_ path: String) -> [String]? {
        var parts: [String] = []
        for part in PolicyText.components(path) {
            if PolicyText.equal(part, ".") { continue }
            if PolicyText.equal(part, "..") {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
                continue
            }
            parts.append(part)
        }
        return parts
    }

    /// Orders strings by their scalar values.
    private static func scalarsLess(_ left: String, _ right: String) -> Bool {
        left.unicodeScalars.lexicographicallyPrecedes(right.unicodeScalars) { $0.value < $1.value }
    }
}
