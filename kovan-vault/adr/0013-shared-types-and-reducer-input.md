---
title: "ADR-0013 — Paylaşılan tipler KovanCore'da; durum makinesinin girdisi ve eksik geçişler"
type: adr
project: core
domains: [session-state, terminal-core, agent-adapters]
status: accepted
updated: 2026-12-08
description: "`TerminalSignal`, `SpawnSpec`, `ProcessInfoSnapshot` ve imzalarda geçen yardımcı tipler `KovanCore`'da durur; `reduce` bir `SessionInput` alır ve zaman ile görünürlüğü bağlamdan okur; süreç her durumdan `exited`'a geçebilir."
aliases: [Paylaşılan tipler kararı, SessionInput]
tags: [type/adr, project/core, domain/session-state]
related: ["[[sdd#7. Alan modeli]]", "[[sdd#12. Oturum durum makinesi]]", "[[core-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0013 — Paylaşılan tipler KovanCore'da; durum makinesinin girdisi ve eksik geçişler

**Durum:** kabul edildi (2026-12-08) · **İş paketi:** [[ROADMAP#^f1-core-02]]

## Bağlam

Keşifte tasarımda üç boşluk bulundu ([[core-map#Known Issues / Gotchas]]):

1. `TerminalSignal`, `SpawnSpec` ve `ProcessInfoSnapshot` terminal bölümlerinde tanımlı, ama `KovanCore`'daki `reduce` ve yalnızca `KovanCore`'a bağımlı olabilen `AgentAdapter` ([[sdd#10.1 Adaptör sözleşmesi]]) bunları kullanıyor. [[sdd#20.2 Bağımlılık kuralları]] `KovanAgents → KovanTerminal` okuna izin vermiyor.
2. `reduce`'un girdisi "`AgentEvent | TerminalSignal`" olarak yazılmış; Swift'te birleşim tipi yok. Ayrıca "son 30 sn içinde hook olayı geldiyse sezgisel geçişler devre dışı" kuralı ve "okunmadı" işareti yalnızca `SessionStatus` ile hesaplanamaz: zaman ve görünürlük gerekir.
3. Geçiş diyagramında süreç yalnızca `idle` ve `running` durumlarından çıkabiliyor; `ModelRef`, `KeychainRef`, `ApprovalRequest`, `ToolInputSummary`, `StartSource`, `RawHookEvent`, `HookInstallReport` gibi tiplerin tanımı yok.

## Karar

### 1. Paylaşılan tipler `KovanCore`'dadır

Birden çok paketin sözleşmesinde geçen her tip platformsuz `KovanCore`'da tanımlanır:

| Tip | İçerik |
|---|---|
| `TerminalSize` | `cols`, `rows`, `pixelWidth`, `pixelHeight` |
| `TerminalSignal`, `ProgressState` | [[sdd#ADR-002 — Terminal motoru: soyutlama + iki aday]] içindeki durumlar |
| `SpawnSpec` | `executable`, `argv0` (giriş kabuğu için `-zsh`), `arguments`, `workingDirectory`, `environment`, `initialSize` |
| `ProcessInfoSnapshot` | `pid`, `parentPID`, `name`, `executablePath`, `arguments` (yalnızca eşleştirme için; saklanmaz), `workingDirectory` |
| `ModelRef` | `id`, `displayName`, `provider` |
| `KeychainRef` | `service`, `account` — değerin kendisi değil |
| `ApprovalRequest` | `id` (IPC isteğinin kimliği), `toolName`, `command` (tek satır özet), `explanation` |
| `ApprovalDecision` | `allowOnce`, `allowForSession`, `deny` ([[sdd#15.5 Onay kartı]]) |
| `ToolInputSummary` | `commandPrefix` (komutun ilk kelimeleri), `fileExtension` — içerik ve tam komut taşımaz |
| `StartSource` | `startup`, `resume`, `clear`, `compact`, `unknown` |
| `RawHookEvent` | `agent`, `event` (CLI'ın olay adı), `payload` (ham JSON baytları), `receivedAt` |

`TerminalEngine` / `TerminalSurface` protokolleri `KovanTerminal`'da, `AgentAdapter` protokolü ve `HookInstallReport` `KovanAgents`'ta kalır. `SessionRuntime` `KovanUI`'dadır ([[0009-stores-in-kovanui]]).

### 2. `reduce` bir `SessionInput` alır; zaman ve görünürlük bağlamdan gelir

```swift
public enum SessionInput: Sendable {
    case agent(AgentEvent)                    // hook'tan: en yüksek öncelik
    case terminal(TerminalSignal)             // OSC: ikinci öncelik
    case inferred(AgentEvent)                 // adaptörün sezgisel çıkarımı: en düşük öncelik
    case approvalResolved(ApprovalDecision)   // kullanıcı kartta karar verdi
    case viewed                               // kullanıcı oturumu görüntüledi
    case processExited(exitCode: Int32?)      // PTY'nin kök süreci çıktı
}

public struct SessionState: Equatable, Sendable {
    public var status: SessionStatus
    public var hasUnreadCompletion: Bool
    public var lastHookEventAt: Date?         // öncelik kuralı için
    public var turnStartedAt: Date?           // "≥ 30 sn süren turlar" bildirimi için
    public var pendingApproval: ApprovalRequest?
}

public struct ReduceContext: Sendable {
    public var now: Date
    public var isSessionVisible: Bool
    public var isAppActive: Bool
}

public enum SessionStateMachine {
    public static func reduce(_ state: SessionState, _ input: SessionInput,
                              _ context: ReduceContext) -> (SessionState, [SideEffect])
}
```

- Fonksiyon saftır: saat okumaz, her şeyi `context` içinden alır.
- **Öncelik:** `lastHookEventAt` son 30 sn içindeyse `.terminal` ve `.inferred` girdileri durumu değiştirmez (başlık, dizin gibi durumla ilgisiz sinyaller yine store'a ulaşır; bu `reduce`'un işi değildir). `.inferred`, son 30 sn içinde bir `.terminal` geçişi olduysa da yok sayılır.
- **Yan etkiler** [[sdd#12.3 Bildirim politikası]] matrisinin hücreleridir; `reduce` hücreyi `context`'e göre seçer, store uygular.

### 3. Geçiş tablosu tamdır

Diyagramdaki geçişlere ek olarak:

- `processExited` **her** durumdan `exited`'a götürür; bekleyen onay düşer.
- `sessionEnded` oturumu `idle`'a götürür, `exited`'a değil: ajan kabuğun içinde elle başlatılmış olabilir ve kabuk yaşamaya devam eder. Sekmenin kapanması `processExited` ile olur.
- Hook olayları yetkilidir; kaçan bir olay makineyi kilitlemez: `promptSubmitted` `starting` dahil her canlı durumdan `running`'e, `turnCompleted` / `turnFailed` her canlı durumdan `completed` / `failed`'a götürür. `approvalRequested` her canlı durumdan `awaitingApproval`'a götürür.
- `exited` son durumdur; hiçbir girdi onu değiştirmez.
- Tanımsız (durum, girdi) çifti durumu değiştirmez ve yan etki üretmez.

### 4. Yeniden açılışta durum

Kalıcı `session.status` güvenilir değildir (süreç artık yok). Geri yüklenen oturum `exited` olarak yüklenir; kabuk sekmeleri görünür olunca yeniden başlatılır ve `starting`'e geçer, ajan sekmeleri "geri yüklemek için tıkla" yer tutucusunda bekler ([[sdd#17. Performans ve Apple Silicon optimizasyonu]]).

### 5. Uygulamada netleşen ayrıntılar (F1-CORE-02)

- `SessionState` ayrıca `lastTerminalSignalAt` taşır: sezgisel girdilerin bir OSC geçişinden sonraki 30 sn boyunca yok sayılması bu alanla hesaplanır.
- `ReduceContext.completionNotificationThreshold` (varsayılan 30 sn) "uzun süren tur" eşiğini ayarlanabilir kılar.
- Pencere içi sütunlar yalnızca uygulama öndeyken geçerlidir; uygulama arka plandaysa oturumun görünürlüğüne bakılmadan üçüncü sütun uygulanır.
- `.viewed`, onay bekleyen bir oturumda kartı yeniden gösterir ve rozetleri temizler: gizliyken gelen onay isteği görüntülenince kartına kavuşur.
- Üç onay kararı da (`deny` dahil) oturumu `running`'e döndürür; CLI'ın reddi nasıl sürdürdüğü Q1 ile doğrulanacak.
- `AccountProfile.sortIndex` eklendi; `badgeLetter` tek grafemlik `String`'dir.

## Sonuçlar

- [[sdd#12.2 Kurallar]] içindeki imza ve [[sdd#12.1 Durumlar ve geçişler]] diyagramı güncellendi.
- `KovanAgents` ve `KovanTerminal` yalnızca `KovanCore`'a bağımlı kalır; paket grafiği değişmez.
- Geçiş tablosu testleri (durum × girdi) tam tabloyu kapsar — [[0010-swift-testing-unit-tests]].
- `AccountProfile.secretRefs` `KeychainRef` taşır; gizli değer hiçbir `KovanCore` tipinde yer almaz ([[0004-keychain-secrets]]).

## İlişkiler
- [[core-map#Domain Types]] · [[core-map#State Machine]] · [[domain-session-state]]
- [[methodology#Architecture Decisions]]
