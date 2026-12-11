import Foundation
import KovanAgents
import KovanCore
import KovanSecurity
import KovanTerminal
import KovanUI

/// The account screens' window onto the infrastructure: adapters, profile directories, the secret
/// store and the model catalog (`ProfileServicing`, ADR-0009).
///
/// It shares the secret store with the agent launcher, so a key written here is the one an agent
/// session reads at spawn. An unbundled development build uses an in-memory store and keeps profiles
/// under its data directory (`DataLocation`), never the Keychain or `~/.kovan`.
struct ProfileServices: ProfileServicing {
    private let adapters: AdapterRegistry
    private let catalog: ModelCatalog
    private let directories: ProfileDirectories
    private let secrets: any SecretStore
    private let inherited: [String: String]
    private let accountsHome: URL?

    /// Services over what the agent composition already built.
    @MainActor
    init(agents: AgentServices) {
        self.init(
            adapters: agents.adapters, catalog: agents.catalog, directories: agents.profiles, secrets: agents.secrets,
            accountsHome: agents.accountsHome)
    }

    /// Services for a run without agent composition (the demo workspace): nothing here reaches the Keychain.
    init(locations: DataLocation) {
        self.init(
            adapters: .standard, catalog: (try? ModelCatalog.bundled()) ?? ModelCatalog(),
            directories: ProfileDirectories(baseDirectory: locations.profilesDirectory),
            secrets: InMemorySecretStore(), accountsHome: locations.accountsHome)
    }

    private init(
        adapters: AdapterRegistry, catalog: ModelCatalog, directories: ProfileDirectories, secrets: any SecretStore,
        accountsHome: URL?
    ) {
        self.accountsHome = accountsHome
        self.adapters = adapters
        self.catalog = catalog
        self.directories = directories
        self.secrets = secrets
        inherited = ProcessInfo.processInfo.environment
    }

    var supportedAgents: Set<AgentKind> {
        Set([AgentKind.claudeCode, .codex, .geminiCLI].filter { adapters.adapter(for: $0) != nil })
    }

    func proposedDirectory(displayName: String, agent: AgentKind) -> URL {
        directories.proposedDirectory(displayName: displayName, agent: agent)
    }

    func createDirectory(_ directory: URL) throws {
        try directories.create(directory)
    }

    // MARK: Hooks

    func previewHooks(for profile: AccountProfile, decidesApprovals: Bool) throws -> HookInstallReport {
        try adapter(for: profile).installHooks(
            into: profile, options: Self.options(dryRun: true, decidesApprovals: decidesApprovals))
    }

    @discardableResult
    func installHooks(for profile: AccountProfile, decidesApprovals: Bool) throws -> HookInstallReport {
        try adapter(for: profile).installHooks(
            into: profile, options: Self.options(dryRun: false, decidesApprovals: decidesApprovals))
    }

    private static func options(dryRun: Bool, decidesApprovals: Bool) -> HookInstallOptions {
        HookInstallOptions(
            dryRun: dryRun,
            decisionTimeoutMilliseconds: decidesApprovals ? ApprovalTiming.hookWaitMilliseconds : nil)
    }

    func uninstallHooks(from profile: AccountProfile) throws {
        let adapter = try adapter(for: profile)
        // Removal on a profile that never had a configuration file would create one; look first.
        let preview = try adapter.uninstallHooks(from: profile, options: HookInstallOptions(dryRun: true))
        guard preview.before != nil, preview.isChange else { return }
        _ = try adapter.uninstallHooks(from: profile, options: HookInstallOptions())
    }

    private func adapter(for profile: AccountProfile) throws -> any AgentAdapter {
        guard let adapter = adapters.adapter(for: profile.agent) else { throw ProfileServiceError.noAdapter }
        return adapter
    }

    // MARK: Secrets

    func apiKeyVariable(for agent: AgentKind) -> String? {
        agent == .claudeCode ? "ANTHROPIC_API_KEY" : nil
    }

    func storeSecret(_ value: String, variable: String, for account: AccountID) throws -> KeychainRef {
        let reference = KeychainSecretStore.reference(for: account)
        try secrets.write(value, for: reference)
        return reference
    }

    func deleteSecrets(of profile: AccountProfile) throws {
        var failure: (any Error)?
        for reference in profile.secretRefs.values {
            do { try secrets.delete(reference) } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }

    // MARK: Directory

    func removeDirectory(of profile: AccountProfile) throws {
        // A linked account's directory is the user's own; only what Kovan created is ever deleted.
        guard ownsDirectory(of: profile) else { return }
        guard let directory = profile.configDirectory,
            FileManager.default.fileExists(atPath: directory.path)
        else { return }
        try directories.remove(directory)
        // `<base>/<slug>/claude` lives in a folder of its own; drop it when it is empty now.
        let parent = directory.deletingLastPathComponent()
        let isBase = parent.standardizedFileURL == directories.baseDirectory.standardizedFileURL
        if !isBase, directories.contains(parent),
            (try? FileManager.default.contentsOfDirectory(atPath: parent.path))?.isEmpty == true
        {
            try directories.remove(parent)
        }
    }

    // MARK: Existing accounts

    func existingAccounts(for agent: AgentKind) -> [ExistingClaudeAccount] {
        guard agent == .claudeCode, let accountsHome else { return [] }
        return ClaudeAccountDiscovery.accounts(home: accountsHome)
    }

    func resolveExistingAccount(_ text: String, agent: AgentKind) -> ExistingClaudeAccount? {
        guard agent == .claudeCode, let accountsHome else { return nil }
        return ClaudeAccountDiscovery.resolve(text, home: accountsHome)
    }

    func ownsDirectory(of profile: AccountProfile) -> Bool {
        profile.configDirectory.map(directories.contains) ?? false
    }

    // MARK: Models and version

    func localModels(on server: LocalModelServer) async -> Result<[CatalogModel], LocalModelListError> {
        await LocalModelClient().models(on: server)
    }

    func models(for profile: AccountProfile) -> [ModelRef] {
        // A local profile's models are its server's; the launcher reads them from the app model.
        if profile.isLocal {
            return profile.defaultModelID.map { [ModelRef(id: $0, displayName: $0, provider: profile.provider)] } ?? []
        }
        return catalog.models(for: profile.provider).map {
            ModelRef(id: $0.id, displayName: $0.display, provider: profile.provider)
        }
    }

    func checkVersion(of profile: AccountProfile) async -> CLIVersionResult {
        guard let adapter = adapters.adapter(for: profile.agent),
            let plan = try? adapter.launchPlan(profile: profile, model: nil, resume: nil),
            let command = plan.command.first
        else { return .failed(ProfileServiceError.noAdapter.localizedDescription) }
        // The same shell and flags the launcher uses, so `PATH` resolves the same way. Secrets are not
        // needed to print a version and are left out.
        let environment = inherited.merging(plan.environment) { _, added in added }
        return await VersionProbe.run(
            shell: LoginShell.path(), commandLine: "exec '\(command)' --version", environment: environment,
            timeout: 10)
    }
}

/// An error from the account services.
enum ProfileServiceError: LocalizedError {
    case noAdapter
    /// No existing account was found for a short code.
    case noSuchAccount(String)

    var errorDescription: String? {
        switch self {
        case .noAdapter: KovanStrings.text("profile.error.noAdapter")
        case .noSuchAccount(let code): KovanStrings.format("accounts.link.notFound", code)
        }
    }
}

/// Runs `<cli> --version` through the login shell, with a timeout.
enum VersionProbe {
    static func run(
        shell: String, commandLine: String, environment: [String: String], timeout: TimeInterval
    ) async -> CLIVersionResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: runBlocking(
                        shell: shell, commandLine: commandLine, environment: environment, timeout: timeout))
            }
        }
    }

    private static func runBlocking(
        shell: String, commandLine: String, environment: [String: String], timeout: TimeInterval
    ) -> CLIVersionResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-i", "-c", commandLine]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return .failed(error.localizedDescription)
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .timedOut
        }
        let standardOutput = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let standardError = String(bytes: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return interpret(status: process.terminationStatus, output: standardOutput, errors: standardError)
    }

    /// Reads the shell's answer: the last output line is the version; status 127 or a "not found"
    /// message means the CLI is not installed.
    static func interpret(status: Int32, output: String, errors: String) -> CLIVersionResult {
        func lastLine(_ text: String) -> String? {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty }
        }
        if status == 127 || errors.localizedCaseInsensitiveContains("command not found") { return .notFound }
        if status == 0 {
            return lastLine(output).map { .version(String($0.prefix(80))) } ?? .failed("no output")
        }
        return .failed(String((lastLine(errors) ?? lastLine(output) ?? "exit \(status)").prefix(120)))
    }
}
