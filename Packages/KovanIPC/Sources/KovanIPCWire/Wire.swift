/// Constants the EventBridge server and the `kovan-hook` helper must agree on (schema version 1).
///
/// This module is Foundation-free on purpose: `kovan-hook` links it and must start in a few
/// milliseconds. Fields are only ever added as optional; an incompatible change bumps
/// ``Wire/schemaVersion``.
public enum Wire {
    /// The schema version written into every message as `v`.
    public static let schemaVersion = 1

    /// Largest payload (the CLI's stdin JSON) `kovan-hook` will forward, in bytes (1 MiB).
    public static let maxPayloadBytes = 1_048_576

    /// Room for the envelope fields around a maximal payload, in bytes.
    public static let envelopeOverheadBytes = 65_536

    /// Longest line the server accepts, terminator excluded.
    public static let maxLineBytes = maxPayloadBytes + envelopeOverheadBytes

    /// Terminates every message (JSON Lines).
    public static let lineTerminator: UInt8 = 0x0A

    /// Longest socket path that fits `sockaddr_un.sun_path` (104 bytes including the NUL).
    public static let maxSocketPathBytes = 103

    /// The `type` value of a hook event request.
    public static let hookEventType = "hook_event"

    /// The `type` value of a decision response.
    public static let decisionType = "decision"

    /// The `type` value of a control request from the `kovan` CLI (design §11.5).
    public static let controlType = "control"

    /// The `type` value of the answer to a control request.
    public static let controlResultType = "control_result"

    /// Longest control request line the server accepts, terminator excluded.
    public static let maxControlLineBytes = 65_536

    /// Environment variables a Kovan session injects (sdd 9.2).
    public enum Environment {
        /// The session UUID.
        public static let sessionID = "KOVAN_SESSION_ID"
        /// The per-session random token.
        public static let token = "KOVAN_TOKEN"
        /// The socket path.
        public static let socket = "KOVAN_SOCKET"
        /// The absolute path of the `kovan` CLI.
        public static let cli = "KOVAN_CLI"
        /// Set to `1` to let `kovan-hook` write diagnostics to stderr.
        public static let debug = "KOVAN_HOOK_DEBUG"
    }
}
