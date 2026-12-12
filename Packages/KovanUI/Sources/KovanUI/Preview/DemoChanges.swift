import Foundation
import KovanCore

/// A fixed working tree for the demo workspace and captures: no process runs and no repository is read.
public struct DemoChangesService: WorkingTreeDiffing {
    /// Creates the service.
    public init() {}

    /// The demo's changes, whatever the directory: two files the agent wrote, one it did not, one untracked.
    public func snapshot(of directory: URL) async -> Result<WorkingTreeSnapshot, WorkingTreeDiffError> {
        var files = UnifiedDiffParser.parse(Self.diff)
        let notes = ["# Ödeme doğrulama", "", "Kart alanları `PaymentValidator` içinde doğrulanır."]
        let lines = notes.enumerated().map {
            ChangeLine(kind: .added, oldNumber: nil, newNumber: $0.offset + 1, text: $0.element)
        }
        files.append(
            ChangedFile(
                path: "docs/odeme-dogrulama.md", status: .untracked,
                hunks: [ChangeHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: lines.count, lines: lines)]))
        return .success(WorkingTreeSnapshot(root: directory, files: files))
    }

    /// The files the demo session's agent "wrote", relative to the session's directory.
    public static let writtenPaths = ["src/checkout/handler.ts", "src/payments/validator.ts"]

    static let diff = """
        diff --git a/src/checkout/handler.ts b/src/checkout/handler.ts
        index 3f1c2aa..9b7d410 100644
        --- a/src/checkout/handler.ts
        +++ b/src/checkout/handler.ts
        @@ -38,9 +38,7 @@ export async function checkout(req: Request) {
           const card = parseCard(req.body)
        -  if (!card.cvv || card.cvv.length < 3) throw new PaymentError('cvv')
        -  if (isExpired(card.expiry)) throw new PaymentError('expiry')
        -  if (!luhn(card.number)) throw new PaymentError('number')
        +  await this.validator.validate(card)
           const intent = await createIntent(card, req.body.amount)
           return respond(intent)
         }
        diff --git a/src/payments/validator.ts b/src/payments/validator.ts
        new file mode 100644
        index 0000000..5d2e8c1
        --- /dev/null
        +++ b/src/payments/validator.ts
        @@ -0,0 +1,9 @@
        +export class PaymentValidator {
        +  async validate(card: Card) {
        +    if (!luhn(card.number)) throw new PaymentError('number')
        +    if (isExpired(card.expiry)) throw new PaymentError('expiry')
        +    if (!card.cvv || card.cvv.length < 3) {
        +      throw new PaymentError('cvv')
        +    }
        +  }
        +}
        diff --git a/package.json b/package.json
        index 81aa0c4..1c0e6f2 100644
        --- a/package.json
        +++ b/package.json
        @@ -12,6 +12,6 @@
             "test": "vitest run",
        -    "lint": "eslint src",
        +    "lint": "eslint src --max-warnings 0",
             "build": "tsc -p ."
           },
        """
}

extension AppModel {
    /// Opens the changes of the active session with the demo's files marked as written by it; for
    /// captures (`KOVAN_CHANGES=1`).
    public func showDemoChanges(mode: ChangesViewMode = .unified, withComments: Bool = false) {
        guard let session = sessions.activeSession else { return }
        sessions.noteWrittenFiles(DemoChangesService.writtenPaths, in: session)
        changes.mode = mode
        if !isChangesOnScreen { toggleChanges() }
        guard withComments else { return }
        // Once the working tree is read: a comment on a removed line and the field open on an added one.
        let id = session.id
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self,
                let file = self.changes.panes[id]?.snapshot?.files.first(where: {
                    $0.path == "src/checkout/handler.ts"
                }), let lines = file.hunks.first?.lines
            else { return }
            if let removed = lines.first(where: { $0.kind == .removed }) {
                self.changes.beginComment(on: removed, of: file, in: id)
                self.changes.setDraftText(Strings.text("demo.comment.removed"), in: id)
                self.changes.commitDraft(in: id)
            }
            if let added = lines.first(where: { $0.kind == .added }) {
                self.changes.beginComment(on: added, of: file, in: id)
                self.changes.setDraftText(Strings.text("demo.comment.added"), in: id)
            }
        }
    }
}

extension AppModel {
    /// Fixed context for the demo's sidebar rows, for captures (`KOVAN_DEMO_CONTEXT=1`): changes on every
    /// agent, a dev server on one, a pull request on another.
    public func showDemoSessionContext() {
        let root = URL(fileURLWithPath: "/demo/odeme-servisi")
        let values: [(String, SessionContext)] = [
            (
                "Checkout refactor",
                SessionContext(
                    diff: WorkingTreeSummary(root: root, files: 4, additions: 14, deletions: 4, untracked: 1),
                    pullRequest: PullRequestInfo(
                        number: 482, title: "Ödeme doğrulamasını ayrı servise taşı", isDraft: false))
            ),
            (
                "API testleri",
                SessionContext(
                    diff: WorkingTreeSummary(root: root, files: 2, additions: 63, deletions: 0), ports: [3000, 9229])
            ),
            (
                "Onboarding ekranı",
                SessionContext(
                    diff: WorkingTreeSummary(root: root, files: 1, additions: 0, deletions: 0, untracked: 1),
                    ports: [8081])
            ),
        ]
        for (title, context) in values {
            for runtime in sessions.sessions.values where runtime.meta.title == title { runtime.context = context }
        }
    }
}
