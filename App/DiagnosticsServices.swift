import Darwin
import Foundation
import KovanCore
import KovanIPC
import KovanSecurity
import KovanTerminal
import KovanUI
import OSLog

/// What a diagnostic bundle reads from below the UI (design §23.1): versions, the tools Kovan uses, the
/// event bridge's counters, a few numbers about the process, the settings that are no secret and Kovan's
/// own log lines of this launch.
///
/// Read-only, and on a list: nothing here reads an environment variable, a prompt, a directory of the
/// user's or a secret. What it returns still goes through the scrubber before it is shown.
struct DiagnosticsServices: DiagnosticsServicing {
    /// Hook state and `--version` of a profile's CLI.
    let profiles: ProfileServices
    /// The event bridge's counters; nil when the app runs without agents (the demo).
    let bridgeCounters: @Sendable () -> BridgeDiagnostics?
    /// How long the last sessions took to start, in milliseconds, oldest first.
    let spawnTimes: @Sendable () -> [Double]

    private let scrubber = DiagnosticScrubber()

    // MARK: Versions

    func versions() -> [DiagnosticReport.Entry] {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return [
            .init("Kovan", "\(version) (\(build))"),
            .init("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
            .init("hardware", Self.systemValue("hw.model") ?? "unknown"),
            .init("processors", String(ProcessInfo.processInfo.activeProcessorCount)),
            .init("memory", "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB"),
            .init("language", bundle.preferredLocalizations.first ?? "unknown"),
        ]
    }

    private static func systemValue(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    // MARK: Tools

    func tools() async -> [DiagnosticReport.Entry] {
        await Task.detached(priority: .utility) { Self.probeTools() }.value
    }

    /// Whether each tool is there, and what it says its version is. `gh` is only looked for: it runs for
    /// one purpose, while the user shows pull requests (ADR-0024).
    private static func probeTools() -> [DiagnosticReport.Entry] {
        let git = GitLocator.find()
        let adb = AndroidDeviceBridge.findADB()
        let emulator = adb.map { $0.deletingLastPathComponent().deletingLastPathComponent() }
            .map { $0.appendingPathComponent("emulator/emulator") }
        let hasEmulator = emulator.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
        let xcrun = URL(fileURLWithPath: "/usr/bin/xcrun")
        return [
            .init("git", git.flatMap { firstLine(of: $0, ["--version"]) } ?? "not found"),
            .init("gh", GitHubPullRequestReader.findCLI() == nil ? "not found" : "found"),
            .init("adb", adb.flatMap { firstLine(of: $0, ["version"]) } ?? "not found"),
            .init("emulator", hasEmulator ? "found" : "not found"),
            .init("simctl", firstLine(of: xcrun, ["--find", "simctl"]) == nil ? "not found" : "found"),
        ]
    }

    /// The first line a tool prints, or nil when it is not there, fails or takes longer than five seconds.
    private static func firstLine(of executable: URL, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return nil }
        guard finished.wait(timeout: .now() + 5) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile().prefix(4096), encoding: .utf8)
        return text?.split(whereSeparator: \.isNewline).first.map { String($0.prefix(120)) }
    }

    // MARK: Event bridge

    func bridge() -> [DiagnosticReport.Entry] {
        guard let counters = bridgeCounters() else { return [.init("state", "not running")] }
        let rejected = counters.rejected.sorted { String(describing: $0.key) < String(describing: $1.key) }
            .map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return [
            .init("events accepted", String(counters.accepted)),
            .init("events rejected", rejected.isEmpty ? "0" : rejected),
            .init("events dropped by overflow", String(counters.droppedByOverflow)),
            .init("of those, not coalescable", String(counters.droppedNonCoalescable)),
            .init("decisions sent", String(counters.decisionsSent)),
            .init("decisions timed out", String(counters.decisionsTimedOut)),
            .init("decisions undeliverable", String(counters.decisionsUndeliverable)),
            .init("control requests accepted", String(counters.controlAccepted)),
            .init("control requests timed out", String(counters.controlTimedOut)),
        ]
    }

    // MARK: Performance

    func performance() -> [DiagnosticReport.Entry] {
        var entries: [DiagnosticReport.Entry] = []
        if let footprint = Self.memoryFootprint() {
            entries.append(.init("memory footprint", "\(footprint / 1_048_576) MB"))
        }
        entries.append(.init("thermal state", Self.name(of: ProcessInfo.processInfo.thermalState)))
        entries.append(.init("low power mode", ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"))
        let times = spawnTimes()
        let text = times.isEmpty ? "none" : times.map { String(format: "%.0f", $0) }.joined(separator: ", ") + " ms"
        entries.append(.init("last session starts", text))
        return entries
    }

    private static func memoryFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    private static func name(of state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    // MARK: Settings

    func settings() -> [DiagnosticReport.Entry] {
        let defaults = UserDefaults.standard
        func flag(_ key: String) -> String {
            defaults.object(forKey: key) == nil ? "default" : (defaults.bool(forKey: key) ? "on" : "off")
        }
        return [
            .init("automatic update checks", flag("SUEnableAutomaticChecks")),
            .init("beta updates", flag(UpdatePreferences.betaKey)),
            .init("approval sound", flag(SettingsServices.approvalSoundKey)),
        ]
    }

    // MARK: Log

    func log(limit: Int) async -> [DiagnosticReport.LogLine] {
        await Task.detached(priority: .utility) { Self.readLog(limit: limit) }.value
    }

    /// The last lines Kovan wrote to the system log in this launch (`app.kovan` only).
    private static func readLog(limit: Int) -> [DiagnosticReport.LogLine] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
            let entries = try? store.getEntries(
                at: store.position(timeIntervalSinceLatestBoot: 0),
                matching: NSPredicate(format: "subsystem == %@", "app.kovan"))
        else { return [] }
        let lines = entries.compactMap { entry -> DiagnosticReport.LogLine? in
            guard let entry = entry as? OSLogEntryLog else { return nil }
            return DiagnosticReport.LogLine(
                time: entry.date, level: name(of: entry.level), category: entry.category,
                message: String(entry.composedMessage.prefix(500)))
        }
        return Array(lines.suffix(limit))
    }

    private static func name(of level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        case .undefined: "undefined"
        @unknown default: "unknown"
        }
    }

    // MARK: Accounts

    /// Reads the profile's CLI configuration the way the hook step of the profile form does — a dry run —
    /// and says whether installing the hooks would change anything.
    func hookState(of profile: AccountProfile) -> String {
        guard let plain = try? profiles.previewHooks(for: profile, decidesApprovals: false) else { return "unknown" }
        if !plain.isChange { return "installed" }
        if let deciding = try? profiles.previewHooks(for: profile, decidesApprovals: true), !deciding.isChange {
            return "installed (approvals on the card)"
        }
        return plain.before?.contains("KOVAN_HOOK") == true ? "out of date" : "not installed"
    }

    func cliVersion(of profile: AccountProfile) async -> String {
        switch await profiles.checkVersion(of: profile) {
        case .version(let text): String(text.prefix(80))
        case .notFound: "not found"
        case .timedOut: "timed out"
        case .failed: "failed"
        }
    }

    func scrub(_ text: String) -> String {
        scrubber.scrub(text)
    }
}
