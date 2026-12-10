import Darwin
import Dispatch
import Foundation
import KovanCore
import os

/// How a PTY child ended.
public enum PTYExit: Sendable, Equatable {
    /// The process exited with a status code.
    case exited(code: Int32)
    /// The process was ended by a signal.
    case signaled(signal: Int32)
}

/// One child process on its own PTY.
///
/// Created by ``PTYHost/spawn(_:onOutput:onExit:)``. Writing and resizing are safe from any thread
/// and never block the caller; output and the exit are delivered on the session's IO queue.
public final class PTYHandle: Sendable, Hashable {
    /// Identity of this handle.
    public let id = UUID()
    /// Process identifier of the child; it leads its own session and process group.
    public let processID: Int32

    private let primaryFD: Int32
    /// The child side, held open until the exit has been handled so no output is lost; -1 when unavailable.
    private let secondaryFD: Int32
    private let ioQueue: DispatchQueue
    private let writeQueue: DispatchQueue
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var exit: PTYExit?
        var closed = false
    }

    /// Longest time the reader keeps polling after `EAGAIN` during a flood, in nanoseconds (ADR-0012).
    private static let lingerNanoseconds: UInt64 = 100_000
    private static let batchCapacity = 64 * 1024
    /// A Darwin PTY returns about this many bytes per read; a batch at least this large means a flood.
    private static let floodThreshold = 1024
    /// Output that follows the previous batch within this time also counts as a flood, in nanoseconds.
    private static let floodWindowNanoseconds: UInt64 = 500_000

    init(
        processID: Int32,
        primaryFD: Int32,
        secondaryFD: Int32,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) {
        self.processID = processID
        self.primaryFD = primaryFD
        self.secondaryFD = secondaryFD
        ioQueue = DispatchQueue(label: "app.kovan.pty.io.\(processID)", qos: .userInteractive)
        writeQueue = DispatchQueue(label: "app.kovan.pty.write.\(processID)", qos: .userInteractive)
        startReading(onOutput: onOutput, onExit: onExit)
    }

    /// The exit of the child, once it has ended and been reaped.
    public var exit: PTYExit? {
        state.withLock { $0.exit }
    }

    /// Process group in the foreground of the terminal, or nil once the PTY is closed.
    public var foregroundProcessGroup: Int32? {
        guard !state.withLock({ $0.closed }) else { return nil }
        let group = tcgetpgrp(primaryFD)
        return group > 0 ? group : nil
    }

    /// Queues input bytes for the child. Order is preserved; a slow reader delays later writes, not the caller.
    public func write(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        writeQueue.async { [self] in
            guard !state.withLock({ $0.closed }) else { return }
            bytes.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                var offset = 0
                while offset < buffer.count {
                    let count = Darwin.write(primaryFD, base + offset, buffer.count - offset)
                    if count > 0 {
                        offset += count
                    } else if errno == EAGAIN {
                        var descriptor = pollfd(fd: primaryFD, events: Int16(POLLOUT), revents: 0)
                        _ = poll(&descriptor, 1, 100)
                        if state.withLock({ $0.closed }) { return }
                    } else if errno != EINTR {
                        return
                    }
                }
            }
        }
    }

    /// Tells the kernel, and through `SIGWINCH` the child, the new grid size.
    public func resize(_ size: TerminalSize) {
        guard !state.withLock({ $0.closed }) else { return }
        var window = winsize(
            ws_row: UInt16(clamping: size.rows),
            ws_col: UInt16(clamping: size.cols),
            ws_xpixel: UInt16(clamping: size.pixelWidth),
            ws_ypixel: UInt16(clamping: size.pixelHeight)
        )
        _ = ioctl(primaryFD, TIOCSWINSZ, &window)
    }

    /// Sends a signal to the child's process group and to the terminal's foreground group.
    func signalGroups(_ signal: Int32) {
        guard exit == nil else { return }
        let foreground = foregroundProcessGroup
        if killpg(processID, signal) != 0 {
            // Right after the fork the child has not created its own process group yet.
            kill(processID, signal)
        }
        if let foreground, foreground != processID {
            killpg(foreground, signal)
        }
    }

    // MARK: Reading and exit

    private func startReading(
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) {
        let descriptor = primaryFD
        let secondary = secondaryFD
        let buffer = ReadBuffer(capacity: Self.batchCapacity)
        let readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: ioQueue)
        let processSource = DispatchSource.makeProcessSource(identifier: processID, eventMask: .exit, queue: ioQueue)

        readSource.setEventHandler {
            if Self.readBatch(from: descriptor, into: buffer, linger: true, deliver: onOutput) == .endOfFile {
                // Every descriptor of the child side is closed. A read source at end-of-file fires
                // without pause, so stop it now; the process source still reports the exit.
                readSource.cancel()
            }
        }
        readSource.setCancelHandler { [state] in
            state.withLock { $0.closed = true }
            close(descriptor)
        }

        // Runs on the IO queue. Never blocks: a child that is exiting waits in the kernel until the
        // output it wrote has been read, and that reading happens on this same queue. So drain first,
        // then ask without waiting, and come back shortly if the child is not reapable yet.
        @Sendable func reap(retrying: Bool) {
            guard !buffer.reaped else { return }
            if !state.withLock({ $0.closed }) {
                while Self.readBatch(from: descriptor, into: buffer, linger: false, deliver: onOutput) == .more {}
            }
            var status: Int32 = 0
            var result: pid_t
            repeat {
                result = waitpid(processID, &status, WNOHANG)
            } while result == -1 && errno == EINTR
            guard result == processID else {
                if retrying {
                    ioQueue.asyncAfter(deadline: .now() + .milliseconds(1)) { reap(retrying: true) }
                }
                return
            }
            buffer.reaped = true
            let exit = Self.decode(status)
            // Whatever the child wrote in its last moments; the held child side keeps it readable.
            if !state.withLock({ $0.closed }) {
                while Self.readBatch(from: descriptor, into: buffer, linger: false, deliver: onOutput) == .more {}
            }
            if secondary >= 0 { close(secondary) }
            state.withLock { $0.exit = exit }
            processSource.cancel()
            readSource.cancel()
            onExit(exit)
        }
        // The exit event says the child is on its way out; keep trying until it has been reaped.
        processSource.setEventHandler { reap(retrying: true) }

        readSource.resume()
        processSource.resume()
        // A child that ended before the process source was registered produces no exit event.
        ioQueue.async { reap(retrying: false) }
    }

    private enum ReadResult {
        /// A batch was delivered; more may follow.
        case more
        /// Nothing is available right now.
        case drained
        /// The child side of the PTY is closed.
        case endOfFile
    }

    /// Reads and delivers one batch.
    private static func readBatch(
        from descriptor: Int32,
        into buffer: ReadBuffer,
        linger: Bool,
        deliver: (([UInt8]) -> Void)
    ) -> ReadResult {
        var filled = 0
        var endOfFile = false
        var lastProgress = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        // Keep small interactive output moving; gather only during a flood: a full kernel chunk in
        // this batch, or output that follows the previous batch at once.
        let followsPreviousBatch = lastProgress &- buffer.lastDelivery < floodWindowNanoseconds
        while filled < buffer.capacity {
            let count = read(descriptor, buffer.pointer + filled, buffer.capacity - filled)
            if count > 0 {
                filled += count
                lastProgress = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                endOfFile = true  // end of file, or EIO once the child side is closed
                break
            } else if errno == EAGAIN {
                let waited = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - lastProgress
                let flood = filled >= floodThreshold || (filled > 0 && followsPreviousBatch)
                if !linger || !flood || waited >= lingerNanoseconds { break }
            }
        }
        if filled > 0 {
            deliver(Array(UnsafeBufferPointer(start: buffer.pointer, count: filled)))
            buffer.lastDelivery = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        }
        if endOfFile { return .endOfFile }
        return filled > 0 ? .more : .drained
    }

    private static func decode(_ status: Int32) -> PTYExit {
        let signal = status & 0x7f
        if signal == 0 {
            return .exited(code: (status >> 8) & 0xff)
        }
        return .signaled(signal: signal)
    }

    // MARK: Hashable

    /// Two handles are equal when they are the same handle.
    public static func == (lhs: PTYHandle, rhs: PTYHandle) -> Bool {
        lhs.id == rhs.id
    }

    /// Hashes the identity of the handle.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// The read buffer and the reaped flag of one session.
///
/// `@unchecked Sendable`: everything here is touched only on the session's serial IO queue.
private final class ReadBuffer: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<UInt8>
    let capacity: Int
    /// When the last batch was handed over, on the uptime clock.
    var lastDelivery: UInt64 = 0
    /// Whether the child has been reaped.
    var reaped = false

    init(capacity: Int) {
        self.capacity = capacity
        pointer = .allocate(capacity: capacity)
    }

    deinit {
        pointer.deallocate()
    }
}
