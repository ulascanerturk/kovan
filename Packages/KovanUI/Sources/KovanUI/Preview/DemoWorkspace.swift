import Foundation
import KovanAgents
import KovanCore

/// A workspace filled with the sessions of the main-window mockup.
///
/// Used by previews, snapshot tests and the `KOVAN_DEMO` launch mode to compare the app with the
/// design. The sessions have no real child processes (a stand-in swallows input);
/// their terminals show canned transcripts.
@MainActor
public enum DemoWorkspace {
    /// The demo's stand-ins for the app's services: nothing reaches a CLI or a file of this machine.
    private static func installServices(in model: AppModel) {
        // The side assistant of the demo answers from a script, so the panel can be seen and tried.
        model.assistantService = DemoAssistantService()
        model.explorerService = DemoExplorerService()
        model.textFiles = DemoTextFiles()
    }

    /// Fills the stores of `model` with the mockup's accounts, groups and sessions.
    /// - Parameter attention: also puts a session that waits for approval and one that failed into the
    ///   collapsed group, and shows the waiting-approval card of the mockup, to exercise the attention marks.
    public static func populate(_ model: AppModel, attention: Bool = false, now: Date = Date()) {
        model.accounts.replaceAll(accounts)
        // What the agents of the mockup reported last (the palette's account rows show it).
        model.accounts.setUsage(
            AccountUsage(windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 58, resetsAt: now.addingTimeInterval(2.5 * 3600)),
                UsageWindow(kind: .sevenDay, usedPercent: 41, resetsAt: now.addingTimeInterval(3 * 86_400)),
                UsageWindow(
                    kind: .sevenDay, usedPercent: 74, resetsAt: now.addingTimeInterval(3 * 86_400), scope: "Opus"),
            ]), for: accounts[0].id, at: now)
        model.accounts.setUsage(
            AccountUsage(windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 34, resetsAt: now.addingTimeInterval(4 * 3600))
            ]), for: accounts[1].id, at: now)
        model.workspace.workspaceName = "Ürün ekibi"
        let groups = [
            "ödeme-servisi", "mobil-uygulama", "altyapı", Strings.text("sidebar.group.default"),
        ].map { model.workspace.createGroup(name: $0) }
        model.workspace.toggleCollapsed(groups[2])
        // The rule sets of the autopilot (ADR-0036): the mark of an unrestricted group shows in the sidebar.
        model.workspace.setAutopilotRules(demoRules, for: groups[0])
        model.workspace.setAutopilotRuleSet(.unrestricted, for: groups[1])

        let home = FileManager.default.homeDirectoryForCurrentUser
        // The rules screen's disk questions are answered from memory, never from the real disk.
        model.policyFileSystem = DemoPolicyFileSystem.make(
            project: home.appendingPathComponent("code/odeme-servisi"), home: home.path)
        var first: SessionID?
        var approvalSession: SessionID?
        for (index, session) in (sessions + (attention ? attentionSessions : [])).enumerated() {
            let meta = SessionMeta(
                id: SessionID(raw: UUID()),
                groupID: groups[session.group],
                title: session.title,
                titleIsUserSet: true,
                workingDirectory: home.appendingPathComponent(session.directory),
                gitBranch: session.branch,
                agent: session.account.map { accounts[$0].agent } ?? .none,
                accountID: session.account.map { accounts[$0].id },
                modelID: session.model.flatMap { modelIDs[$0] },
                modelDisplayName: session.model,
                launchDirectory: home.appendingPathComponent(session.directory),
                purpose: session.purpose,
                purposeSource: .automatic,
                status: session.status,
                context: session.context,
                sortIndex: index,
                createdAt: now,
                lastActivityAt: now
            )
            let runtime = model.sessions.addPreviewSession(meta, transcript: session.transcript)
            runtime.attachPreviewProcess()
            runtime.state = SessionState(
                status: session.status, hasUnreadCompletion: session.status == .completed,
                pendingApproval: session.approval)
            let id = runtime.id
            first = first ?? id
            if session.title == "API testleri" { approvalSession = id }
        }
        if let target = attention ? approvalSession : first { model.sessions.focus(target) }
        installServices(in: model)
        // The decision log screen shows a log of its own.
        model.decisionLog = DemoDecisionLog(groups: groups, now: now)
        model.setKeepsAutopilotDecisions(true)
        showAssistant(in: model, readingFrom: first)
    }

    /// Turns the autopilot on in memory and gives the sidebar its marks (for captures): the second group paused by
    /// the user, the first one waiting for the user (a held approval on its session that awaits approval).
    public static func showAutopilotMarks(in model: AppModel) {
        model.setAutopilot(true)
        let groups = model.workspace.groups
        guard groups.count > 1 else { return }
        model.pauseAutopilot(in: groups[1].id)
        for runtime in model.sessions.sessions(in: groups[0].id) {
            guard let request = runtime.state.pendingApproval else { continue }
            model.autopilot.held[runtime.id] = HeldApproval(request: request.id, rule: .ruleSet)
        }
    }

    /// The assistant of the mockup: connected to the first Claude account with Opus, one exchange shown.
    private static func showAssistant(in model: AppModel, readingFrom first: SessionID?) {
        guard let first, let account = accounts.first(where: { $0.agent == .claudeCode }) else { return }
        model.assistantAccountID = account.id
        model.assistantModelID = "claude-opus-5-5"
        let conversation = model.assistant
        let title = model.sessions.sessions[first]?.meta.title
        conversation.messages = [
            .init(role: .user, text: "PaymentValidator hangi alanları doğruluyor?", contextLabel: title),
            .init(
                role: .assistant,
                text: "`src/payments/validator.ts` üç alanı doğruluyor: **kart numarası** (Luhn), "
                    + "**son kullanma tarihi** ve **CVV** uzunluğu. Hata durumunda `PaymentError` fırlatıyor."),
        ]
        conversation.hasStarted = true
    }

    /// The command list of the first group: a script that is as approved, one that changed since, and a command
    /// that may also run outside Codex's sandbox; and one extra protected path.
    private static let demoRules = AutopilotGroupRules(
        ruleSet: .safeDevelopment,
        commands: [
            ApprovedCommand(
                text: "./scripts/test.sh", scriptDigests: ["scripts/test.sh": DemoPolicyFileSystem.testScriptDigest]),
            ApprovedCommand(
                text: "./scripts/migrate-db.sh staging",
                scriptDigests: ["scripts/migrate-db.sh": DemoPolicyFileSystem.migrateScriptApprovedDigest]),
            ApprovedCommand(text: "npm test", allowsSandboxEscape: true),
        ],
        extraProtectedPaths: ["config/secrets"])

    /// Catalog identifiers of the models the demo sessions show.
    private static let modelIDs = [
        "Claude Opus 5.5": "claude-opus-5-5", "Claude Sonnet 5.5": "claude-sonnet-5-5", "GPT-5": "gpt-5",
        "Gemini 2.5 Pro": "gemini-2.5-pro",
    ]

    /// One session of the mockup; `group` and `account` are indices into the demo groups and accounts.
    private struct DemoSession {
        var title: String
        var group: Int
        var purpose: Purpose
        var status: SessionStatus
        var account: Int?
        var model: String?
        var directory: String
        var branch: String
        var context: ContextUsage?
        var transcript = ""
        var approval: ApprovalRequest?
    }

    private static var sessions: [DemoSession] {
        [
            DemoSession(
                title: "Checkout refactor", group: 0, purpose: .refactor, status: .running, account: 0,
                model: "Claude Opus 5.5", directory: "code/odeme-servisi", branch: "refactor/checkout-validator",
                context: ContextUsage(usedTokens: 124_000, windowTokens: 200_000, usedPercent: 62),
                transcript: checkoutTranscript),
            DemoSession(
                title: "API testleri", group: 0, purpose: .test, status: .awaitingApproval, account: 0,
                model: "Claude Sonnet 5.5", directory: "code/odeme-servisi", branch: "test/api",
                approval: ApprovalRequest(
                    id: "demo-approval", toolName: "Bash", command: "docker compose up -d postgres-test",
                    explanation: "Entegrasyon testleri için yerel test veritabanı konteynerini başlatacak. "
                        + "Yalnızca yerel Docker kullanılır.",
                    call: .make(
                        kind: .shell,
                        command: "docker compose up -d postgres-test\n"
                            + "until docker compose exec -T postgres-test pg_isready; do sleep 1; done\n"
                            + "swift test --filter ApiTests",
                        paths: [], workingDirectory: "code/odeme-servisi"))),
            DemoSession(
                title: "PR #482 inceleme", group: 0, purpose: .review, status: .completed, account: 2,
                model: "GPT-5", directory: "code/odeme-servisi", branch: "pr-482"),
            DemoSession(
                title: "Crash ayıklama", group: 1, purpose: .debug, status: .idle, account: 3,
                model: "Gemini 2.5 Pro", directory: "code/mobil-uygulama", branch: "fix/crash"),
            DemoSession(
                title: "Onboarding ekranı", group: 1, purpose: .code, status: .running, account: 1,
                model: "Claude Sonnet 5.5", directory: "code/mobil-uygulama", branch: "feat/onboarding"),
            DemoSession(
                title: "Staging deploy", group: 2, purpose: .deploy, status: .running, account: 0,
                model: "Claude Sonnet 5.5", directory: "code/altyapi", branch: "main"),
            DemoSession(
                title: "Runbook yazımı", group: 2, purpose: .docs, status: .idle, account: 2,
                model: "GPT-5", directory: "code/altyapi", branch: "docs/runbook"),
            DemoSession(
                title: "zsh", group: 3, purpose: .shell, status: .idle, account: nil, model: nil,
                directory: "code/odeme-servisi", branch: "main", transcript: shellTranscript),
        ]
    }

    /// Sessions added by the attention scenario; they live in the collapsed group.
    private static var attentionSessions: [DemoSession] {
        [
            DemoSession(
                title: "Veritabanı göçü", group: 2, purpose: .deploy, status: .awaitingApproval, account: 0,
                model: "Claude Sonnet 5.5", directory: "code/altyapi", branch: "db/migrate",
                approval: ApprovalRequest(
                    id: "demo-approval-2", toolName: "Bash", command: "kubectl rollout restart deployment/api",
                    call: .make(kind: .shell, command: "kubectl rollout restart deployment/api"))),
            DemoSession(
                title: "Log toplama", group: 2, purpose: .debug, status: .failed, account: 1,
                model: "Claude Sonnet 5.5", directory: "code/altyapi", branch: "ops/logs"),
        ]
    }

    /// The four accounts of the mockup.
    public static let accounts: [AccountProfile] = [
        AccountProfile(
            id: AccountID(raw: UUID()), displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, planLabel: "Claude Team", sortIndex: 0),
        AccountProfile(
            id: AccountID(raw: UUID()), displayName: "Kişisel", badgeLetter: "K", colorToken: "account.pink",
            provider: .anthropic, agent: .claudeCode, planLabel: "Claude Max", sortIndex: 1),
        AccountProfile(
            id: AccountID(raw: UUID()), displayName: "OpenAI", badgeLetter: "O", colorToken: "account.violet",
            provider: .openai, agent: .codex, planLabel: "API anahtarı", sortIndex: 2),
        AccountProfile(
            id: AccountID(raw: UUID()), displayName: "Google", badgeLetter: "G", colorToken: "account.lime",
            provider: .google, agent: .geminiCLI, planLabel: "Gemini API", sortIndex: 3),
    ]

    // MARK: Transcript

    private static let reset = "\u{1b}[0m"

    private static func fg(_ hex: UInt32) -> String {
        "\u{1b}[38;2;\((hex >> 16) & 0xFF);\((hex >> 8) & 0xFF);\(hex & 0xFF)m"
    }

    private static func bg(_ hex: UInt32) -> String {
        "\u{1b}[48;2;\((hex >> 16) & 0xFF);\((hex >> 8) & 0xFF);\(hex & 0xFF)m"
    }

    private static func tool(_ name: String, _ detail: String) -> String {
        "\(fg(0x6E6C67))⎿\(reset) \u{1b}[1m\(fg(0xECEAE4))\(name)\(reset) \(fg(0xA8A6A0))\(detail)\(reset)\n"
    }

    private static func assistant(_ text: String) -> String {
        "\n\(fg(0x5EC8B8))●\(reset) \(fg(0xDAD8D2))\(text)\(reset)\n"
    }

    private static func diff(_ sign: String, _ text: String, mark: UInt32, color: UInt32, background: UInt32) -> String
    {
        "\(bg(background))\(fg(mark))\(sign)\(fg(color))   \(text)\u{1b}[K\(reset)\n"
    }

    private static var shellTranscript: String {
        "\(fg(0x7DD3A8))$\(reset) \(fg(0xF3F1EC))git status\(reset)\n"
            + "On branch main\nnothing to commit, working tree clean\n"
    }

    private static var checkoutTranscript: String {
        let prompt =
            "\(fg(0xF2B544))❯\(reset) \(fg(0xF3F1EC))checkout akışındaki ödeme doğrulamasını ayrı bir servise taşı, "
            + "mevcut testler geçmeye devam etsin\(reset)\n"
        return prompt
            + assistant("Önce mevcut yapıyı inceliyorum.")
            + tool("Read", "src/checkout/handler.ts  (412 satır)")
            + tool("Grep", "validatePayment  →  7 eşleşme, 4 dosya")
            + assistant("Doğrulama mantığını PaymentValidator sınıfına çıkarıp handler’ı ona bağlıyorum.")
            + tool("Edit", "src/checkout/handler.ts")
            + diff(
                "−", "if (!card.cvv || card.cvv.length < 3) throw new PaymentError('cvv')",
                mark: 0xF28B82, color: 0xF6B7B1, background: 0x251B1D)
            + diff(
                "−", "if (isExpired(card.expiry)) throw new PaymentError('expiry')",
                mark: 0xF28B82, color: 0xF6B7B1, background: 0x251B1D)
            + diff("+", "await this.validator.validate(card)", mark: 0x7DD3A8, color: 0xB4EBCB, background: 0x192320)
            + tool("Write", "src/payments/validator.ts  (+86 satır)")
            + tool("Bash", "pnpm test checkout")
            + "\n\(fg(0x5EC8B8))✻\(reset) \(fg(0xA8A6A0))pnpm test checkout çalışıyor… 18 sn\(reset) "
            + "\(fg(0x7F7D78))· esc ile durdur\(reset)"
    }
}

/// The assistant of the demo workspace: answers every message with a fixed text after a moment,
/// without running any CLI.
struct DemoAssistantService: AssistantServicing {
    func supports(_ agent: AgentKind) -> Bool { agent == .claudeCode }

    func send(_ request: AssistantRequest, progress: @escaping @Sendable (AssistantProgress) -> Void) async
        -> AssistantOutcome
    {
        progress(.thinking)
        try? await Task.sleep(for: .milliseconds(600))
        return .reply(AssistantReply(text: Strings.text("assistant.demoReply")))
    }
}

/// The explorer of the demo workspace: the same small project under every session's directory, so a
/// capture never shows the files of the machine it was taken on.
struct DemoExplorerService: DirectoryListing {
    private static let tree: [String: [ExplorerEntry]] = [
        "": [
            .init(name: "src", kind: .directory), .init(name: "tests", kind: .directory),
            .init(name: "docs", kind: .directory), .init(name: ".env.example", kind: .file),
            .init(name: "package.json", kind: .file), .init(name: "README.md", kind: .file),
            .init(name: "tsconfig.json", kind: .file),
        ],
        "src": [
            .init(name: "checkout", kind: .directory), .init(name: "payments", kind: .directory),
            .init(name: "index.ts", kind: .file),
        ],
        "src/checkout": [.init(name: "handler.ts", kind: .file), .init(name: "routes.ts", kind: .file)],
        "src/payments": [.init(name: "validator.ts", kind: .file), .init(name: "errors.ts", kind: .file)],
        "tests": [.init(name: "checkout.test.ts", kind: .file)],
        "docs": [.init(name: "architecture.md", kind: .file)],
    ]

    func list(_ location: ExplorerLocation) async throws(ExplorerError) -> ExplorerListing {
        guard let path = location.path else { throw .notFound }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // The session's directory is two levels below home (`~/code/<name>`); below it the demo tree.
        let relative = path.hasPrefix(home) ? String(path.dropFirst(home.count)) : path
        let parts = relative.split(separator: "/").dropFirst(2)
        let key = parts.joined(separator: "/")
        let entries = Self.tree[key] ?? []
        return ExplorerListing(path: path, entries: entries.sorted(by: ExplorerEntry.explorerOrder))
    }
}

/// The files of the demo explorer for the editor tab: a short sample by file type, kept in memory, so a
/// capture never shows or changes a file of the machine it was taken on.
actor DemoTextFiles: TextFileStoring {
    private var saved: [String: String] = [:]
    private let stamp = TextFileStamp(modified: Date(timeIntervalSince1970: 1_765_000_000), size: 0)

    func read(_ url: URL) throws(TextFileError) -> TextFileContents {
        TextFileContents(text: saved[url.path] ?? Self.sample(for: url), stamp: stamp)
    }

    func stamp(of url: URL) -> TextFileStamp? { stamp }

    func write(_ text: String, to url: URL, byteOrderMark: Bool, expecting expected: TextFileStamp?)
        throws(TextFileError) -> TextFileStamp
    {
        saved[url.path] = text
        return stamp
    }

    /// The Markdown sample: headings, a task list, a table, code and links, for the preview.
    private static let markdownSample = """
        # Checkout servisi

        Ödeme akışı **üç adımdan** oluşur:

        1. Sepet doğrulanır (`validateCard`).
        2. Tutar ve para birimi denetlenir.
        3. Onay `Router.confirm` ile döner.

        > Not: Testler `tests/checkout.test.ts` içinde.

        ## Yapılacaklar

        - [x] Kart doğrulaması
        - [ ] Taksit desteği
        - [ ] İade akışı

        | Alan | Tür | Zorunlu |
        |---|---|---|
        | `cartId` | `string` | evet |
        | `amount` | `number` | evet |
        | `currency` | `"TRY" \\| "EUR" \\| "USD"` | evet |

        ```ts
        const id = await handleCheckout({ cartId: "c-42", amount: 120, currency: "TRY" });
        ```

        Ayrıntılar için [mimari notu](docs/architecture.md) ve [Yapılacaklar](#yapılacaklar).

        """

    private static func sample(for url: URL) -> String {
        switch url.pathExtension {
        case "ts":
            """
            import { Router } from "./routes";
            import { validateCard, PaymentError } from "../payments/validator";

            export interface CheckoutRequest {
              cartId: string;
              amount: number;
              currency: "TRY" | "EUR" | "USD";
            }

            export async function handleCheckout(request: CheckoutRequest): Promise<string> {
              if (request.amount <= 0) {
                throw new PaymentError("amount must be positive");
              }
              const card = await validateCard(request.cartId);
              return Router.confirm(card, request.amount, request.currency);
            }

            """
        case "md":
            markdownSample
        case "json":
            """
            {
              "name": "checkout-service",
              "version": "1.4.0",
              "scripts": { "test": "vitest run", "build": "tsc -p ." },
              "dependencies": { "zod": "^3.23.0" }
            }

            """
        default:
            "PAYMENTS_API_URL=http://localhost:8080\nCHECKOUT_TIMEOUT_MS=5000\n"
        }
    }
}
