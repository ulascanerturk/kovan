import Foundation
import KovanCore

/// Lists a directory of the machine an `ssh` command in the terminal is connected to, with the rights of
/// the user that command logged in as (ADR-0016).
///
/// Every listing is one short `ssh` run that never asks anything: batch mode (no password, passphrase or
/// host-key prompt), no forwarding, no terminal, no local or remote command of the configuration, no new
/// multiplexing master — an existing master of the user's own configuration is reused. The remote side
/// runs a small POSIX `sh` script read from standard input, so the remote login shell only ever sees
/// `sh -s`. Its output is untrusted: a marker opens it, NUL bytes separate the records, and size, time and
/// entry count are bounded.
public enum RemoteDirectoryReader {
    /// The ssh client that is run.
    public static let sshExecutable = URL(fileURLWithPath: "/usr/bin/ssh")
    /// How long a listing may take, connection included.
    public static let timeout: Duration = .seconds(10)
    /// Seconds ssh waits for the connection itself.
    static let connectTimeoutSeconds = 8
    /// Most bytes read from the remote side.
    static let outputLimit = 4 * 1024 * 1024
    /// The first record of the script's output; anything a remote rc file printed before it is skipped.
    static let marker = "KOVAN-LIST-1"
    /// Exit status of the script when the directory does not exist.
    static let notFoundStatus: Int32 = 12
    /// Exit status of the script when the directory cannot be entered or read.
    static let permissionStatus: Int32 = 13

    /// Options that come before the user's own: ssh keeps the first value it gets for every setting, so
    /// these win over the command line and the configuration files.
    static var enforcedOptions: [String] {
        [
            "-T", "-q",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=\(connectTimeoutSeconds)",
            "-o", "ControlMaster=no",
            "-o", "ClearAllForwardings=yes",
            "-o", "ForwardAgent=no",
            "-o", "ForwardX11=no",
            "-o", "PermitLocalCommand=no",
            "-o", "RemoteCommand=none",
            "-o", "RequestTTY=no",
        ]
    }

    /// The ssh arguments for one listing (without the program), or nil for a user name Kovan does not
    /// pass on. `.sudo` runs the script through `sudo -n` (never a password prompt) with the target
    /// user's home; `.direct` logs in as that user.
    static func arguments(for target: SSHTarget, access: RemoteAccess = .login) -> [String]? {
        switch access {
        case .login:
            return enforcedOptions + target.options + ["--", target.destination, "sh -s"]
        case .sudo(let user):
            guard SSHTarget.isValidUserName(user) else { return nil }
            return enforcedOptions + target.options + ["--", target.destination, "sudo -n -H -u \(user) sh -s"]
        case .direct(let user):
            guard SSHTarget.isValidUserName(user) else { return nil }
            let direct = target.replacingUser(user)
            return enforcedOptions + direct.options + ["--", direct.destination, "sh -s"]
        }
    }

    /// The script sent on standard input. A nil path lists the listing user's home directory; a path
    /// starting with `~` or `~user` is resolved on the remote side (the user name is checked before the
    /// shell expands it).
    static func script(path: String?) -> String {
        let quoted = path.map(ExplorerPath.shellQuoted) ?? "''"
        return """
            p=\(quoted)
            case "$p" in
              "~"*)
                r=${p#"~"}
                u=${r%%/*}
                s=${r#"$u"}
                if [ -z "$u" ]; then
                  h=$HOME
                else
                  case "$u" in -*|*[!A-Za-z0-9_.-]*) exit \(notFoundStatus) ;; esac
                  h=$(eval "printf '%s' ~$u")
                  case "$h" in "~"*) exit \(notFoundStatus) ;; esac
                fi
                p=$h$s
                ;;
            esac
            if [ -z "$p" ]; then p=$HOME; fi
            if ! cd -- "$p" 2>/dev/null; then
              if [ -d "$p" ]; then exit \(permissionStatus); fi
              exit \(notFoundStatus)
            fi
            if [ ! -r . ]; then exit \(permissionStatus); fi
            printf '\(marker)\\000%s\\000%s\\000' "$(id -un)" "$(pwd)"
            for f in * .[!.]* ..?*; do
              if [ -d "$f" ]; then printf 'd%s\\000' "$f"
              elif [ -L "$f" ]; then printf 'l%s\\000' "$f"
              elif [ -e "$f" ]; then printf 'f%s\\000' "$f"
              fi
            done
            exit 0

            """
    }

    /// Reads the script's output: the marker, the listing user, the listed path, then one record per entry.
    static func parse(_ output: Data, truncated: Bool) throws(ExplorerError) -> ExplorerListing {
        // A name that is not valid UTF-8 is left out: it could not be shown or typed as a path anyway.
        var records = output.split(separator: 0, omittingEmptySubsequences: false).map {
            String(bytes: $0, encoding: .utf8) ?? ""
        }
        // Text a remote rc file printed ends up in front of the marker.
        guard let start = records.firstIndex(where: { $0.hasSuffix(marker) }), start + 2 < records.count
        else {
            throw .failed("unexpected output")
        }
        let user = records[start + 1]
        let path = records[start + 2]
        guard path.hasPrefix("/") else { throw .failed("unexpected output") }
        records = Array(records[(start + 3)...])
        if truncated, !records.isEmpty { records.removeLast() }  // possibly cut in the middle
        let entries = records.compactMap { record -> ExplorerEntry? in
            guard let type = record.first else { return nil }
            let name = String(record.dropFirst())
            guard !name.isEmpty else { return nil }
            switch type {
            case "d": return ExplorerEntry(name: name, kind: .directory)
            case "l": return ExplorerEntry(name: name, kind: .symlink)
            case "f": return ExplorerEntry(name: name, kind: .file)
            default: return nil
            }
        }
        var listing = ExplorerLimits.finish(path: path, entries: entries)
        listing.isTruncated = listing.isTruncated || truncated
        listing.user = SSHTarget.isValidUserName(user) ? user : nil
        return listing
    }

    /// Maps an unsuccessful run to an explorer error. A run as another user that was not let in — sudo
    /// refused or wants a password, the other user's login not accepted — is `elevationFailed`.
    static func failure(status: Int32, standardError: Data, access: RemoteAccess = .login) -> ExplorerError {
        switch status {
        case notFoundStatus: return .notFound
        case permissionStatus: return .permissionDenied
        default: break
        }
        let message = String(bytes: standardError.prefix(4096), encoding: .utf8) ?? ""
        let lines = message.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let lowered = message.lowercased()
        let first = lines.first(where: { !$0.isEmpty }).map { String($0.prefix(200)) }
        switch access {
        case .sudo where status != 255:
            // ssh itself exits 255; any other failure before the marker is sudo's.
            return .elevationFailed(lines.first(where: { $0.lowercased().contains("sudo") }) ?? first)
        case .direct where lowered.contains("permission denied") || lowered.contains("password"):
            return .elevationFailed(first)
        default:
            break
        }
        if lowered.contains("permission denied") || lowered.contains("password")
            || lowered.contains("keyboard-interactive") || lowered.contains("passphrase")
        {
            return .authenticationRequired
        }
        return .connectionFailed(first)
    }

    /// Lists a remote directory; nil lists the listing user's home directory.
    public static func list(
        _ target: SSHTarget, path: String?, access: RemoteAccess = .login
    ) async throws(ExplorerError) -> ExplorerListing {
        guard let arguments = arguments(for: target, access: access) else { throw .elevationFailed(nil) }
        let run: BoundedProcess.Outcome
        do {
            run = try await BoundedProcess.run(
                executable: sshExecutable,
                arguments: arguments,
                input: Data(script(path: path).utf8),
                timeout: timeout,
                outputLimit: outputLimit)
        } catch {
            throw .failed(error.localizedDescription)
        }
        if run.timedOut { throw .timedOut }
        guard run.status == 0 || run.truncated else {
            throw failure(status: run.status, standardError: run.standardError, access: access)
        }
        return try parse(run.standardOutput, truncated: run.truncated)
    }
}

/// Runs a short-lived helper process with its input given at once and its output, time and size bounded.
enum BoundedProcess {
    /// What a run produced.
    struct Outcome: Sendable {
        var status: Int32
        var standardOutput: Data
        var standardError: Data
        /// The process was stopped because it took too long.
        var timedOut: Bool
        /// The process was stopped because its output reached the limit.
        var truncated: Bool
    }

    /// Most bytes kept from standard error.
    static let errorLimit = 64 * 1024

    /// - Parameters:
    ///   - environment: the whole environment of the process; nil inherits Kovan's.
    ///   - workingDirectory: where the process runs; nil inherits Kovan's.
    static func run(
        executable: URL, arguments: [String], input: Data, timeout: Duration, outputLimit: Int,
        environment: [String: String]? = nil, workingDirectory: URL? = nil
    ) async throws -> Outcome {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let workingDirectory { process.currentDirectoryURL = workingDirectory }
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()

        return await withCheckedContinuation { continuation in
            let state = RunState()
            let group = DispatchGroup()
            let queue = DispatchQueue.global(qos: .utility)

            queue.async(group: group) {
                // Ignore a closed pipe: the remote side may exit before it read everything.
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
            queue.async(group: group) {
                let (data, cut) = read(stdout.fileHandleForReading, limit: outputLimit)
                state.setOutput(data, truncated: cut)
                if cut { process.terminate() }
            }
            queue.async(group: group) {
                let (data, _) = read(stderr.fileHandleForReading, limit: errorLimit)
                state.setError(data)
            }
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            queue.asyncAfter(deadline: .now() + seconds) {
                guard process.isRunning else { return }
                state.markTimedOut()
                process.terminate()
            }
            group.notify(queue: queue) {
                process.waitUntilExit()
                continuation.resume(returning: state.outcome(status: process.terminationStatus))
            }
        }
    }

    /// Reads until end of file or until `limit` bytes; reports whether the limit cut the stream.
    private static func read(_ handle: FileHandle, limit: Int) -> (Data, Bool) {
        var data = Data()
        while true {
            guard let chunk = try? handle.read(upToCount: 64 * 1024), !chunk.isEmpty else { return (data, false) }
            data.append(chunk)
            if data.count >= limit { return (data.prefix(limit), true) }
        }
    }

    /// Results gathered by the reader queues.
    private final class RunState: @unchecked Sendable {
        // @unchecked: every field is read and written only under `lock`.
        private let lock = NSLock()
        private var output = Data()
        private var error = Data()
        private var truncated = false
        private var timedOut = false

        func setOutput(_ data: Data, truncated: Bool) {
            lock.withLock {
                output = data
                self.truncated = truncated
            }
        }

        func setError(_ data: Data) { lock.withLock { error = data } }
        func markTimedOut() { lock.withLock { timedOut = true } }

        func outcome(status: Int32) -> Outcome {
            lock.withLock {
                Outcome(
                    status: status, standardOutput: output, standardError: error,
                    timedOut: timedOut, truncated: truncated)
            }
        }
    }
}
