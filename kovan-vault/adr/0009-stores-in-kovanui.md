---
title: "ADR-0009 — Store'lar ve uygulama katmanı servisleri KovanUI paketinde"
type: adr
project: app
domains: [session-state, window-layout, accounts]
status: accepted
updated: 2026-12-08
description: "`SessionStore`, `WorkspaceStore`, `AccountStore`, `SessionRuntime` ve uygulama katmanı servisleri `KovanUI` paketinde durur; altyapıya yalnızca protokollerle erişir, somut servisleri `App/` enjekte eder."
aliases: [Store paketi kararı]
tags: [type/adr, project/app]
related: ["[[0008-unidirectional-data-flow]]", "[[app-map]]", "[[project-overview]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0009 — Store'lar ve uygulama katmanı servisleri KovanUI paketinde

**Durum:** kabul edildi (2026-12-08) · **İş paketi:** [[ROADMAP#^f0-ui-01]]

## Bağlam

[[sdd#5.1 Katmanlar]] bir "uygulama katmanı" tanımlar (`WorkspaceStore`, `SessionStore`, `AccountStore`, `NotificationService`, `KeymapService`), ama [[sdd#20.1 Depo düzeni]] bu katman için paket göstermez: `App/` yalnızca `@main`, `AppDelegate` ve pencere denetleyicilerini, `KovanUI` yalnızca görünümleri, token'ları ve paleti sayar. [[sdd#7.3 Çalışma zamanı (kalıcı olmayan) nesneler]] bölümündeki `SessionRuntime` da `@MainActor @Observable` olduğu ve motoru tuttuğu için UI'sız `KovanCore`'da duramaz. Faz 1 iskeleti (`F1-UI-01`, `F1-OPS-01`) paket grafiğini kurmadan önce yer belli olmalıdır.

Kısıtlar ([[sdd#20.2 Bağımlılık kuralları]]): `KovanUI` yalnızca `KovanCore`'a ve `KovanAgents` / `KovanTerminal` protokollerine bağımlıdır; `App/` bileşim köküdür.

## Seçenekler

| Seçenek | Artı | Eksi |
|---|---|---|
| **A — `App/` hedefi** | Paket grafiği değişmez; store'lar her somut servise doğrudan erişir | `KovanUI` görünümleri `App/`'i içe aktaramaz, store'ları göremez (ek protokol katmanı gerekir); uygulama hedefindeki kod `swift test` ile değil yalnızca `xcodebuild test` ile sınanır |
| **B — `KovanUI` paketi** | Görünümler store'ları doğrudan okur ([[0008-unidirectional-data-flow]]); store'lar sahte servislerle `swift test` altında sınanır; depo düzeni değişmez | Store'ların ihtiyaç duyduğu altyapı için port protokolleri tanımlamak gerekir; görünüm ve durum kodu aynı pakette büyür |
| **C — yeni `KovanApp` paketi** | SDD'nin dört katmanıyla bire bir örtüşür; store testleri görünüm kodundan bağımsız derlenir | Sekizinci paket ve yeni bağımlılık okları; MVP için erken soyutlama |

## Karar

**B.** Store'lar ve uygulama katmanı servisleri `Packages/KovanUI/` içinde durur:

- `SessionStore`, `WorkspaceStore`, `AccountStore`, `SessionRuntime`, `SidebarViewModel`, `NotificationService`, `KeymapService` → `KovanUI`.
- `KovanUI` içinde yön tektir: görünümler store'lara bağımlıdır, store'lar görünümlere değil. Store ve servis kaynakları görünümlerden ayrı klasörlerde tutulur (`Stores/`, `Services/`).
- Store'lar altyapıya **yalnızca protokollerle** erişir. `KovanUI`, `KovanPersistence`, `KovanSecurity` ve `KovanIPC` paketlerini ve hiçbir somut motoru içe aktarmaz. Depo, gizli anahtar ve karar iletimi gibi portların protokolleri `KovanCore`'da; motor / PTY ve adaptör protokolleri [[sdd#20.2 Bağımlılık kuralları]] uyarınca `KovanTerminal` ve `KovanAgents`'ta tanımlanır.
- `App/` bileşim kökü olarak kalır: somut servisleri (GRDB depoları, Keychain, `EventBridge`, `PTYHost`, motor uyarlayıcısı, adaptörler) kurar, store'lara enjekte eder ve `EventBridge` olay akışını `SessionStore.apply` çağrısına bağlar.

## Sonuçlar

- [[sdd#20.2 Bağımlılık kuralları]] değişmez; kural `KovanUI` paketinin `Package.swift` dosyasında bu bağımlılıkların bildirilmemesiyle derleme zamanında zorlanır.
- `SessionRuntime`'ın paketi belirlendi: `KovanUI`. [[core-map#Known Issues / Gotchas]] içindeki ilgili madde kapandı.
- Port protokolleri tanımlandı: `KovanCore/Ports` (`WorkspaceRepository`, `SessionRepository`, `AccountRepository`, `AgentEventLog`, `SecretStore`) ve `KovanTerminal` (`TerminalHosting`, `TerminalProcess`) — [[sdd#20.3 Store'lar (özet API)]].
- `AccountStore`, `NotificationService` ve `KeymapService` API'si hâlâ tanımsız — [[app-map#Known Issues / Gotchas]].
- `KovanUI` büyür ve store testleri görünüm kodu yüzünden yavaşlarsa store'lar aynı paket içinde ayrı bir hedefe ya da C seçeneğindeki pakete çıkarılır; bu mekanik bir taşımadır ve yeni bir ADR ister.

## İlişkiler
- [[app-map#Stores & Services]] · [[workspace-map#Package Graph]]
- [[domain-session-state]] · [[domain-window-layout]] · [[domain-accounts]]
- [[project-overview#Açık kararlar (ADR adayları)]] · [[methodology#Architecture Decisions]]
