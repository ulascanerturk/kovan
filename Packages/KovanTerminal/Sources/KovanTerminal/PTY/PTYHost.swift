import Darwin
import Foundation
import KovanCore

/// An error from starting a child on a PTY.
public enum PTYError: LocalizedError, Equatable {
    /// `forkpty` failed with the given `errno`.
    case spawnFailed(errno: Int32)

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .spawnFailed(let code):
            return "Could not start the process on a new terminal (\(String(cString: strerror(code))))."
        }
    }
}

/// Starts and ends child processes on PTYs.
///
/// Each child gets its own handle, IO queue and write queue, so one session cannot stall another.
public actor PTYHost {
    private var handles: [UUID: PTYHandle] = [:]

    /// Creates a host.
    public init() {}

    /// Starts `spec.executable` on a new PTY.
    /// - Parameters:
    ///   - spec: executable, arguments, working directory, the complete environment and the initial grid size.
    ///   - onOutput: called on the session's IO queue with each batch of output.
    ///   - onExit: called once on the session's IO queue after the last batch, when the child has been reaped.
    /// - Returns: the handle used to write, resize and terminate.
    public func spawn(
        _ spec: SpawnSpec,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) throws -> PTYHandle {
        let child = try Self.forkOnPTY(spec)
        let handle = PTYHandle(
            processID: child.processID, primaryFD: child.primaryFD, secondaryFD: child.secondaryFD,
            onOutput: onOutput, onExit: onExit)
        handles[handle.id] = handle
        return handle
    }

    /// Ends the child: `SIGHUP`, then `SIGTERM`, then `SIGKILL`, waiting `grace` after each of the first two.
    /// Returns once the child has been reaped.
    public func terminate(_ handle: PTYHandle, grace: Duration = .seconds(2)) async {
        defer { handles[handle.id] = nil }
        for signal in [SIGHUP, SIGTERM] {
            guard handle.exit == nil else { return }
            handle.signalGroups(signal)
            if await Self.waitForExit(of: handle, timeout: grace) { return }
        }
        handle.signalGroups(SIGKILL)
        _ = await Self.waitForExit(of: handle, timeout: .seconds(5))
    }

    /// Ends every child this host started.
    public func terminateAll(grace: Duration = .seconds(2)) async {
        let all = Array(handles.values)
        await withTaskGroup(of: Void.self) { group in
            for handle in all {
                group.addTask { await self.terminate(handle, grace: grace) }
            }
        }
    }

    /// Forgets a handle whose child ended by itself.
    public func release(_ handle: PTYHandle) {
        handles[handle.id] = nil
    }

    private static func waitForExit(of handle: PTYHandle, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while handle.exit == nil {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// `forkpty` + `execve`. Everything the child touches is prepared before the fork, because only
    /// async-signal-safe calls are allowed between the two.
    ///
    /// The child waits before `execve` until this process holds the child side open (``openSecondary(of:)``): a
    /// command that was done before that ended with its output lost.
    private static func forkOnPTY(
        _ spec: SpawnSpec
    ) throws -> (processID: pid_t, primaryFD: Int32, secondaryFD: Int32) {
        let executable = strdup(spec.executable)
        let directory = strdup(spec.workingDirectory.path)
        var arguments: [UnsafeMutablePointer<CChar>?] = ([spec.argv0 ?? spec.executable] + spec.arguments).map {
            strdup($0)
        }
        arguments.append(nil)
        var environment: [UnsafeMutablePointer<CChar>?] = spec.environment.map { strdup("\($0.key)=\($0.value)") }
        environment.append(nil)
        defer {
            free(executable)
            free(directory)
            for pointer in arguments { free(pointer) }
            for pointer in environment { free(pointer) }
        }

        var window = winsize(
            ws_row: UInt16(clamping: spec.initialSize.rows),
            ws_col: UInt16(clamping: spec.initialSize.cols),
            ws_xpixel: UInt16(clamping: spec.initialSize.pixelWidth),
            ws_ypixel: UInt16(clamping: spec.initialSize.pixelHeight)
        )
        var defaultAction = sigaction()
        defaultAction.__sigaction_u.__sa_handler = SIG_DFL
        sigemptyset(&defaultAction.sa_mask)
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)

        var gate: [Int32] = [-1, -1]
        guard pipe(&gate) == 0 else { throw PTYError.spawnFailed(errno: errno) }
        let (gateRead, gateWrite) = (gate[0], gate[1])
        defer {
            close(gateRead)
            close(gateWrite)
        }
        _ = fcntl(gateRead, F_SETFD, FD_CLOEXEC)
        _ = fcntl(gateWrite, F_SETFD, FD_CLOEXEC)

        var descriptor: Int32 = -1
        let processID = forkpty(&descriptor, nil, nil, &window)
        if processID < 0 {
            throw PTYError.spawnFailed(errno: errno)
        }
        if processID == 0 {
            // Child. Signal dispositions and the signal mask survive exec; give the program defaults.
            var number: Int32 = 1
            while number < NSIG {
                if number != SIGKILL && number != SIGSTOP {
                    _ = sigaction(number, &defaultAction, nil)
                }
                number += 1
            }
            _ = sigprocmask(SIG_SETMASK, &emptyMask, nil)
            // A byte, not the end of the pipe: a child forked meanwhile may hold the writing end as well.
            var go: UInt8 = 0
            while read(gateRead, &go, 1) == -1 && errno == EINTR {}
            _ = chdir(directory)
            _ = execve(executable, arguments, environment)
            _exit(127)
        }

        // The descriptor must not leak into children started later.
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        let secondary = openSecondary(of: descriptor)
        var go: UInt8 = 1
        while write(gateWrite, &go, 1) == -1 && errno == EINTR {}
        return (processID, descriptor, secondary)
    }

    /// Opens the child side of the PTY in this process as well.
    ///
    /// macOS discards output the child wrote but nobody has read yet once the last descriptor of the
    /// child side closes, so a short-lived command could end with its output lost. Holding the child
    /// side open until the exit has been handled keeps that output readable. Returns -1 on failure,
    /// in which case the handle works as before, without the guarantee.
    private static func openSecondary(of primary: Int32) -> Int32 {
        var name = [CChar](repeating: 0, count: 128)
        guard ptsname_r(primary, &name, name.count) == 0 else { return -1 }
        return open(name, O_RDWR | O_NOCTTY | O_CLOEXEC)
    }
}
