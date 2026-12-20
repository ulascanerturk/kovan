import KovanCore

/// What the approval card shows of a request, apart from how it is drawn: the command text, how many
/// lines it has and which notes go under it (sdd §15.5).
struct ApprovalCardContent: Equatable {
    /// A note under the command box.
    enum Caption: Equatable {
        /// The command has this many lines (always two or more).
        case lines(Int)
        /// The 64 KiB cap cut the command; the whole one is in the terminal. A warning.
        case truncated
        /// The request carried no tool details; the decision is read in the terminal. A warning.
        case unstructured

        /// Whether the note is a warning (honey ink) and not plain secondary text.
        var isWarning: Bool {
            if case .lines = self { return false }
            return true
        }
    }

    /// The text of the command box: the whole command when there is one, else the one-line summary.
    let text: String
    /// The number of lines of ``text``.
    let lineCount: Int
    /// The notes under the box, warnings first.
    let captions: [Caption]

    init(_ request: ApprovalRequest) {
        if let command = request.call?.commandText, !command.isEmpty {
            text = command
        } else {
            text = request.command
        }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }  // a final line break
        lineCount = max(lines.count, 1)

        var captions: [Caption] = []
        if let call = request.call {
            if call.isTruncated { captions.append(.truncated) }
            if lineCount > 1 { captions.append(.lines(lineCount)) }
        } else {
            captions.append(.unstructured)
        }
        self.captions = captions
    }
}
