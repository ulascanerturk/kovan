import Foundation
import KovanCore

/// Turns an adapter's launch plan into a complete `SpawnSpec`.
///
/// The CLI is started through the user's login shell (`<shell> -l -i -c 'exec <command>'`): agent CLIs
/// are installed on the user's `PATH`, which only the shell's start-up files know. Secrets are read
/// from the secret store here, at the last moment, and exist only in the returned environment.
public struct AgentLauncher: Sendable {
    private let secrets: any SecretStore

    /// Creates a launcher that reads secrets from `secrets`.
    public init(secrets: any SecretStore) {
        self.secrets = secrets
    }

    /// Builds the specification of the child process.
    /// - Parameters:
    ///   - plan: the adapter's command and environment additions.
    ///   - shellPath: absolute path of the user's login shell.
    ///   - baseEnvironment: the session environment (terminal identity, Kovan session link).
    ///   - workingDirectory: where the process starts.
    ///   - preparation: commands that run before the agent, in the same shell and in order, each as words
    ///     (a worktree being created, ADR-0031); the agent starts only if every one succeeded, and what they
    ///     print stays in the terminal.
    /// - Throws: `AgentLaunchError.missingSecret` when the Keychain has no value for a referenced secret.
    public func spawnSpec(
        for plan: AgentLaunchPlan,
        shellPath: String,
        baseEnvironment: [String: String],
        workingDirectory: URL,
        preparation: [[String]] = []
    ) throws -> SpawnSpec {
        var environment = baseEnvironment.merging(plan.environment) { _, added in added }
        for name in plan.removedEnvironment { environment[name] = nil }
        environment.merge(plan.pinnedEnvironment) { _, pinned in pinned }
        for (name, reference) in plan.secretEnvironment.sorted(by: { $0.key < $1.key }) {
            guard let value = try secrets.read(reference), !value.isEmpty else {
                throw AgentLaunchError.missingSecret(variable: name)
            }
            environment[name] = value
        }
        // The shell reads the user's startup files before it runs the command, and those may export
        // the very variables the plan removes or pins: `env` drops and sets them again right before the
        // CLI starts.
        let removals = plan.removedEnvironment.sorted().flatMap { ["-u", $0] }
        let pins = plan.pinnedEnvironment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let adjustments = removals + pins
        let command = adjustments.isEmpty ? plan.command : ["env"] + adjustments + plan.command
        let agent = "exec " + command.map(Self.shellQuoted).joined(separator: " ")
        let commandLine = (preparation.map { $0.map(Self.shellQuoted).joined(separator: " ") } + [agent])
            .joined(separator: " && ")
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent
        return SpawnSpec(
            executable: shellPath,
            argv0: "-" + shellName,
            arguments: ["-i", "-c", commandLine],
            workingDirectory: workingDirectory,
            environment: environment
        )
    }

    /// Quotes one argument for a POSIX shell; plain words are left as they are.
    static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./=:@%+,")
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// An error from preparing an agent launch.
public enum AgentLaunchError: LocalizedError, Equatable {
    /// The profile refers to a secret the Keychain does not hold. The value is never part of the error.
    case missingSecret(variable: String)

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .missingSecret(let variable):
            "The key for \(variable) is not in the Keychain. Open the account profile and enter it again."
        }
    }
}
