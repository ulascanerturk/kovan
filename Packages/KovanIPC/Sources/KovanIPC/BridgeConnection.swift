import Darwin
import Dispatch
import Foundation
import KovanIPCWire
import os

/// Splits a byte stream into lines with a length limit.
struct LineBuffer {
    enum Event: Equatable {
        case line(Data)
        case oversized
    }

    private var storage: [UInt8] = []
    private var scanFrom = 0
    private let limit: Int

    init(limit: Int) { self.limit = limit }

    /// Whether bytes of an unfinished line are buffered.
    var hasPartial: Bool { !storage.isEmpty }

    /// Adds bytes and returns the complete lines they finish; empty lines are skipped.
    mutating func append(_ chunk: ArraySlice<UInt8>) -> [Event] {
        storage.append(contentsOf: chunk)
        var events: [Event] = []
        while let newline = storage[scanFrom...].firstIndex(of: Wire.lineTerminator) {
            if newline > limit {
                events.append(.oversized)
                return events
            }
            if newline > 0 { events.append(.line(Data(storage[..<newline]))) }
            storage.removeSubrange(...newline)
            scanFrom = 0
        }
        scanFrom = storage.count
        if storage.count > limit { events.append(.oversized) }
        return events
    }
}

/// One accepted client connection. All mutable state is confined to ``queue``.
///
/// `@unchecked Sendable`: the I/O state is only touched on the server's serial queue; the only
/// field read from other threads is the open flag, which has its own lock.
final class BridgeConnection: @unchecked Sendable {
    let fd: Int32
    let peerPID: pid_t
    let queue: DispatchQueue
    var source: DispatchSourceRead?
    var lines = LineBuffer(limit: Wire.maxLineBytes)
    var deadline: DispatchTime?
    var onClose: (@Sendable (BridgeConnection) -> Void)?
    private let openFlag = OSAllocatedUnfairLock(initialState: true)

    init(fd: Int32, peerPID: pid_t, queue: DispatchQueue) {
        self.fd = fd
        self.peerPID = peerPID
        self.queue = queue
    }

    var isOpen: Bool { openFlag.withLock { $0 } }

    /// Closes the connection (queue only). Idempotent.
    func close() {
        let wasOpen = openFlag.withLock { open -> Bool in
            defer { open = false }
            return open
        }
        guard wasOpen else { return }
        source?.cancel()  // the cancel handler closes the descriptor
        source = nil
        onClose?(self)
        onClose = nil
    }

    /// The send buffer a local stream socket starts with, in bytes.
    static let defaultSendBuffer = 8192
    /// The largest send buffer asked for: the longest answer the bridge writes.
    static let maximumSendBuffer = 1_048_576

    /// Writes one line without blocking, then closes (queue only). Returns whether it was written whole.
    func writeAndClose(_ bytes: [UInt8]) -> Bool {
        defer { close() }
        guard isOpen else { return false }
        // The write never waits, so a long answer (a page snapshot, ADR-0029) must fit the send buffer:
        // the default holds 8 KB.
        if bytes.count > Self.defaultSendBuffer {
            var size = Int32(min(bytes.count + Self.defaultSendBuffer, Self.maximumSendBuffer))
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else {
                return false  // EAGAIN (client not reading), EPIPE, ...
            }
        }
        return true
    }
}
