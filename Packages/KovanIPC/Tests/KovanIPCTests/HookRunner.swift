import Foundation
import Testing

/// Builds the release `kovan-hook` once per test run and runs it as a child process.
enum HookBinary {
    /// The result of the one-time build: a path, or the reason there is none.
    static let location: Result<String, HookBuildError> = build()

    /// The repository root, derived from this file's location (Packages/KovanIPC/Tests/KovanIPCTests).
    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func build() -> Result<String, HookBuildError> {
        let package = repositoryRoot.appendingPathComponent("Tools/kovan-hook").path
        guard FileManager.default.fileExists(atPath: package + "/Package.swift") else {
            return .failure(HookBuildError(message: "Tools/kovan-hook not found at \(package)"))
        }
        let compile = shell(["swift", "build", "-c", "release", "--package-path", package])
        guard compile.status == 0 else {
            return .failure(HookBuildError(message: "swift build of kovan-hook failed:\n\(compile.output)"))
        }
        let binPath = shell(["swift", "build", "-c", "release", "--package-path", package, "--show-bin-path"])
        let directory = binPath.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last
        guard binPath.status == 0, let directory else {
            return .failure(HookBuildError(message: "cannot locate kovan-hook: \(binPath.output)"))
        }
        return .success(String(directory) + "/kovan-hook")
    }

    private static func shell(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, text(data))
    }
}

/// Why the hook binary is not available to the end-to-end tests.
struct HookBuildError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

/// What one run of the hook produced.
struct HookResult {
    var status: Int32
    var stdout: Data
    var stderr: Data
    var seconds: Double
    var pid: Int32
}

/// Runs the hook with an explicit environment; stdin, stdout and stderr go through files in `directory`.
func runHook(
    _ arguments: [String],
    environment: [String: String],
    stdin: Data = Data(),
    directory: TempDirectory
) async throws -> HookResult {
    let binary = try HookBinary.location.get()
    let inURL = URL(fileURLWithPath: directory.file("in-\(UUID().uuidString.prefix(6))"))
    let outURL = URL(fileURLWithPath: directory.file("out-\(UUID().uuidString.prefix(6))"))
    let errURL = URL(fileURLWithPath: directory.file("err-\(UUID().uuidString.prefix(6))"))
    try stdin.write(to: inURL)
    FileManager.default.createFile(atPath: outURL.path, contents: nil)
    FileManager.default.createFile(atPath: errURL.path, contents: nil)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = arguments
    process.environment = environment
    process.standardInput = try FileHandle(forReadingFrom: inURL)
    process.standardOutput = try FileHandle(forWritingTo: outURL)
    process.standardError = try FileHandle(forWritingTo: errURL)
    let started = ContinuousClock.now
    let pid: Int32 = try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { _ in }
        do {
            try process.run()
            continuation.resume(returning: process.processIdentifier)
        } catch {
            continuation.resume(throwing: error)
        }
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.global().async {
            process.waitUntilExit()
            continuation.resume()
        }
    }
    let elapsed = ContinuousClock.now - started
    return HookResult(
        status: process.terminationStatus,
        stdout: (try? Data(contentsOf: outURL)) ?? Data(),
        stderr: (try? Data(contentsOf: errURL)) ?? Data(),
        seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18,
        pid: pid
    )
}
