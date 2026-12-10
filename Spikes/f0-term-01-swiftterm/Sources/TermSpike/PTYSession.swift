import Darwin
import Dispatch
import Foundation

/// Minimal PTY host for the spike: `forkpty` + a non-blocking read source on a
/// dedicated IO queue, following the design's PTY section. One instance per child.
///
/// `@unchecked Sendable`: `masterFD` and `pid` are immutable after `init`; the read
/// source and its buffer are touched only on `ioQueue`.
final class PTYSession: @unchecked Sendable {
    enum SpawnError: Error {
        case forkptyFailed(errno: Int32)
    }

    let masterFD: Int32
    let pid: pid_t

    private let ioQueue: DispatchQueue
    private var readSource: DispatchSourceRead?

    /// - Parameters:
    ///   - lingerNanos: during a flood (the batch already holds a full kernel
    ///     chunk) the reader keeps polling this long after `EAGAIN` before it
    ///     hands the batch over, so batches grow beyond the 1 KiB a Darwin PTY
    ///     returns per read. Single keystroke echoes are never delayed. 0 disables.
    ///   - onData: called on the IO queue with one batch of child output.
    ///   - onExit: called on the IO queue once, after the last batch.
    init(
        executable: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: String,
        cols: UInt16,
        rows: UInt16,
        ioQueue: DispatchQueue,
        lingerNanos: UInt64 = 100_000,
        onData: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws {
        self.ioQueue = ioQueue

        // Everything the child touches is allocated before the fork: between
        // `forkpty` and `execve` only async-signal-safe calls are allowed.
        let cExecutable = strdup(executable)
        let cDirectory = strdup(workingDirectory)
        var cArguments: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) }
        cArguments.append(nil)
        var cEnvironment: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") }
        cEnvironment.append(nil)
        defer {
            free(cExecutable)
            free(cDirectory)
            cArguments.forEach { free($0) }
            cEnvironment.forEach { free($0) }
        }

        var size = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        var master: Int32 = -1
        let child = forkpty(&master, nil, nil, &size)
        if child < 0 {
            throw SpawnError.forkptyFailed(errno: errno)
        }
        if child == 0 {
            _ = chdir(cDirectory)
            _ = execve(cExecutable, cArguments, cEnvironment)
            _exit(127)
        }

        masterFD = master
        pid = child
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: master, queue: ioQueue)
        let batchCapacity = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: batchCapacity)
        source.setEventHandler { [weak source] in
            // A Darwin PTY hands back about 1 KiB per read; gather until the
            // batch is full or the kernel has nothing more.
            var filled = 0
            var finished = false
            var lastProgress = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            while filled < batchCapacity {
                let count = read(master, buffer + filled, batchCapacity - filled)
                if count > 0 {
                    filled += count
                    lastProgress = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                    finished = true  // EOF, or EIO once the child side is closed
                    break
                } else if errno == EAGAIN {
                    let waited = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - lastProgress
                    if filled < 1024 || waited >= lingerNanos { break }
                }
            }
            if filled > 0 {
                onData(Array(UnsafeBufferPointer(start: buffer, count: filled)))
            }
            if finished {
                source?.cancel()
            }
        }
        source.setCancelHandler {
            buffer.deallocate()
            close(master)
            var status: Int32 = 0
            while waitpid(child, &status, 0) == -1 && errno == EINTR {}
            onExit(status)
        }
        readSource = source
        source.resume()
    }

    /// Writes input bytes to the child. Small writes only (keystrokes); a short
    /// write is retried until the kernel takes everything.
    func write(_ bytes: [UInt8]) {
        bytes.withUnsafeBufferPointer { pointer in
            var offset = 0
            while offset < pointer.count {
                let count = Darwin.write(masterFD, pointer.baseAddress! + offset, pointer.count - offset)
                if count > 0 {
                    offset += count
                } else if errno != EAGAIN && errno != EINTR {
                    return
                }
            }
        }
    }

    func resize(cols: UInt16, rows: UInt16) {
        var size = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(masterFD, TIOCSWINSZ, &size)
    }

    func terminate() {
        kill(pid, SIGHUP)
    }
}
