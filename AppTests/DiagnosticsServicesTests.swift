import Foundation
import KovanCore
import KovanIPC
import Testing

@testable import Kovan

/// The diagnostic bundle's services (design §23.1), against this machine: they read versions, tools and
/// counters — nothing of the user's.
@Suite("Diagnostics services", .timeLimit(.minutes(1)))
struct DiagnosticsServicesTests {
    private func services(counters: BridgeDiagnostics? = nil, spawns: [Double] = []) -> DiagnosticsServices {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-diag-\(UUID().uuidString)")
        let locations = DataLocation(
            isBundled: false, directory: directory, profilesDirectory: directory, hookPath: nil, cliPath: nil,
            accountsHome: nil)
        return DiagnosticsServices(
            profiles: ProfileServices(locations: locations), bridgeCounters: { counters }, spawnTimes: { spawns })
    }

    @Test("versions name the app, the system and the machine")
    func versions() {
        let entries = services().versions()
        #expect(entries.map(\.label) == ["Kovan", "macOS", "hardware", "processors", "memory", "language"])
        #expect(entries.allSatisfy { !$0.value.isEmpty })
        #expect(entries[1].value.contains("Version"))
    }

    @Test("every tool Kovan uses is reported as found, with what it says of itself, or as not found")
    func tools() async {
        let entries = await services().tools()
        #expect(entries.map(\.label) == ["git", "gh", "adb", "emulator", "simctl"])
        for entry in entries {
            let known = entry.value == "found" || entry.value == "not found"
            #expect(known || entry.value.count > 3, "\(entry.label): \(entry.value)")
            #expect(!entry.value.contains("/Users/"), "no path of the user's")
        }
    }

    @Test("the bridge's counters are named one by one; without a bridge the bundle says so")
    func bridge() {
        var counters = BridgeDiagnostics()
        counters.accepted = 41
        counters.rejected = [.unknownPeer: 2]
        counters.controlAccepted = 5
        let entries = services(counters: counters).bridge()
        #expect(entries.first == .init("events accepted", "41"))
        #expect(entries.contains(.init("events rejected", "unknownPeer 2")))
        #expect(entries.contains(.init("control requests accepted", "5")))
        #expect(services().bridge() == [.init("state", "not running")])
    }

    @Test("performance holds this process's footprint and the last session starts")
    func performance() {
        let entries = services(spawns: [41.2, 38.7]).performance()
        #expect(entries.first?.label == "memory footprint" && entries.first?.value.hasSuffix(" MB") == true)
        #expect(entries.contains(.init("last session starts", "41, 39 ms")))
        #expect(services().performance().contains(.init("last session starts", "none")))
    }

    @Test("settings are a fixed list of switches, each on, off or default")
    func settings() {
        let entries = services().settings()
        #expect(entries.map(\.label) == ["automatic update checks", "beta updates", "approval sound"])
        #expect(entries.allSatisfy { ["on", "off", "default"].contains($0.value) })
    }

    @Test("reading the log does not fail, and holds at most what was asked for")
    func log() async {
        let lines = await services().log(limit: 5)
        #expect(lines.count <= 5)
    }

    @Test(
        "hook state: not installed, installed, installed with approvals, out of date",
        arguments: [AgentKind.claudeCode, .codex])
    func hookState(agent: AgentKind) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-diag-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let locations = DataLocation(
            isBundled: false, directory: directory, profilesDirectory: directory, hookPath: nil, cliPath: nil,
            accountsHome: nil)
        let profiles = ProfileServices(locations: locations)
        let services = DiagnosticsServices(profiles: profiles, bridgeCounters: { nil }, spawnTimes: { [] })
        let configuration = directory.appendingPathComponent("profile")
        try profiles.createDirectory(configuration)
        let profile = AccountProfile(
            id: AccountID(), displayName: "Gizli", badgeLetter: "G", colorToken: "account.teal",
            provider: agent == .codex ? .openai : .anthropic, agent: agent, configDirectory: configuration,
            defaultModelID: nil)

        #expect(services.hookState(of: profile) == "not installed")
        let report = try profiles.installHooks(for: profile, decidesApprovals: false)
        #expect(services.hookState(of: profile) == "installed")
        try profiles.installHooks(for: profile, decidesApprovals: true)
        #expect(services.hookState(of: profile) == "installed (approvals on the card)")

        // What an older Kovan wrote: its marker is there, but installing would change the file.
        let file = report.configurationFile
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("KOVAN_HOOK"))
        let older = text.replacingOccurrences(
            of: " PermissionRequest --decision-timeout", with: " Older --decision-timeout")
        #expect(older != text)
        try Data(older.utf8).write(to: file, options: .atomic)
        #expect(services.hookState(of: profile) == "out of date")
        try Data(text.utf8).write(to: file, options: .atomic)
        try profiles.uninstallHooks(from: profile)
        #expect(services.hookState(of: profile) == "not installed")
    }

    @Test("the scrubber takes this user out of a line")
    func scrub() {
        let scrubbed = services().scrub("opened \(NSHomeDirectory())/Projeler/x for someone@example.com")
        #expect(scrubbed == "opened ~/<path> for <email>")
    }

    @Test("a saved bundle is named by when it was made")
    @MainActor
    func fileName() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 15
        components.hour = 14
        components.minute = 5
        let date = Calendar.current.date(from: components) ?? Date()
        #expect(DiagnosticsWindowController.fileName(at: date) == "kovan-diagnostics-20261215-1405.md")
    }

    @Test("the spawn timer keeps the last starts for the bundle")
    func spawnTimes() {
        let timing = SpawnTiming(environment: [:])
        #expect(timing.recent.isEmpty)
        for _ in 0..<(SpawnTiming.kept + 3) {
            let session = SessionID(raw: UUID())
            timing.begin(session)
            timing.end(session)
        }
        #expect(timing.recent.count == SpawnTiming.kept)
        #expect(timing.recent.allSatisfy { $0 >= 0 })
    }
}
