/// The fields of a `hook_event` request as `kovan-hook` knows them.
public struct WireHookRequest: Sendable {
    /// Session UUID string (`KOVAN_SESSION_ID`).
    public var session: String
    /// Session token (`KOVAN_TOKEN`).
    public var token: String
    /// The agent name as given on the command line.
    public var agent: String
    /// The CLI's own event name.
    public var event: String
    /// Process ID of the hook.
    public var pid: Int32
    /// Process ID of the hook's parent (the CLI).
    public var ppid: Int32
    /// Unix time in milliseconds.
    public var timestampMillis: Int64
    /// Whether the hook waits for a `decision` response.
    public var wantsDecision: Bool
    /// The payload as a JSON value, already prepared by ``WireEnvelope/payloadValue(stdin:truncated:)``.
    public var payload: [UInt8]

    /// Creates a request.
    public init(
        session: String,
        token: String,
        agent: String,
        event: String,
        pid: Int32,
        ppid: Int32,
        timestampMillis: Int64,
        wantsDecision: Bool,
        payload: [UInt8]
    ) {
        self.session = session
        self.token = token
        self.agent = agent
        self.event = event
        self.pid = pid
        self.ppid = ppid
        self.timestampMillis = timestampMillis
        self.wantsDecision = wantsDecision
        self.payload = payload
    }
}

/// Builds the wire form of a request without Foundation.
public enum WireEnvelope {
    /// Serialises `request` as one JSON line including the terminator.
    public static func hookEventLine(_ request: WireHookRequest) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(request.payload.count + 512)
        out.append(contentsOf: "{\"v\":\(Wire.schemaVersion),\"type\":\"\(Wire.hookEventType)\",\"session\":".utf8)
        WireJSON.appendString(Array(request.session.utf8), to: &out)
        out.append(contentsOf: ",\"token\":".utf8)
        WireJSON.appendString(Array(request.token.utf8), to: &out)
        out.append(contentsOf: ",\"agent\":".utf8)
        WireJSON.appendString(Array(request.agent.utf8), to: &out)
        out.append(contentsOf: ",\"event\":".utf8)
        WireJSON.appendString(Array(request.event.utf8), to: &out)
        let seconds = request.timestampMillis / 1000
        let millis = request.timestampMillis % 1000
        let padded = millis < 10 ? "00\(millis)" : (millis < 100 ? "0\(millis)" : "\(millis)")
        let tail = ",\"pid\":\(request.pid),\"ppid\":\(request.ppid),\"ts\":\(seconds).\(padded)"
        out.append(contentsOf: tail.utf8)
        out.append(contentsOf: ",\"wantsDecision\":\(request.wantsDecision),\"payload\":".utf8)
        out.append(contentsOf: request.payload)
        out.append(UInt8(ascii: "}"))
        out.append(Wire.lineTerminator)
        return out
    }

    /// Turns the CLI's stdin into the JSON value embedded under `payload`.
    ///
    /// Non-empty input that starts with `{` or `[` (after whitespace) and was not truncated is
    /// embedded as is, with raw line feeds (insignificant whitespace in valid JSON) turned into
    /// spaces so the message stays one line. Anything else becomes a JSON string.
    public static func payloadValue(stdin: [UInt8], truncated: Bool) -> [UInt8] {
        if !truncated, let first = stdin.first(where: { !WireJSON.isWhitespace($0) }),
            first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
        {
            return stdin.map { $0 == 0x0A || $0 == 0x0D ? 0x20 : $0 }
        }
        var out: [UInt8] = []
        WireJSON.appendString(stdin, to: &out, maxBytes: Wire.maxPayloadBytes)
        return out
    }

    /// Extracts the text to print from a `decision` response line.
    ///
    /// Returns `nil` when the line is not a decision or carries no `stdout`.
    public static func decisionStdout(fromLine line: [UInt8]) -> [UInt8]? {
        line.withUnsafeBufferPointer { bytes in
            guard let typeRange = WireJSON.valueRange(forTopLevelKey: "type", in: bytes),
                let typeBytes = WireJSON.decodeString(in: bytes, range: typeRange),
                typeBytes.elementsEqual(Wire.decisionType.utf8),
                let range = WireJSON.valueRange(forTopLevelKey: "stdout", in: bytes)
            else { return nil }
            return WireJSON.decodeString(in: bytes, range: range)
        }
    }
}
