---
title: Kovan — Yazılım Tasarım Dokümanı (SDD)
type: design
project: shared
domains: [window-layout, terminal-core, agent-adapters, event-bridge, session-state, purpose, accounts, approval, palette, settings, security]
status: active
updated: 2026-12-11
description: Yazılım tasarım dokümanı — gereksinimler, mimari, ADR-001…008, alan modeli, SQLite şeması, adaptör ve IPC sözleşmeleri, durum makinesi, UI mimarisi, yol haritası ve açık sorular için doğruluk kaynağı.
aliases: [SDD, Yazılım Tasarım Dokümanı, Tasarım dokümanı]
tags: [type/design]
---
# Kovan — Yazılım Tasarım Dokümanı (SDD)

> **Ürün:** Kovan — çok hesaplı, çok modelli ajan terminali (macOS, Apple Silicon)
> **Belge türü:** Yazılım Mühendisliği / Sistem Tasarım Dokümanı
> **Sürüm:** 0.1 (taslak) · **Tarih:** 8 Aralık 2026
> **Kaynak tasarım:** "Kovan — Ajan Terminali" Design tuvali (Ana pencere, ⌘K paleti, İkon ve durum sistemi)
> **Durum:** Uygulamaya başlamak için yeterli; "Açık sorular" bölümündeki maddeler Faz 0'da kapatılacak.

---

## İçindekiler

1. [[#1. Giriş|Giriş]]
2. [[#2. Ürün hedefleri ve kapsam dışı|Ürün hedefleri ve kapsam dışı]]
3. [[#3. Kullanıcılar ve senaryolar|Kullanıcılar ve senaryolar]]
4. [[#4. Gereksinimler|Gereksinimler]]
5. [[#5. Mimari genel bakış|Mimari genel bakış]]
6. [[#6. Teknoloji seçimleri ve mimari kararlar (ADR)|Teknoloji seçimleri ve mimari kararlar (ADR)]]
7. [[#7. Alan modeli|Alan modeli]]
8. [[#8. Kalıcılık ve veri depolama|Kalıcılık ve veri depolama]]
9. [[#9. Terminal çekirdeği: PTY, süreç ve emülasyon|Terminal çekirdeği: PTY, süreç ve emülasyon]]
10. [[#10. Ajan entegrasyon katmanı|Ajan entegrasyon katmanı]]
11. [[#11. Olay köprüsü|Olay köprüsü: kovan-hook ve IPC]]
12. [[#12. Oturum durum makinesi|Oturum durum makinesi]]
13. [[#13. Amaç sınıflandırıcı ve sekme ikonu|Amaç sınıflandırıcı ve sekme ikonu]]
14. [[#14. Hesap ve model yönetimi|Hesap ve model yönetimi]]
15. [[#15. Kullanıcı arayüzü mimarisi|Kullanıcı arayüzü mimarisi]]
16. [[#16. Komut paleti (⌘K)|Komut paleti (⌘K)]]
17. [[#17. Performans ve Apple Silicon optimizasyonu|Performans ve Apple Silicon optimizasyonu]]
18. [[#18. Güvenlik ve gizlilik|Güvenlik ve gizlilik]]
19. [[#19. Yapılandırma|Yapılandırma]]
20. [[#20. Proje ve kod yapısı|Proje ve kod yapısı]]
21. [[#21. Test stratejisi|Test stratejisi]]
22. [[#22. Derleme, dağıtım ve güncelleme|Derleme, dağıtım ve güncelleme]]
23. [[#23. Gözlemlenebilirlik|Gözlemlenebilirlik]]
24. [[#24. Yol haritası|Yol haritası]]
25. [[#25. Riskler ve açık sorular|Riskler ve açık sorular]]
26. [[#26. Ekler|Ekler]]

---

## 1. Giriş

### 1.1 Amaç

Bu doküman, Kovan terminal uygulamasının mimarisini, modüllerini, veri modelini, dış sistemlerle (ajan CLI'ları) entegrasyonunu ve kalite gereksinimlerini, bir mühendislik ekibinin doğrudan kodlamaya başlayabileceği ayrıntıda tanımlar.

### 1.2 Ürün özeti

Kovan, Apple Silicon (M serisi) Mac'ler için yerel bir terminal emülatörüdür. Sıradan bir terminalin üzerine, **yapay zekâ kodlama ajanlarını (Claude Code, Codex CLI, Gemini CLI vb.) birden fazla hesap ve modelle aynı anda çalıştırmayı** ergonomik hâle getiren bir katman ekler:

- Terminaller sol tarafta **klasör mantığında dikey bir ağaçta** (sekme grupları) gösterilir.
- Her terminalin hangi **sağlayıcı, model ve hesapla** çalıştığı her zaman görünürdür.
- Terminalin **amacı** (kod, test, inceleme, debug, deploy…) otomatik algılanır ve **sekme ikonu buna göre değişir**.
- Ajanın **durumu** (çalışıyor, onay bekliyor, tamamlandı, boşta) sekmede, grup başlığında ve durum çubuğunda yansıtılır.
- **⌘K paleti** ile terminal, model ve hesap arasında klavyeden geçiş yapılır.

### 1.3 Terimler

| Terim | Tanım |
|---|---|
| **Oturum (Session)** | Bir PTY + içinde çalışan süreç ağacı. UI'da bir "terminal / sekme" karşılığıdır. |
| **Sekme grubu (TabGroup)** | Oturumları klasör gibi gruplayan kapsayıcı. Genelde bir proje/depo. |
| **Çalışma alanı (Workspace)** | Grupların ve pencere düzeninin bütünü ("Ürün ekibi"). |
| **Ajan** | PTY içinde çalışan yapay zekâ kodlama CLI'ı (ör. `claude`, `codex`, `gemini`). |
| **Sağlayıcı (Provider)** | Modeli sunan firma/servis (Anthropic, OpenAI, Google…). |
| **Hesap (Account / Profil)** | Bir sağlayıcıda kimlik + yapılandırma dizini + (varsa) API anahtarı. |
| **Adaptör** | Belirli bir ajan CLI'ını Kovan'a bağlayan modül (algılama, olay eşleme, başlatma). |
| **Amaç (Purpose)** | Oturumun ne için kullanıldığı; ikonun kaynağı. |
| **Olay köprüsü** | Ajan hook'larından Kovan'a giden yerel IPC kanalı (`kovan-hook` → Unix soketi). |
| **OSC** | Operating System Command kaçış dizileri (ör. OSC 7, OSC 133, OSC 9). |

---

## 2. Ürün hedefleri ve kapsam dışı

### 2.1 Hedefler

| # | Hedef | Ölçüt |
|---|---|---|
| H1 | Çok sayıda ajan oturumu arasında hızlı ve kayıpsız geçiş | Sekme geçişi < 16 ms (bir kare); ⌘1–9, ⌥⌘↑↓, ⌘K |
| H2 | Her oturumda model / hesap / durum görünürlüğü | Sidebar, sekme şeridi, başlık, inspector ve durum çubuğunda tutarlı |
| H3 | Hesap izolasyonu | Her hesap kendi yapılandırma dizini ve gizli anahtarıyla; çapraz sızıntı yok |
| H4 | Amaca göre otomatik ikon | İlk anlamlı olaydan sonra ≤ 2 sn içinde sınıflandırma; elle geçersiz kılma |
| H5 | Yerel, hızlı, enerji verimli | Apple Silicon'a özel derleme, Metal ile render, arka plan sekmelerinde render yok |
| H6 | Ajanlardan bağımsızlık | Yeni bir CLI'ı yalnızca yeni bir adaptörle desteklemek |

### 2.2 Kapsam dışı (v1)

- Windows/Linux sürümü, Intel Mac desteği.
- Kovan'ın kendisinin bir yapay zekâ ajanı olması veya model çağrısı yapması (Kovan modelleri **barındırmaz/çağırmaz**; CLI'ları yönetir).
- SSH bağlantı yöneticisi, uzak oturum senkronizasyonu (v2 adayı). İstisna (2026-12-10): sağ paneldeki gezgin, ön plandaki `ssh`'ın bağlandığı sunucunun dizinlerini kullanıcının onayıyla, salt okunur listeler — [[0016-remote-explorer-over-ssh]].
- Ajanların kimlik doğrulama (OAuth) akışlarını taklit etmek veya token'larını okumak.
- Mac App Store dağıtımı (bkz. §18.1).

---

## 3. Kullanıcılar ve senaryolar

### 3.1 Persona

- **Çok projeli geliştirici:** Aynı anda 3–4 depoda, her birinde 2–3 ajan çalıştırır.
- **Çok hesaplı kullanıcı:** İş hesabı (ör. Team planı) ve kişisel hesabı ayrı tutmak zorunda; bazı işlerde API anahtarlı başka sağlayıcıları kullanır.
- **Ekip lideri:** PR inceleme ve deploy ajanlarını izler; onay bekleyen ajanları hızla görmek ister.

### 3.2 Kullanıcı hikâyeleri

| ID | Hikâye |
|---|---|
| US-01 | Geliştirici olarak, yeni bir ajan sekmesini **hesap + model seçerek** tek kısayolla (⌘T) açmak istiyorum. |
| US-02 | Bir gruptaki tüm sekmeleri **klasör gibi daraltıp** açabilmek ve daraltılmışken bile içerde çalışan/onay bekleyen ajan olduğunu görmek istiyorum. |
| US-03 | Sidebar'ı **hesaba göre süzerek** yalnızca iş hesabıyla çalışan terminalleri görmek istiyorum. |
| US-04 | Bir ajan onay beklediğinde, o sekmeye gitmeden **bildirim ve rozet** görmek; sekmeye geçince **onay kartından** karar vermek istiyorum. |
| US-05 | Bir sekmenin modelini **⌘⇧M** ile, hesabını **⌘⇧A** ile değiştirmek istiyorum. |
| US-06 | Sekme ikonunun ne yaptığımı yansıtmasını (test → şişe, inceleme → göz) ve yanlışsa **elle düzeltmeyi** istiyorum. |
| US-07 | Bağlam penceresinin ne kadar dolduğunu ve hesap kullanımını **inspector'da** görmek istiyorum. |
| US-08 | Uygulamayı kapatıp açtığımda grupların, sekmelerin, dizinlerin ve (destekleniyorsa) ajan oturumlarının **geri yüklenmesini** istiyorum. |
| US-09 | Yapay zekâ kullanmayan **düz kabuk** sekmelerini de aynı ağaçta yönetmek istiyorum. |

---

## 4. Gereksinimler

### 4.1 Fonksiyonel gereksinimler

| ID | Gereksinim | Öncelik |
|---|---|---|
| FR-01 | xterm-256color uyumlu terminal emülasyonu (TrueColor, alternate screen, bracketed paste, fare raporlama, OSC 8 bağlantılar, OSC 52 pano) | Zorunlu |
| FR-02 | Sekme grupları: oluştur, yeniden adlandır, sırala (sürükle-bırak), daralt/aç, renk/ikon ata, sil | Zorunlu |
| FR-03 | Sol sidebar'da gruplar ve oturumlar **ağaç** olarak; her satırda amaç ikonu, başlık, hesap rozeti, model kısa adı, durum noktası, kısayol | Zorunlu |
| FR-04 | Aktif grubun oturumları üstte **yatay sekme şeridi** olarak | Zorunlu |
| FR-05 | Bölmeler (split): yatay/dikey bölme, bölmeler arası odak geçişi (⌘D, ⌘⇧D, ⌥⌘←→) | Zorunlu |
| FR-06 | Hesap profilleri: ekle/düzenle/sil; profil başına sağlayıcı, yapılandırma dizini, ortam değişkenleri, gizli anahtar (Keychain) | Zorunlu |
| FR-07 | Ajan başlatıcı: profil + model + çalışma dizini + başlangıç komutu ile yeni oturum | Zorunlu |
| FR-08 | Ajan algılama: elle başlatılan (`claude`, `codex`, `gemini`) ajanların da süreç ağacından algılanması | Zorunlu |
| FR-09 | Ajan olaylarını (oturum başı, istek, araç çağrısı, onay isteği, tur sonu, bildirim) hook'lar üzerinden alma | Zorunlu |
| FR-10 | Oturum durumu: `starting, idle, running, awaitingApproval, awaitingInput, completed, failed, exited` | Zorunlu |
| FR-11 | Amaç sınıflandırma (9 sınıf) ve ikon; elle geçersiz kılma ve "Otomatik"e dönüş | Zorunlu |
| FR-12 | Hesaba göre süzme (sidebar çipleri) | Zorunlu |
| FR-13 | Komut paleti (⌘K): terminale geç, model değiştir, hesap değiştir, komut çalıştır | Zorunlu |
| FR-14 | Inspector: model, sağlayıcı, hesap, dizin, git dalı, bağlam doluluğu, amaç ızgarası, hesap kullanımı | Zorunlu |
| FR-15 | Durum çubuğu: çalışan / onay bekleyen ajan sayısı, aktif hesap ve model | Zorunlu |
| FR-16 | Bildirimler: onay/girdi bekleme ve tur sonu için macOS bildirimi + Dock rozeti | Zorunlu |
| FR-17 | Onay kartı: adaptör destekliyorsa onay kararını yerel UI'dan iletme | Önemli |
| FR-18 | Hızlı giriş (composer): çok satırlı metni **bracketed paste** ile PTY'ye gönderme | Önemli |
| FR-19 | Oturum geri yükleme: düzen, dizin, komut; destekleyen ajanlarda `resume` ile devam | Önemli |
| FR-20 | Shell entegrasyonu: OSC 7 (dizin), OSC 133 (komut sınırları) için zsh/bash/fish betikleri | Önemli |
| FR-21 | Arama (⌘F), scrollback içinde komut sınırlarına atlama (⌘↑/⌘↓) | Önemli |
| FR-22 | Temalar (açık/koyu), yazı tipi, ligatür, satır aralığı ayarları | Önemli |
| FR-23 | Sekme/oturum başına özel ad ve renk | İsteğe bağlı |
| FR-24 | Oturum kaydı dışa aktarma (düz metin / asciicast) | İsteğe bağlı |

### 4.2 Fonksiyonel olmayan gereksinimler

| ID | Kategori | Gereksinim |
|---|---|---|
| NFR-01 | Gecikme | Tuş → ekranda glif: p95 < 8 ms (120 Hz ekranda 1 kare) |
| NFR-02 | Başlangıç | Soğuk açılış < 400 ms (pencere görünür + ilk kabuk istemi) |
| NFR-03 | Yeni sekme | < 60 ms (PTY + kabuk spawn, istem hariç) |
| NFR-04 | Ölçek | 50 eşzamanlı oturum; 10 tanesi aktif çıktı üretirken UI 120 fps |
| NFR-05 | Bellek | Boşta oturum başına < 25 MB (10.000 satır scrollback ile) |
| NFR-06 | Verim | `cat` ile 100 MB çıktı < 1,5 sn (M2 temel model) |
| NFR-07 | Enerji | Görünmeyen sekmelerde render durur; boşta CPU ≈ %0 |
| NFR-08 | Güvenilirlik | Bir oturumun çökmesi diğerlerini etkilemez; uygulama çökmesinde düzen kurtarılır |
| NFR-09 | Gizlilik | Varsayılan olarak hiçbir veri dışarı gönderilmez; telemetri isteğe bağlı |
| NFR-10 | Güvenlik | Gizli anahtarlar yalnızca Keychain'de; loglarda maskelenir |
| NFR-11 | Erişilebilirlik | VoiceOver ile sidebar/sekme/inspector gezilebilir; kontrast ≥ 4.5:1 |
| NFR-12 | Yerelleştirme | Türkçe ve İngilizce arayüz (String Catalog) |
| NFR-13 | Uyumluluk | macOS 14 (Sonoma) ve üzeri, yalnızca arm64 |
| NFR-14 | Genişletilebilirlik | Yeni ajan CLI'ı desteği yalnızca yeni bir `AgentAdapter` ile eklenebilir |

---

## 5. Mimari genel bakış

### 5.1 Katmanlar

```mermaid
flowchart TB
  subgraph UI["Sunum katmanı (SwiftUI + AppKit)"]
    W[MainWindowController] --> SB[SidebarView]
    W --> TS[TabStripView]
    W --> PH[PaneHeaderView]
    W --> TV[TerminalSurfaceView<br/>NSView + Metal]
    W --> IN[InspectorView]
    W --> ST[StatusBarView]
    W --> CP[CommandPalette]
  end

  subgraph APP["Uygulama katmanı"]
    WS[WorkspaceStore]
    SS[SessionStore]
    AS[AccountStore]
    NS[NotificationService]
    KB[KeymapService]
  end

  subgraph DOMAIN["Alan katmanı"]
    SM[SessionStateMachine]
    PC[PurposeClassifier]
    MC[ModelCatalog]
  end

  subgraph INFRA["Altyapı katmanı"]
    TE[TerminalEngine<br/>emülasyon + render]
    PTY[PTYHost / ProcessSpawner]
    PI[ProcessInspector<br/>libproc]
    AD[AgentAdapters<br/>Claude · Codex · Gemini · Generic]
    EB[EventBridge<br/>Unix socket sunucusu]
    DB[(SQLite / GRDB)]
    KC[(Keychain)]
  end

  HOOK[[kovan-hook<br/>yardımcı ikili]] -- JSON satırları --> EB
  AGENT[[Ajan CLI süreci]] -- hook çağırır --> HOOK
  PTY <--> AGENT

  UI --> APP --> DOMAIN
  APP --> INFRA
  AD --> SM
  EB --> AD
  PI --> AD
  TE --> PC
```

### 5.2 Süreç modeli

| Süreç | Görev |
|---|---|
| `Kovan.app` (ana süreç) | UI, durum yönetimi, PTY'ler, IPC sunucusu. Tek süreç; oturumlar ayrı **iş parçacıklarında** (IO) yönetilir. |
| Kabuk / ajan alt süreçleri | Her oturum için `forkpty` ile oluşturulan süreç ağacı. |
| `kovan-hook` | Ajan CLI'larının hook olarak çağırdığı küçük, durumsuz komut satırı aracı. stdin'den JSON okur, Unix soketine iletir, hızlıca çıkar. |
| `kovan` (CLI, isteğe bağlı) | Terminal içinden Kovan'ı yönetmek için: `kovan new --profile sirket --model opus`, `kovan purpose test`, `kovan notify "…"`. |

> **Karar:** v1'de ayrı bir arka plan daemon'u **yok**. Oturumlar ana süreçte yaşar. Uygulama kapanırken oturumlar sonlandırılır (kullanıcı uyarılır). "Uygulama kapanınca da ajanlar çalışsın" ihtiyacı v2'de `kovand` (launchd ajanı) ile ele alınacak (bkz. §25).

### 5.3 Ana veri akışları

**A. Klavye girdisi → ekran**
`NSEvent` → `KeymapService` (uygulama kısayolu mu?) → değilse `TerminalEngine.encodeKey` → PTY master `write` → kabuk/ajan → PTY çıktısı → IO iş parçacığında `TerminalEngine.feed(bytes)` → kirli satırlar → bir sonraki ekran yenilemesinde Metal render.

**B. Ajan olayı → UI**
Ajan CLI hook'u tetikler → `kovan-hook <event>` → stdin JSON + ortamdaki `KOVAN_SESSION_ID`/`KOVAN_TOKEN` → Unix soketi → `EventBridge` → ilgili `AgentAdapter.normalize()` → `AgentEvent` → `SessionStateMachine` + `PurposeClassifier` + `NotificationService` → `SessionStore` (`@Observable`) → SwiftUI yeniden çizer.

**C. Terminal çıktısından sinyal**
`TerminalEngine` OSC 7 / 133 / 9 / 777 / 0-2 (başlık) / 9;4 (ilerleme) dizilerini ayrıştırıp `TerminalSignal` olarak yayınlar → adaptörler ve sınıflandırıcı bunları zayıf sinyal olarak kullanır.

---

## 6. Teknoloji seçimleri ve mimari kararlar (ADR)

> [!note] Kararların güncel kaydı
> Bu bölümdeki sekiz karar `adr/` notlarına taşındı ([[0011-docs-in-vault]]); durum ve sonraki değişiklikler orada izlenir: [[0001-swift6-swiftui-appkit-hybrid|ADR-0001]] · [[0002-terminal-engine-abstraction|ADR-0002]] · [[0003-sqlite-grdb-persistence|ADR-0003]] · [[0004-keychain-secrets|ADR-0004]] · [[0005-hook-first-agent-integration|ADR-0005]] · [[0006-unix-socket-jsonl-ipc|ADR-0006]] · [[0007-developer-id-distribution|ADR-0007]] · [[0008-unidirectional-data-flow|ADR-0008]]. Sonraki kararlar: [[0009-stores-in-kovanui|ADR-0009]] · [[0010-swift-testing-unit-tests|ADR-0010]] · [[0011-docs-in-vault|ADR-0011]]. `TerminalEngine` sözleşmesinin metni bu bölümde kalır.

### ADR-001 — Dil ve UI çatısı: Swift 6 + SwiftUI/AppKit hibrit

- **Karar:** Uygulama Swift 6 (strict concurrency) ile yazılır. Pencere iskeleti, sidebar, inspector, palet ve ayarlar **SwiftUI**; terminal yüzeyi ve odak/klavye yönetimi **AppKit (`NSView`)** ile.
- **Gerekçe:** Terminal yüzeyi düşük seviyeli klavye (IME, `NSTextInputClient`), Metal katmanı ve hassas odak yönetimi gerektirir; bunlar AppKit'te olgundur. Geri kalan arayüz SwiftUI ile hızlı geliştirilir.
- **Sonuç:** `NSViewRepresentable` ile köprü; pencere `NSWindow` + `NSSplitViewController` (sidebar / içerik / inspector) üzerinde SwiftUI barındırır.

### ADR-002 — Terminal motoru: soyutlama + iki aday

`TerminalEngine` protokolü arkasında iki aday değerlendirilir:

| Ölçüt | **libghostty** (Ghostty çekirdeği) | **SwiftTerm** |
|---|---|---|
| Dil | Zig çekirdek, C API | Saf Swift |
| Render | Metal (macOS), GPU hızlandırmalı | CoreText; isteğe bağlı Metal |
| Doğruluk/performans | Çok yüksek (Ghostty macOS uygulaması bunu kullanıyor) | İyi |
| API kararlılığı | **Henüz kararlı değil**, sürümler arasında değişebilir | Kararlı, SPM paketi |
| Entegrasyon maliyeti | Yüksek (Zig derleme zinciri veya önceden derlenmiş XCFramework) | Düşük |
| OSC özelleştirme | C geri çağrıları ile | Swift delegate ile kolay |

- **Karar:** **MVP'de SwiftTerm** (hız ve risk), `TerminalEngine` protokolü ile soyutlanmış. **Faz 2'de libghostty spike'ı**: NFR-01/04/06 ölçütlerinde SwiftTerm yetersiz kalırsa geçiş yapılır.
- **Kural:** UI katmanı hiçbir zaman motorun somut tipine bağımlı olmaz.
- **Doğrulama (F0-TERM-01, 2026-12-08):** SwiftTerm 1.99.6 Metal renderer'ı test makinesinde NFR-01 ve NFR-06'yı karşıladı; SwiftTerm ile devam edilir ([[0002-terminal-engine-abstraction]]). Yüzey ve render motordan gelir ([[0012-engine-provides-surface]]).

```swift
// Sözleşme ADR-0012 ile güncellendi: yüzey ve klavye motorun içindedir.
public protocol TerminalEngine: AnyObject, Sendable {
    func feed(_ bytes: [UInt8])                                   // PTY çıktısı; her iş parçacığından
    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void)   // tuş, yapıştırma, fare, sorgu yanıtı → PTY
    @MainActor func encodePaste(_ text: String) -> [UInt8]        // composer; bracketed paste destekli
    func snapshot(rows: Range<Int>) async -> GridSnapshot         // arama / sınıflandırma için
    func bufferText(lastLines: Int) async -> [String]             // etkin tamponun son satırları, kaydırma geçmişi dahil (yan asistanın bağlamı, 2026-12-11)
    var signals: AsyncStream<TerminalSignal> { get }              // OSC vb.
    var sizeChanges: AsyncStream<TerminalSize> { get }            // görünüm yeniden boyutlanınca → PTY
    @MainActor func makeSurface() -> TerminalSurface
}

@MainActor
public protocol TerminalSurface: AnyObject {
    var view: NSView { get }                    // UI için opak
    var isRenderingPaused: Bool { get set }     // görünmeyen sekme çizmez
    func apply(_ appearance: TerminalAppearance) // yazı tipi, renkler, imleç
    func requestImmediateFrame()                // etkileşimli yankı: ekran ritmini bekleme
    func focus()
}

public enum TerminalSignal: Sendable {
    case title(String)                        // OSC 0/2
    case workingDirectory(URL)                // OSC 7 — bu Mac'in host'u (boş, localhost, gethostname)
    case remoteWorkingDirectory(host: String, path: String) // OSC 7 — başka makine (ssh); yerel dizine yazılmaz (2026-12-10, ADR-0016)
    case promptStart, commandStart            // OSC 133 A / B
    case commandExecuted                      // OSC 133 C
    case commandFinished(exitCode: Int32?)    // OSC 133 D
    case notification(title: String?, body: String)   // OSC 9 / 777
    case progress(state: ProgressState, percent: Int?) // OSC 9;4
    case bell
    case hyperlink(URL)                       // OSC 8
    case clipboardWrite(String)               // OSC 52 (izin kontrollü)
    case alternateScreen(Bool)                // DEC 47 / 1047 / 1049: tam ekran programa giriş / çıkış (2026-12-09)
}
```

### ADR-003 — Kalıcılık: SQLite (GRDB.swift)

- **Karar:** Çalışma alanı, gruplar, oturum meta verisi, hesap profilleri (gizli olmayan alanlar), olay geçmişi SQLite'ta; erişim GRDB ile.
- **Gerekçe:** İlişkisel yapı (grup → oturum → olay), göç (migration) desteği, WAL ile eşzamanlı okuma, tek dosya yedeklenebilirlik. Core Data/SwiftData'ya göre şema ve sorgu kontrolü daha açık.

### ADR-004 — Gizli bilgiler: Keychain

- API anahtarları yalnızca macOS Keychain'de (`kSecClassGenericPassword`, servis `app.kovan.account`, hesap = profil UUID). Veritabanında yalnızca Keychain referansı tutulur.

### ADR-005 — Ajan entegrasyonu: hook öncelikli, çıktı ayrıştırma son çare

- **Karar:** Ajan durumu öncelikle CLI'ların resmi **hook** mekanizmalarından alınır. Terminal çıktısını "ekran kazıma" ile yorumlamak yalnızca yedek sinyaldir.
- **Gerekçe:** Ekran çıktısı sürümden sürüme değişir ve kırılgandır; hook'lar yapılandırılmış JSON verir.

### ADR-006 — IPC: Unix domain socket + JSON Lines

- **Karar:** `kovan-hook` → ana uygulama iletişimi `~/Library/Application Support/Kovan/run/kovan.sock` üzerinden, satır başına bir JSON nesnesi.
- **Uygulama notu (2026-12-09):** Soket yolu `sockaddr_un` sınırını (103 bayt) aşarsa — uzun kullanıcı adı ya da veri klasörünün başka yere alınması — soket kullanıcının özel geçici dizininde, veri klasörünün yolundan türetilen adla (`kovan-<özet>/kovan.sock`) açılır. Oturumlar yolu `KOVAN_SOCKET` ile aldığı için başka bir şey değişmez.
- **Alternatifler:** XPC (yardımcı ikilinin her ajan tarafından çağrılması ve bundle dışı süreçlerden bağlantı açısından karmaşık), HTTP localhost (port çakışması, gereksiz yüzey).

### ADR-007 — Dağıtım: Developer ID + noter onayı, App Store dışı

- Terminal emülatörünün keyfi süreç başlatması App Sandbox ile bağdaşmaz. Hardened Runtime + notarization + Sparkle güncellemeleri.

### ADR-008 — Mimari desen: tek yönlü veri akışı + `@Observable` store'lar

- Store'lar `@MainActor @Observable` sınıflardır; yan etkiler `actor` tabanlı servislerde (PTY, EventBridge, Persistence). UI yalnızca store'ları okur, niyetleri (intent) store metotlarına iletir.

---

## 7. Alan modeli

### 7.1 Varlık ilişkileri

```mermaid
erDiagram
  WORKSPACE ||--o{ TAB_GROUP : içerir
  TAB_GROUP ||--o{ SESSION : içerir
  SESSION }o--|| ACCOUNT_PROFILE : "kullanır (opsiyonel)"
  ACCOUNT_PROFILE }o--|| PROVIDER : "ait"
  SESSION ||--o{ AGENT_EVENT : üretir
  SESSION ||--o| PANE_LAYOUT : "yerleşim"
  PROVIDER ||--o{ MODEL : sunar
```

### 7.2 Swift tipleri

Paketler arasında paylaşılan diğer tipler de (`TerminalSize`, `TerminalSignal`, `SpawnSpec`, `ProcessInfoSnapshot`, `ModelRef`, `KeychainRef`, `ApprovalRequest`, `ApprovalDecision`, `ToolInputSummary`, `StartSource`, `RawHookEvent`) `KovanCore`'da tanımlıdır: [[0013-shared-types-and-reducer-input]].

```swift
public struct WorkspaceID: Hashable, Codable, Sendable { public let raw: UUID }
public struct GroupID: Hashable, Codable, Sendable { public let raw: UUID }
public struct SessionID: Hashable, Codable, Sendable { public let raw: UUID }
public struct AccountID: Hashable, Codable, Sendable { public let raw: UUID }

public struct TabGroup: Identifiable, Codable, Sendable {
    public let id: GroupID
    public var name: String                 // "ödeme-servisi"
    public var rootDirectory: URL?          // varsayılan çalışma dizini
    public var colorToken: String?          // tema token'ı
    public var isCollapsed: Bool
    public var sortIndex: Int
}

public enum ProviderKind: String, Codable, Sendable {
    case anthropic, openai, google, local, custom
}

public enum AgentKind: String, Codable, Sendable {
    case claudeCode = "claude-code"
    case codex
    case geminiCLI = "gemini-cli"
    case generic          // tanınmayan ajan / komut
    case none             // düz kabuk
}

public struct AccountProfile: Identifiable, Codable, Sendable {
    public let id: AccountID
    public var displayName: String          // "Şirket"
    public var badgeLetter: Character       // "Ş"
    public var colorToken: String           // "account.teal"
    public var provider: ProviderKind
    public var agent: AgentKind             // bu profil hangi CLI için
    public var planLabel: String?           // "Claude Team", "API anahtarı"
    public var configDirectory: URL?        // ör. ~/.kovan/profiles/sirket/claude
    public var environment: [String: String]        // gizli olmayan ek env
    public var secretRefs: [String: KeychainRef]    // ör. ["GEMINI_API_KEY": ref]
    public var defaultModelID: String?
}

public enum Purpose: String, Codable, CaseIterable, Sendable {
    case code, review, test, debug, docs, deploy, refactor, research, shell
}

public enum PurposeSource: String, Codable, Sendable { case automatic, manual }

public enum SessionStatus: String, Codable, Sendable {
    case starting, idle, running, awaitingApproval, awaitingInput,
         completed, failed, exited
}

public struct SessionMeta: Identifiable, Codable, Sendable {
    public let id: SessionID
    public var groupID: GroupID
    public var title: String                 // "Checkout refactor"
    public var titleIsUserSet: Bool
    public var workingDirectory: URL
    public var gitBranch: String?            // Kovan dizinin .git/HEAD'inden okur (§14.4)
    public var launchCommand: [String]?      // ["claude", "--model", "opus"]
    public var agent: AgentKind
    public var accountID: AccountID?
    public var modelID: String?              // "claude-opus-5-5"
    public var modelDisplayName: String?     // "Claude Opus 5.5"
    public var agentSessionID: String?       // CLI'ın kendi oturum kimliği (resume için)
    public var purpose: Purpose
    public var purposeSource: PurposeSource
    public var status: SessionStatus
    public var hasUnreadCompletion: Bool
    public var context: ContextUsage?
    public var sortIndex: Int
    public var createdAt: Date
    public var lastActivityAt: Date
}

public struct ContextUsage: Codable, Sendable {
    public var usedTokens: Int?
    public var windowTokens: Int?
    public var usedPercent: Double?          // 0...100
    public var costUSD: Double?
}
```

### 7.3 Çalışma zamanı (kalıcı olmayan) nesneler

```swift
@MainActor @Observable
final class SessionRuntime {
    let meta: SessionMeta            // store tarafından güncellenir
    let engine: TerminalEngine
    let pty: PTYHandle
    var foregroundProcess: ProcessInfoSnapshot?   // ProcessInspector'dan
    var remoteTarget: SSHTarget?     // ön plandaki etkileşimli ssh'ın hedefi; yalnızca bellekte (ADR-0016)
    var remoteDirectory: String?     // uzak kabuğun son dizini: OSC 7, yoksa istem başlığı (`~kullanıcı/…`)
    var remoteUser: String?          // istem başlığından uzak kullanıcı (su / sudo -i ile değişir)
    let explorer: ExplorerTree       // sağ paneldeki gezginin ağacı (kök, açık klasörler, listeler)
    var lastSignals: RingBuffer<TerminalSignal>
    var pendingApproval: ApprovalRequest?
    var isVisible: Bool              // render kararı için
}
```

---

## 8. Kalıcılık ve veri depolama

### 8.1 Dosya yerleşimi

```
~/Library/Application Support/Kovan/
├── kovan.sqlite              # ana veritabanı (WAL)
├── run/
│   └── kovan.sock            # IPC soketi (0600)
├── scrollback/               # isteğe bağlı, sıkıştırılmış scrollback anlık görüntüleri
│   └── <session-uuid>.zst
├── shell-integration/        # zsh/bash/fish betikleri
└── logs/                     # yalnızca debug modunda

~/.kovan/profiles/            # hesap profillerinin CLI yapılandırma dizinleri (kullanıcı görebilir)
├── sirket/claude/            # CLAUDE_CONFIG_DIR
├── kisisel/claude/
├── openai/codex/             # CODEX_HOME
└── google/gemini/

~/.config/kovan/config.toml   # kullanıcı tercihleri (elle düzenlenebilir)
```

### 8.2 Veritabanı şeması (v1)

```sql
CREATE TABLE workspace (
  id            TEXT PRIMARY KEY,
  name          TEXT NOT NULL,
  window_frame  TEXT,                 -- JSON: {x,y,w,h}
  sidebar_width REAL NOT NULL DEFAULT 288,
  inspector_open INTEGER NOT NULL DEFAULT 1,
  active_session_id TEXT
);

CREATE TABLE tab_group (
  id            TEXT PRIMARY KEY,
  workspace_id  TEXT NOT NULL REFERENCES workspace(id) ON DELETE CASCADE,
  name          TEXT NOT NULL,
  root_dir      TEXT,
  color_token   TEXT,
  is_collapsed  INTEGER NOT NULL DEFAULT 0,
  sort_index    INTEGER NOT NULL
);

CREATE TABLE account_profile (
  id             TEXT PRIMARY KEY,
  display_name   TEXT NOT NULL,
  badge_letter   TEXT NOT NULL,
  color_token    TEXT NOT NULL,
  provider       TEXT NOT NULL,       -- anthropic|openai|google|local|custom
  agent          TEXT NOT NULL,       -- claude-code|codex|gemini-cli|generic
  plan_label     TEXT,
  config_dir     TEXT,
  env_json       TEXT NOT NULL DEFAULT '{}',
  secret_refs_json TEXT NOT NULL DEFAULT '{}',
  default_model  TEXT,
  sort_index     INTEGER NOT NULL
);

CREATE TABLE session (
  id               TEXT PRIMARY KEY,
  group_id         TEXT NOT NULL REFERENCES tab_group(id) ON DELETE CASCADE,
  title            TEXT NOT NULL,
  title_user_set   INTEGER NOT NULL DEFAULT 0,
  cwd              TEXT NOT NULL,
  git_branch       TEXT,
  launch_cmd_json  TEXT,
  agent            TEXT NOT NULL,
  account_id       TEXT REFERENCES account_profile(id) ON DELETE SET NULL,
  model_id         TEXT,
  model_display    TEXT,
  agent_session_id TEXT,
  purpose          TEXT NOT NULL,
  purpose_source   TEXT NOT NULL,
  status           TEXT NOT NULL,
  unread_done      INTEGER NOT NULL DEFAULT 0,
  ctx_used         INTEGER,
  ctx_window       INTEGER,
  ctx_percent      REAL,
  cost_usd         REAL,
  sort_index       INTEGER NOT NULL,
  created_at       REAL NOT NULL,
  last_activity_at REAL NOT NULL
);
CREATE INDEX idx_session_group ON session(group_id, sort_index);

CREATE TABLE pane_layout (
  workspace_id TEXT PRIMARY KEY REFERENCES workspace(id) ON DELETE CASCADE,
  tree_json    TEXT NOT NULL          -- bölme ağacı (bkz. §15.4)
);

CREATE TABLE agent_event (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id  TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE,
  ts          REAL NOT NULL,
  kind        TEXT NOT NULL,          -- normalize edilmiş olay türü
  tool_name   TEXT,
  summary     TEXT,                   -- kısaltılmış, gizli veriden arındırılmış
  payload_json TEXT                   -- yalnızca debug modunda tutulur
);
CREATE INDEX idx_event_session_ts ON agent_event(session_id, ts);
```

- **Saklama politikası:** `agent_event` oturum başına son 500 kayıt (FIFO); `payload_json` varsayılan olarak `NULL`.
- **Göçler:** `DatabaseMigrator` ile sürümlü; her göç geri alınabilir olacak şekilde test edilir.
- **Yazma stratejisi:** UI durum değişiklikleri 250 ms'lik debounce ile toplu yazılır; uygulama kapanışında `flush`.

---

## 9. Terminal çekirdeği: PTY, süreç ve emülasyon

### 9.1 PTY oluşturma

- `forkpty(3)` ile master/slave çifti; çocuk süreçte `login_tty` davranışı, `setsid`, kontrol terminali.
- Başlangıç boyutu: `struct winsize` (sütun, satır, piksel boyutları) görünüm ölçüsünden hesaplanır.
- Kabuk: kullanıcının giriş kabuğu (`getpwuid(getuid())->pw_shell`), **login** modunda (`-zsh` şeklinde `argv[0]`).
- Master FD `O_NONBLOCK`; okuma `DispatchSource.makeReadSource` ile özel bir IO kuyruğunda (`qos: .userInteractive` aktif sekme, `.utility` arka plan).
- **Çıkış asla bekletmez:** çıkmakta olan süreç, yazdığı çıktı okunana kadar çekirdekte bekler; okuma oturumun seri kuyruğunda yapıldığı için aynı kuyrukta `waitpid` ile beklemek karşılıklı kilitlenmedir. Çıkış yolu önce okur, `waitpid(WNOHANG)` ile sorar ve süreç toplanana kadar kısa aralıklarla yineler ([[terminal-map#PTY & Process]]).
- **Toplu okuma:** Darwin PTY okuma başına ≈ 1 KiB verir. Okuyucu `EAGAIN` aldığında elindeki parti ≥ 1 KiB ise ≈ 100 µs daha okumayı dener, sonra partiyi (en çok 64 KiB) motora verir; daha küçük çıktılar (tuş yankısı) bekletilmez. Ölçüm: 100 MB için 104 000 yerine 3 200 parti, süre yarıdan aza iner ([[0012-engine-provides-surface]]).

```swift
actor PTYHost {
    func spawn(_ spec: SpawnSpec) throws -> PTYHandle
    func write(_ handle: PTYHandle, _ bytes: [UInt8]) async
    func resize(_ handle: PTYHandle, cols: UInt16, rows: UInt16, pxW: UInt16, pxH: UInt16)
    func terminate(_ handle: PTYHandle, grace: Duration) async   // SIGHUP → SIGTERM → SIGKILL
}

// Uygulamada `write` ve `resize` tuş başına aktör geçişi olmasın diye `PTYHandle` üzerindedir;
// `PTYHost` başlatma ve sonlandırmayı yönetir. Ayrıntı: terminal-map notu, "PTY & Process".
struct SpawnSpec: Sendable {
    var executable: String           // varsayılan: kullanıcı kabuğu
    var arguments: [String]
    var workingDirectory: URL
    var environment: [String: String]
    var initialSize: TerminalSize
}
```

### 9.2 Ortam değişkenleri (her oturuma enjekte edilir)

| Değişken | Değer / amaç |
|---|---|
| `TERM` | `xterm-256color` (ileride özel `xterm-kovan` terminfo) |
| `COLORTERM` | `truecolor` |
| `TERM_PROGRAM` / `TERM_PROGRAM_VERSION` | `Kovan` / sürüm |
| `KOVAN_SESSION_ID` | Oturum UUID'si — hook olaylarını oturuma bağlar |
| `KOVAN_TOKEN` | Oturum başına rastgele 128 bit belirteç (IPC doğrulaması) |
| `KOVAN_SOCKET` | IPC soket yolu |
| `KOVAN_HOOK` | `kovan-hook` ikilisinin mutlak yolu |
| `CLAUDE_CONFIG_DIR` | Profil Claude Code içinse, profilin yapılandırma dizini |
| `CODEX_HOME` | Profil Codex içinse, profilin dizini |
| `GEMINI_API_KEY`, `GEMINI_MODEL` | Profil Gemini içinse (anahtar Keychain'den, yalnızca çocuk sürece) |
| `LANG`, `LC_CTYPE` | Sistemden; yoksa `tr_TR.UTF-8` / `en_US.UTF-8` |

> Gizli değerler yalnızca `execve` ortamına girer; Kovan'ın kendi süreç ortamına, loglara veya veritabanına yazılmaz.

### 9.3 Süreç denetleyici (ProcessInspector)

Amaç: PTY'nin ön plan sürecini ve süreç ağacını bilmek (elle başlatılan ajanları algılamak, başlıkta komut adını göstermek, kapatırken uyarmak).

- Ön plan süreç grubu: `tcgetpgrp(masterFD)`.
- Süreç bilgisi: `libproc` — `proc_pidpath`, `proc_pidinfo(PROC_PIDTBSDINFO)`, çocuklar için `proc_listchildpids`.
- Argümanlar: `sysctl(KERN_PROCARGS2)` (yalnızca ajan tanıma için; değerler saklanmaz).
- Çalışma dizini: `proc_pidinfo(PROC_PIDVNODEPATHINFO)` → OSC 7 gelmezse yedek.
- Tarama sıklığı: aktif sekmede 500 ms, arka planda 2 sn; yalnızca PTY'de çıktı/girdi olduğunda (olay güdümlü + seyreltme).

> **Uygulama notu (2026-12-09).** Elle başlatılan ajanın birincil işareti hook'tur: her oturum — düz kabuk dahil — §9.2 değişkenlerini taşır, bu yüzden kabukta elle çalıştırılan ve hook'ları kurulu bir CLI'nin ilk olayı oturumu o ajanın oturumuna çevirir; ajanın `sessionEnded` olayında oturum yeniden düz kabuk olur. Sahiplenme yalnızca ajanın çalıştığını gösteren olaylarla olur (oturum başlangıcı, istem, araç çağrısı, onay isteği): hook'lar ayrı süreçlerdir ve sırasız gelebilir, bitişin ardından gelen bir status line ya da stop sekmeyi yeniden ajan sekmesi yapmaz. Bitiş bildirilmezse (CLI öldürüldü, hook bütçesini kaçırdı) ön plan süreci izlenir: bir komut ön plandan çıkıp kabuk isteme döndüğünde ajan ayrılır. Süreç taraması hook'u olmayan CLI'ler için yedek işarettir (bkz. §6 ADR-005).

Ajan tanıma kuralları (`AgentAdapter.matches(process:)`):

| Ajan | Eşleşme |
|---|---|
| Claude Code | yürütülebilir ad `claude` veya `node …/@anthropic-ai/claude-code/…` |
| Codex | ad `codex` veya `node …/@openai/codex/…` |
| Gemini CLI | ad `gemini` veya `node …/@google/gemini-cli/…` |
| Generic | Kullanıcının ayarlarda tanımladığı desenler (`aider`, `opencode` vb.) |

### 9.4 Shell entegrasyonu

Kovan, `ZDOTDIR` yönlendirmesiyle (zsh), `--rcfile` (bash) ve `XDG_DATA_DIRS` ile (fish) kendi entegrasyon betiğini, kullanıcının rc dosyalarını değiştirmeden yükler. Betik şunları üretir:

- **OSC 7** — her istemde `file://<host><cwd>`. Host boşsa, `localhost` / loopback ise ya da bu Mac'in adıysa (`gethostname`, ilk etiket dahil) yerel dizindir; başka bir host (ssh içindeki uzak kabuk) `remoteWorkingDirectory` sinyali olur ve oturumun yerel dizinine yazılmaz — [[0016-remote-explorer-over-ssh]].
- **OSC 0 / 2 (ssh içinde)** — Debian / RHEL varsayılan istem başlığı `kullanıcı@makine: dizin`; ön planda ssh varken uzak kullanıcı ve (OSC 7 yoksa) uzak dizin buradan okunur (`RemotePrompt`, 2026-12-10).
- **OSC 133 A/B/C/D** — istem başlangıcı, komut başlangıcı, çıktı başlangıcı, komut bitişi + çıkış kodu.
- **OSC 2** — sekme başlığı önerisi (çalışan komut).

Bu sinyaller: yeni sekmeyi aynı dizinde açma, scrollback'te komutlar arası atlama, inspector'da dizin/dal gösterimi ve düz kabuk sekmelerinde durum (çalışıyor/boşta) için kullanılır.

### 9.5 Emülasyon kapsamı

xterm/VT220 temel dizileri, DEC özel modları (1049 alternate screen, 2004 bracketed paste, 1000/1002/1006 fare, 2026 senkron çıktı), DECSCUSR imleç biçimleri, OSC 0/2/4/7/8/9/10/11/12/52/133/777, OSC 9;4 ilerleme, Kitty klavye protokolü (Faz 2), Sixel/Kitty grafik (Faz 3).

---

## 10. Ajan entegrasyon katmanı

### 10.1 Adaptör sözleşmesi

> [!note] Uygulamadaki sözleşme (2026-12-08)
> **Ek (2026-12-09, oturum kaydı):** `transcriptPath(in: RawHookEvent) -> URL?` — hook yükünün gösterdiği oturum kaydı dosyası (`transcript_path`; mutlak ve `.jsonl` değilse `nil`); `transcriptEvents(from lines: [Data]) -> [AgentEvent]` — kaydın yeni satırlarından yalnızca `modelChanged` ve `contextUpdated` üretir. Varsayılanları "yok". Okumayı adaptör değil `TranscriptUsageReader` yapar (§14.4).
> **Ek (2026-12-11, [[0015-side-assistant-headless-cli#Düzeltme (2026-12-11) — güncel modeller, hız, ilerleme]]):** `modelListPlan(profile:) -> AgentLaunchPlan?` ve `models(fromListing:) -> [CatalogModel]` — CLI'nin kendi model listesi (Codex: `codex debug models`); `assistantProgress(fromLine:) -> AssistantProgress?` — asistan turunun akan bir çıktı satırından ilerleme (düşünüyor, okuyor, arıyor, komut, yanıt). Varsayılanları "yok".
> **Ek (2026-12-09, [[0015-side-assistant-headless-cli|ADR-0015]]):** `hasAssistantMode`, `assistantPlan(profile:model:turn:) -> AgentLaunchPlan?` ve `assistantReply(from:) -> AssistantReply?` — CLI'nin terminalsiz tek mesajlık kipi; varsayılanları "yok". `AgentLaunchPlan.removedEnvironment`: CLI'nin devralmaması gereken değişkenler.
>
> Aşağıdaki taslaktan farklar: `kind` örnek özelliğidir; `launchSpec` yerine `launchPlan(profile:model:resume:) -> AgentLaunchPlan` vardır — plan komut satırını (çıplak komut adı olabilir; başlatıcı kullanıcının giriş kabuğu üzerinden çözer), gizli olmayan ortam eklerini ve gizli anahtarları yalnızca `KeychainRef` olarak taşır; `installHooks` / `uninstallHooks` `HookInstallOptions` (kuru çalıştırma, karar bekleme süresi) alır ve fark için `HookInstallReport` döner; `decisionOutput(for:request:)` CLI'ın hook protokolünün beklediği çıktıyı üretir; `minimumCLIVersion` eklendi. Güncel imzalar: [[integration-map#Adapter Contract]].

```swift
public protocol AgentAdapter: Sendable {
    static var kind: AgentKind { get }

    /// Süreç ağacındaki bir sürecin bu ajana ait olup olmadığı.
    func matches(_ process: ProcessInfoSnapshot) -> Bool

    /// Profil + model ile başlatma komutunu ve env'i üretir.
    func launchSpec(profile: AccountProfile, model: ModelRef?, cwd: URL,
                    resume agentSessionID: String?) throws -> SpawnSpec

    /// Profilin yapılandırma dizinine Kovan hook'larını kurar/günceller (idempotent).
    func installHooks(into profile: AccountProfile, hookBinary: URL) throws -> HookInstallReport
    func uninstallHooks(from profile: AccountProfile) throws

    /// CLI'a özgü ham olayı normalize eder.
    func normalize(_ raw: RawHookEvent) -> [AgentEvent]

    /// Terminal sinyallerinden (OSC, başlık) yedek olay çıkarımı.
    func infer(from signal: TerminalSignal, current: SessionStatus) -> AgentEvent?

    /// Çalışan oturumda model değiştirme stratejisi.
    func modelSwitchStrategy(to model: ModelRef) -> ModelSwitchStrategy

    /// Onay kararını CLI'a iletme yeteneği.
    var approvalCapability: ApprovalCapability { get }
}

public enum ModelSwitchStrategy: Sendable {
    case injectInput(String)        // ör. "/model <id>\r" PTY'ye yazılır
    case restartWithResume          // süreç yeniden başlatılır, oturum devam ettirilir
    case restartFresh               // yeni süreç, yeni oturum
    case unsupported
}

public enum ApprovalCapability: Sendable {
    case hookDecision               // hook yanıtı ile allow/deny döndürülebilir
    case keystrokes(allow: [UInt8], deny: [UInt8])   // kırılgan; özellik bayrağı arkasında
    case none                       // yalnızca bilgilendirme + sekmeye odak
}
```

### 10.2 Normalize edilmiş olay modeli

```swift
public enum AgentEvent: Sendable {
    case sessionStarted(agentSessionID: String?, model: ModelRef?, source: StartSource)
    case sessionEnded(reason: String?)
    case promptSubmitted(text: String)                 // sınıflandırıcı için; saklanmaz
    case toolWillRun(name: String, input: ToolInputSummary)
    case toolDidRun(name: String, ok: Bool)
    case approvalRequested(ApprovalRequest)
    case awaitingInput(message: String?)
    case turnCompleted
    case turnFailed(message: String?)
    case contextUpdated(ContextUsage)
    case modelChanged(ModelRef)
    case notification(title: String?, body: String)
    case compacting
    case accountUsageUpdated(AccountUsage)             // hesap limitleri (ör. 5 saatlik pencere); 2026-12-08'de eklendi
}
```

`ToolInputSummary` yalnızca sınıflandırma için gereken alanları taşır (araç adı, komutun ilk kelimeleri, dosya uzantısı); dosya içerikleri ve tam komutlar saklanmaz.

### 10.3 Claude Code adaptörü

**Hesap izolasyonu.** Claude Code, `CLAUDE_CONFIG_DIR` ortam değişkeni ayarlandığında yapılandırmasını ve oturum durumunu varsayılan `~/.claude` yerine o dizinden okur. Kovan her Claude profili için ayrı bir dizin oluşturur (`~/.kovan/profiles/<profil>/claude`) ve oturumu bu değişkenle başlatır. İlk açılışta CLI kendi giriş akışını gösterir; Kovan token'lara dokunmaz.

> **Mevcut hesabı bağlama (2026-12-09).** Kullanıcının Kovan dışında kurduğu Claude hesapları da profil olabilir. Böyle bir hesap, ev dizinindeki bir yapılandırma dizinidir (`~/.claude` ya da `~/.claude-<ad>`) ve kullanıcı onu bir **kısa kodla** başlatır — dizinin noktasız adı (`~/.claude-is` → `claude-is`), tipik olarak `claude-is() { env -u ANTHROPIC_API_KEY … CLAUDE_CONFIG_DIR="$HOME/.claude-is" claude "$@"; }` biçiminde bir kabuk işlevi.
> - **Keşif:** `ClaudeAccountDiscovery` ev dizinindeki bu dizinleri listeler ve kısa kodu / yolu çözer. Kimlik için yalnızca CLI'nin durum dosyasındaki (`<dizin>/.claude.json`; varsayılan hesapta `~/.claude.json`) `oauthAccount.emailAddress` ve `organizationName` okunur. Kimlik bilgileri bu dosyalarda değildir ve aranmaz.
> - **Profil:** bağlanan profilin `configDirectory` alanı hesabın **kendi** dizinidir; Kovan o dizini taşımaz, içinde bir şey oluşturmaz ve profil silinirken dizini asla silmez (yalnızca Kovan'ın hook'ları kaldırılır). E-posta `planLabel` olarak gösterilir.
> - **Başlatma:** oturum kısa kodun yaptığını yapar: `CLAUDE_CONFIG_DIR=<dizin>` ve hesabı ya da uç noktayı değiştiren değişkenlerin kaldırılması (`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_CUSTOM_HEADERS`, `ANTHROPIC_BASE_URL`, `CLAUDE_CODE_USE_BEDROCK` / `_VERTEX` / `_FOUNDRY`, `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`). Kaldırma hem çocuk sürecin ortamında hem de — kabuk başlangıç dosyaları bunları yeniden dışa aktarabileceği için — komutun hemen önünde `env -u …` ile yapılır. Profilin kendisinin sağladığı değişken (API anahtarı, özel uç nokta) kaldırılmaz. Bu kural Kovan'ın oluşturduğu Claude profilleri için de geçerlidir.
> - **Varsayılan hesap:** `~/.claude` için `CLAUDE_CONFIG_DIR` ayarlanmaz (CLI o hesabın durumunu dizinin yanındaki `~/.claude.json`'da tutar); değişken kaldırılır.
> - **Hook'lar:** hesabın kendi `settings.json` dosyasına, her profilde olduğu gibi fark gösterilip onay alınarak, yedekle ve kullanıcının hook'ları ile status line'ı korunarak kurulur; komutlar Kovan dışında etkisizdir, yani kısa kodun normal terminaldeki kullanımı değişmez. "Hook olmadan kaydet" de mümkündür.

> **Dikkat:** Kullanıcının mevcut hook betikleri `~/.claude` yolunu sabit kodluyorsa profiller arasında karışabilir. Profil oluşturma sihirbazı mevcut `~/.claude/settings.json` içeriğini (hook'lar, izinler, MCP) **isteğe bağlı olarak kopyalar**, yolları `$CLAUDE_CONFIG_DIR`'e göre uyarlar ve farkı kullanıcıya gösterir.

**Hook kurulumu.** `<CLAUDE_CONFIG_DIR>/settings.json` içindeki `hooks` nesnesine Kovan'ın girişleri eklenir. Mevcut kullanıcı hook'ları korunur; Kovan girişleri komut yolundaki `kovan-hook` imzasıyla tanınır ve kaldırılabilir.

```json
{
  "hooks": {
    "SessionStart":      [{ "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude SessionStart" }] }],
    "UserPromptSubmit":  [{ "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude UserPromptSubmit" }] }],
    "PreToolUse":        [{ "matcher": "*", "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude PreToolUse" }] }],
    "PostToolUse":       [{ "matcher": "*", "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude PostToolUse" }] }],
    "PermissionRequest": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude PermissionRequest" }] }],
    "Notification":      [{ "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude Notification" }] }],
    "Stop":              [{ "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude Stop" }] }],
    "StopFailure":       [{ "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude StopFailure" }] }],
    "PostToolUseFailure":[{ "matcher": "*", "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude PostToolUseFailure" }] }],
    "SessionEnd":        [{ "hooks": [{ "type": "command", "command": "\"$KOVAN_HOOK\" claude SessionEnd" }] }]
  }
}
```

> **Uygulama (2026-12-08):** komut `"${KOVAN_HOOK:-true}" claude <Olay>` biçiminde yazılır; Kovan dışında değişken tanımsız olduğundan `true` çalışır (çıktı yok, çıkış 0). Status line köprüsü `if [ -x "${KOVAN_HOOK:-}" ]; then … --chain '<önceki>'; else <önceki>; fi` biçimindedir. Her hook'a 5 sn zaman aşımı verilir. Ayrıntı: [[integration-map#Hook Installation]].
>
> `$KOVAN_HOOK` yalnızca Kovan içinde tanımlıdır. Aynı profil Kovan dışında kullanılırsa komut boş genişler; bunun için `kovan-hook` yolu **mutlak yolla** da yazılabilir ve ikili, `KOVAN_SESSION_ID` yoksa hiçbir şey yapmadan `exit 0` ile çıkar (bkz. §11.2).

**Status line köprüsü.** Claude Code'un status line özelliği her güncellemede bir komuta stdin üzerinden JSON gönderir; bu JSON model kimliği/görünen adı, oturum kimliği, çalışma dizini, bağlam penceresi kullanım yüzdesi ve maliyet gibi alanlar içerir. Kovan bunu **zincirleme** kurar:

```
statusLine.command = "<kovan-hook> claude StatusLine --chain '<kullanıcının önceki komutu>'"
```

`kovan-hook` JSON'u sokete iletir, ardından kullanıcının önceki status line komutunu aynı stdin ile çalıştırıp çıktısını aynen basar. Böylece kullanıcının status line'ı bozulmaz; Kovan `contextUpdated` ve `modelChanged` olaylarını alır. Alanlar erken aşamada `null` olabilir; ayrıştırıcı tüm alanları opsiyonel kabul eder.

**Olay eşleme:**

| Claude Code olayı | Kovan olayı | Durum etkisi |
|---|---|---|
| `SessionStart` | `sessionStarted` (+ `session_id`) | `starting → idle` |
| `UserPromptSubmit` | `promptSubmitted` | `→ running` |
| `PreToolUse` | `toolWillRun` | `running` |
| `PostToolUse` | `toolDidRun` | `running` |
| `PermissionRequest` | `approvalRequested` | `→ awaitingApproval` |
| `Notification` (izin istemi) | `approvalRequested` (yedek) | `→ awaitingApproval` |
| `Notification` (girdi bekleme) | `awaitingInput` | `→ awaitingInput` |
| `Stop` | `turnCompleted` | `→ completed` (okunmadı) |
| `StopFailure` | `turnFailed` | `→ failed` |
| `SessionEnd` | `sessionEnded` | `→ exited` |
| StatusLine JSON | `contextUpdated`, `modelChanged` | — |
| Oturum kaydı (`transcript_path`, her hook yükünde) | `modelChanged`, `contextUpdated` | — (§14.4, 2026-12-09) |

**Model değiştirme:** Başlatırken `--model <id>`; çalışan oturumda `ModelSwitchStrategy.injectInput("/model <id>\r")`. Enjeksiyon yalnızca oturum `idle`/`completed`/`awaitingInput` durumundayken ve istem alanı boşken yapılır; aksi hâlde kullanıcıya "tur bitince uygula" seçeneği sunulur.

**Devam ettirme:** `agentSessionID` biliniyorsa geri yüklemede `claude --resume <id>` (aynı profil dizininde).

**Onay kararı:** `PermissionRequest` hook'u karar döndürebiliyorsa `ApprovalCapability.hookDecision` kullanılır (bkz. §11.4). Hook karar döndürmezse CLI kendi onay akışını gösterir; Kovan yalnızca kartı ve bildirimi gösterir. *Kesin JSON çıktı biçimi Faz 0 sözleşme testleriyle doğrulanacak.*

### 10.4 Codex CLI adaptörü

**Hesap izolasyonu.** Codex, kullanıcı düzeyi yapılandırmayı ve hook'ları `CODEX_HOME` dizininden okur (ayarlı değilse `~/.codex`). Her Codex profili için ayrı `CODEX_HOME`.

**Model / profil.** `codex --model <id>` veya `codex --config model='"<id>"'`; ayrıca `--profile <ad>` ile `$CODEX_HOME/<ad>.config.toml` katmanı yüklenir. Kovan model seçimini `--model` ile yapar; kullanıcının Codex profillerine dokunmaz.

**Hook kurulumu.** `$CODEX_HOME/hooks.json` dosyasına Kovan girişleri eklenir. Codex'in olay kümesi: `SessionStart`, `SubagentStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PreCompact`, `PostCompact`, `SubagentStop`, `Stop`, `SessionEnd`.

> **Hook güveni:** Codex, hook kaynakları için bir güven (trust) durumu tutar. Kovan'ın eklediği hook'lar ilk çalıştırmada kullanıcı onayı isteyebilir. Kurulum ekranı bunu açıkça belirtir; Kovan güven kontrolünü atlatan bayrakları **kullanmaz**.

**Ek sinyal:** `config.toml` içindeki `notify` ayarı (argv dizisi) tur sonu bildirimleri için yedek kanal olarak `kovan-hook codex Notify` şeklinde zincirlenebilir (kullanıcının mevcut `notify` değeri `--chain` ile korunur).

| Codex olayı | Kovan olayı |
|---|---|
| `SessionStart` | `sessionStarted` |
| `UserPromptSubmit` | `promptSubmitted` |
| `PreToolUse` / `PostToolUse` | `toolWillRun` / `toolDidRun` |
| `PermissionRequest` | `approvalRequested` |
| `PreCompact` | `compacting` |
| `Stop` | `turnCompleted` |
| `SessionEnd` | `sessionEnded` |

**Model değiştirme:** Çalışan oturumda Codex'in etkileşimli model komutu destekleniyorsa `injectInput`, aksi hâlde `restartWithResume` (Codex'in `resume` alt komutu ile). Faz 0'da doğrulanacak.

> **Belge doğrulaması (2026-12-09, resmî Codex belgeleri; "özet" işaretliler sayfanın özetlenen kısmından).**
> - Hook dosyası `$CODEX_HOME/hooks.json`; yapı Claude Code'unkiyle aynı biçimde (`hooks` → olay → `matcher` + `hooks[]`, `type: "command"`), `timeout` **saniye** cinsinden (varsayılan 600; `SessionEnd` için en fazla 3) (özet).
> - Olay kümesine `PreModelRequest`, `PostModelRequest`, `Interrupt` eklenmiş (özet). stdin alanları Claude Code ile aynı adları kullanır (`session_id`, `model`, `tool_name`, `tool_input`, `prompt`, `source`); `SessionEnd.reason` hep `other`, `PreCompact` alanı `trigger` (özet).
> - **Güven:** "Non-managed hooks must be reviewed and trusted before they run." Güven hook'un özetine bağlıdır, `/hooks` ile verilir. `--dangerously-bypass-hook-trust` bayrağı vardır; Kovan kullanmaz.
> - `PermissionRequest` kararı: `hookSpecificOutput.decision.behavior` = `allow` \| `deny`; karar yoksa Codex'in kendi onay akışı çalışır (özet).
> - **Q2:** çalışan oturumda `/model [model]` komutu belgeli → strateji `injectInput`; devam ettirme `codex resume <oturum kimliği>`.
> - `notify` JSON'u **argüman** olarak geçirir (stdin değil) ve yalnızca `agent-turn-complete` içindir → `kovan-hook` ile zincirlenmez; `config.toml`'a dokunulmaz.
> - JSON alan bir status line komutu yoktur → Codex için bağlam / kullanım olayı üretilmez. **Güncelleme (2026-12-09):** model ve bağlam oturum kaydından (`transcript_path`) okunur — §14.4.
>
> **Model listesi (2026-12-11):** `codex debug models` CLI'nin model kataloğunu JSON olarak yazar (`models[]`: `slug`, `display_name`, `visibility`, `priority`); Kovan `visibility == "list"` olanları `priority` sırasıyla asistanın model menüsünde gösterir (codex-cli 0.175.0 ile lead'in hesabında doğrulandı). Tur olaylarından ilerleme: `item.started` / `item.completed` — `reasoning` düşünüyor, `command_execution` komut, `agent_message` yanıt.
>
> **Yan asistan kipi (2026-12-11, [[0015-side-assistant-headless-cli#Güncelleme (2026-12-11) — bağımsız asistan]]):** `codex exec --json --sandbox read-only --skip-git-repo-check [--model <id>] -` (ilk tur), `codex exec --json --sandbox read-only --skip-git-repo-check [--model <id>] resume <thread_id> -` (sonrakiler); mesaj standart girdiden (`-`). Yanıt JSON Lines olaylarından okunur: `thread.started.thread_id` konuşma kimliği, son `item.completed` (`item.type == "agent_message"`) metni yanıt; `turn.failed.error.message` ya da `error.message` hata. Bayraklar codex-cli 0.175.0'ın yardım metniyle doğrulandı; olay biçimi belgeden, gerçek CLI ile doğrulanacak.
>
> **Uygulama (2026-12-09):** `CodexAdapter` bu belgelere göre yazıldı. Kurulan olaylar: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `PreCompact`, `Stop`, `SessionEnd` (alt ajan ve `PostCompact` olayları kurulmuyor); araç olaylarında eşleyici `".*"`; `notify` zincirlenmiyor. Ayrıntı: [[integration-map#Adapters]].

### 10.5 Gemini CLI adaptörü

**Yapılandırma.** Gemini CLI hook'ları `settings.json` içinde tanımlanır; katmanlar proje (`.gemini/settings.json`), kullanıcı (`~/.gemini/settings.json`), sistem ve eklentilerdir. Her hook tanımı bir `name` alanı taşır.

**Hesap izolasyonu.** API anahtarlı profillerde `GEMINI_API_KEY` (ve varsayılan model için `GEMINI_MODEL`) yalnızca çocuk sürece enjekte edilir. Google hesabıyla (OAuth) giriş yapan birden çok profili tamamen ayırmak için kullanıcı dizinini yönlendiren resmi bir değişken **doğrulanmalıdır** (açık soru Q3). Doğrulanana kadar: OAuth profili tekil, API anahtarlı profiller çoğul.

**Hook kurulumu.** Kovan hook'ları kullanıcı düzeyindeki `~/.gemini/settings.json` dosyasına bir kez kurulur (profiller arasında paylaşılır; oturum ayrımı `KOVAN_SESSION_ID` ile yapılır).

| Gemini CLI olayı | Kovan olayı |
|---|---|
| `SessionStart` | `sessionStarted` |
| `BeforeAgent` | `promptSubmitted` → `running` |
| `BeforeTool` / `AfterTool` | `toolWillRun` / `toolDidRun` |
| `AfterAgent` | `turnCompleted` |
| `Notification` | tür alanına göre `approvalRequested` / `awaitingInput` / `notification` |
| `PreCompress` | `compacting` |
| `SessionEnd` | `sessionEnded` |

**Model:** başlatırken `-m/--model <id>` veya `GEMINI_MODEL`.

> [!warning] Belge doğrulaması (2026-12-09)
> Resmî Gemini CLI belgelerinin başında "Gemini CLI was replaced by Antigravity CLI on June 18th, 2026" notu var. Bu adaptör yazılmadan önce hedef CLI'nin (Gemini CLI mi, Antigravity CLI mi) **lead tarafından** kararlaştırılması gerekir; adaptör bu yüzden bekletiliyor. **Lead kararı (2026-12-09):** Gemini / Antigravity entegrasyonu sonraki fazlara ertelendi; önce Claude Code ve Codex CLI gerçek CLI ile doğrulanır ([[ROADMAP#^f2-agt-02]]).
> Belgelerden (Gemini CLI için) not edilenler: hook `timeout` değeri **milisaniye** (varsayılan 60000); `hooksConfig.enabled` hook sistemini açıp kapatır; hook stdout'u yalnızca JSON olmalıdır (`kovan-hook` karar dışında bir şey yazmadığı için uyumlu); hook'lar arındırılmış bir ortamla çalıştırılır (`GEMINI_SESSION_ID`, `GEMINI_CWD`, `GEMINI_PROJECT_DIR`) — `KOVAN_*` değişkenlerinin hook'a ulaşıp ulaşmadığı gerçek CLI ile doğrulanmalıdır, ulaşmıyorsa bu tasarım (oturum ayrımı `KOVAN_SESSION_ID` ile) çalışmaz.
> **Q3:** `GEMINI_CLI_HOME` kullanıcı düzeyi yapılandırma ve depolamanın kökünü değiştirir (içinde `.gemini` oluşturulur) — profil başına ayırmanın belgeli yolu. **Q4:** `Notification` için belgelenen tek tür `ToolPermission`; girdi bekleme için ayrı bir tür belgelenmemiş.

### 10.6 Generic adaptör

Hook desteği olmayan veya tanınmayan ajanlar için:

- Durum: PTY'de çıktı akışı varsa `running`, 2 sn sessizlik + imleç istem satırındaysa `idle` (sezgisel).
- OSC 9 / 777 bildirimleri → `notification`; OSC 9;4 → ilerleme.
- Model/hesap: kullanıcı başlatıcıda elle seçer; Kovan yalnızca etiket olarak gösterir.

### 10.7 Uyumluluk matrisi ve sürüm yönetimi

Ajan CLI'ları hızlı değişir. Her adaptör:

- Desteklenen **minimum CLI sürümünü** bildirir (`--version` çıktısı ile kontrol).
- **Sözleşme testleri** (bkz. §21.3) gerçek CLI sürümlerinden kaydedilmiş hook JSON örnekleriyle çalışır.
- Bilinmeyen alanları yok sayar, eksik alanlarda çökmez (tüm alanlar opsiyonel).
- Ayarlar ekranında "Entegrasyon sağlığı" gösterir: hook'lar kurulu mu, son olay ne zaman geldi, CLI sürümü.

---

## 11. Olay köprüsü: `kovan-hook` ve IPC

### 11.1 Tasarım ilkeleri

1. **Ajanı asla yavaşlatma:** Varsayılan toplam süre bütçesi 50 ms; soket bağlantısı 20 ms içinde kurulamazsa olay düşürülür ve `exit 0`.
2. **Ajanı asla bozma:** Bilgilendirme olaylarında stdout'a hiçbir şey yazılmaz (karar olayları hariç); çıkış kodu her zaman 0.
3. **Durumsuz:** Her çağrı bağımsız; yapılandırma yalnızca ortam değişkenlerinden.
4. **Küçük ve hızlı:** Swift ile yazılmış, Foundation'a minimum bağımlı, statik bağlı tek ikili (`Kovan.app/Contents/Helpers/kovan-hook`). Hedef başlatma süresi < 5 ms.
   - **Uygulama (2026-12-08):** Apple platformlarında Swift çalışma zamanı statik bağlanamaz (`-static-stdlib` desteklenmiyor); ikili yalnızca işletim sisteminin `libSystem`, `libswiftCore` ve `libswiftDarwin` kitaplıklarına bağlıdır, Foundation hiç yüklenmez. Ölçülen süre süreç başlatma dahil p50 ≈ 3,3–3,7 ms ([[integration-map#Helper Binaries]]).

### 11.2 Çağrı biçimi

```
kovan-hook <agent> <event> [--chain '<komut>'] [--decision-timeout <ms>]
```

Akış:

1. `KOVAN_SESSION_ID`, `KOVAN_TOKEN`, `KOVAN_SOCKET` yoksa → (varsa `--chain` komutunu çalıştır) → `exit 0`.
2. stdin'i oku (en fazla 1 MiB; fazlası kesilir).
3. Zarfı oluştur ve sokete tek satır JSON yaz.
4. Olay **karar gerektiren** türdense (`PermissionRequest`) ve kullanıcı ayarlarda "Onayları Kovan'dan ver" açtıysa: yanıt satırını `--decision-timeout` (varsayılan 0 = bekleme yok) kadar bekle; gelen kararı CLI'ın beklediği biçimde stdout'a yaz.
5. `--chain` varsa komutu aynı stdin ile çalıştır, stdout'unu aynen aktar.

### 11.3 Mesaj şeması (JSON Lines, sürüm 1)

**İstek (kovan-hook → Kovan):**

```json
{
  "v": 1,
  "type": "hook_event",
  "session": "7E0C…-UUID",
  "token": "base64url-128bit",
  "agent": "claude",
  "event": "PreToolUse",
  "pid": 48211,
  "ppid": 48190,
  "ts": 1765196400.123,
  "wantsDecision": false,
  "payload": { "...": "CLI'ın stdin JSON'u, olduğu gibi" }
}
```

**Yanıt (yalnızca `wantsDecision: true` ise):**

```json
{ "v": 1, "type": "decision", "decision": "allow", "scope": "once", "reason": "Kovan: kullanıcı onayladı" }
```

`decision`: `allow | deny | ask` (`ask` = CLI'ın kendi istemine bırak). `scope`: `once | session`.

**Eklenen alan (2026-12-08):** yanıtta isteğe bağlı `stdout` — CLI'ın hook protokolünün beklediği çıktının tam metni. Adaptör üretir, `kovan-hook` aynen basar; böylece yardımcı ikili hiçbir CLI biçimini bilmez.

**Bağlantı kuralı:** bağlantı başına tek istek. Karar istemeyen satırdan sonra sunucu bağlantıyı kapatır ve hook süre bütçesi içinde bu kapanışı bekler; aksi hâlde hook çıktığı için `LOCAL_PEERPID` okunamaz.

### 11.4 Sunucu (EventBridge)

```swift
actor EventBridge {
    init(socketURL: URL, sessions: SessionRegistry, adapters: AdapterRegistry)
    func start() throws          // socket(AF_UNIX), bind, chmod 0600, listen
    func stop()
    // Her bağlantı: satırı oku → doğrula → adapter.normalize → SessionStore'a gönder
}
```

- **Doğrulama:** `session` kayıtlı olmalı ve `token` sabit zamanlı karşılaştırma ile eşleşmeli. Ek olarak `getsockopt(LOCAL_PEERPID)` ile karşı uç PID'si alınır ve PID'nin ilgili PTY'nin süreç ağacında olduğu doğrulanır (ProcessInspector).
- **Geri basınç:** Oturum başına sınırlı kuyruk (256 olay); taşmada en eski `toolDidRun` olayları birleştirilir.
- **Karar bekleme:** `approvalRequested` geldiğinde `ApprovalRequest` UI'a yayınlanır; kullanıcı kartta karar verirse aynı bağlantıya `decision` yazılır. Zaman aşımında `ask` döner (CLI kendi istemini gösterir).

---

## 12. Oturum durum makinesi

### 12.1 Durumlar ve geçişler

```mermaid
stateDiagram-v2
  [*] --> starting
  starting --> idle: sessionStarted / kabuk istemi (OSC 133 A)
  idle --> running: promptSubmitted / komut (OSC 133 C)
  running --> running: toolWillRun / toolDidRun
  running --> awaitingApproval: approvalRequested
  awaitingApproval --> running: karar verildi / toolDidRun
  running --> awaitingInput: awaitingInput
  awaitingInput --> running: promptSubmitted
  running --> completed: turnCompleted / komut bitti (OSC 133 D, çıkış 0)
  running --> failed: turnFailed / OSC 133 D (çıkış ≠ 0)
  completed --> running: promptSubmitted
  failed --> running: promptSubmitted
  completed --> idle: kullanıcı sekmeyi görüntüledi (okundu)
  idle --> exited: süreç çıktı
  running --> exited: süreç çıktı
  exited --> [*]
```

Diyagram ana yolu gösterir; tablo tamdır ([[0013-shared-types-and-reducer-input]]): süreç **her** durumdan `exited`'a geçer; `sessionEnded` oturumu `idle`'a götürür (ajan kabuğun içinde başlatılmış olabilir); `promptSubmitted`, `turnCompleted`, `turnFailed` ve `approvalRequested` her canlı durumdan hedef durumlarına götürür; `exited` son durumdur.

### 12.2 Kurallar

- **Saf fonksiyon:** `SessionStateMachine.reduce(_ state: SessionState, _ input: SessionInput, _ context: ReduceContext) -> (SessionState, [SideEffect])`. `SessionInput` hook olayını, terminal sinyalini, sezgisel çıkarımı, onay kararını, görüntülemeyi ve süreç çıkışını ayırır; zaman ve görünürlük `ReduceContext` ile verilir ([[0013-shared-types-and-reducer-input]]). Yan etkiler: bildirim, Dock rozeti, ses, `unread_done` işareti.
- **Öncelik:** Hook olayları OSC sinyallerinden, OSC sinyalleri sezgisel çıkarımlardan önceliklidir. Bir oturumda son 30 sn içinde hook olayı geldiyse sezgisel geçişler devre dışıdır.
  - **Güncelleme (2026-12-09):** öncelik penceresini yalnızca durum taşıyabilen hook olayları açar. Bilgi olayları — `contextUpdated`, `modelChanged`, `accountUsageUpdated` (Claude Code'da status line'ın verisi) — `lastHookEventAt`'i yenilemez: status line birkaç saniyede bir geldiği için pencereyi hiç kapatmıyor, hook'ları çalışmayan bir oturumda sezgiyi tamamen susturuyordu. — [[2026-12-09-fix-session-state-agent-status-badge]]
- **Çıktı etkinliğinden sezgi (ajan sekmeleri, 2026-12-09).** Hook'lar gelmeyebilir: Claude Code klasör güvenilir değilken ya da kurum / kullanıcı ayarı (`allowManagedHooksOnly`, `disableAllHooks`) izin vermediğinde hook'ları atlar; Codex hook'ları yalnızca `/hooks` ile güvenildikten sonra çalıştırır. Kovan bu denetimleri aşmaz (ADR-005). Ajan sekmesinde durum PTY'nin çıktı / girdi zamanlarından da çıkarılır (`AgentActivityInference`, CLI'dan bağımsız; içerik okunmaz, yalnızca zaman damgası):
  - Zaman 0,5 sn'lik dilimlere bölünür; kullanıcı girdisinin geldiği dilim ve ardından gelen 0,25 sn içindeki çıktı yankı sayılır.
  - Son 3 dilimin (1,5 sn) hepsinde yankı olmayan çıktı varsa → `.inferred(.promptSubmitted)` → `running` (ajanların "çalışıyor" göstergesi terminale sürekli yazar).
  - `running` iken 3 sn hiç çıktı yoksa → `.inferred(.turnCompleted)` → `completed`.
  - `starting` iken ilk çıktıdan sonra 3 sn çıktı yoksa → `.inferred(.sessionStarted)` → `idle`.
  - Sezgi yarım saniyede bir, yalnızca ajan sekmelerinde ve süreç yaşarken değerlendirilir; geçişler reducer'ın öncelik kurallarından geçer (son 30 sn'de durum taşıyan hook olayı geldiyse uygulanmaz). Onay ve girdi bekleme sessizlikten ayırt edilemez; bunlar hook ister.
- **Okunmadı:** `completed` durumu, oturum görünür değilken oluşursa `hasUnreadCompletion = true`; oturum görüntülenince temizlenir ve durum `idle`'a döner.
- **Toplama:** Grup başlığındaki göstergeler = grubun oturumlarında `running` var mı (yeşil nabız), `awaitingApproval/awaitingInput` var mı (bal sarısı nokta). Durum çubuğu = global sayımlar.

### 12.3 Bildirim politikası

| Geçiş | Oturum görünür | Oturum görünmez | Uygulama arka planda |
|---|---|---|---|
| → `awaitingApproval` | Kart | Sidebar rozeti + ses (ops.) | macOS bildirimi + Dock rozeti |
| → `awaitingInput` | — | Sidebar rozeti | macOS bildirimi |
| → `completed` | — | "okunmadı" noktası | macOS bildirimi (ayarlanabilir, ≥ 30 sn süren turlar için) |
| → `failed` | Satır içi | Kırmızı-mercan nokta | macOS bildirimi |

Bildirimler `UNUserNotificationCenter` ile; tıklanınca ilgili oturuma odaklanır (`userInfo.sessionID`).

---

## 13. Amaç sınıflandırıcı ve sekme ikonu

### 13.1 Sınıflar ve ikonlar

| Amaç | Etiket | İkon (SF Symbols önerisi / özel) | Renk token'ı |
|---|---|---|---|
| `code` | Kod | `chevron.left.forwardslash.chevron.right` | `purpose.code` #8AB4F8 |
| `review` | İnceleme | `eye` | `purpose.review` #C7A6F5 |
| `test` | Test | `flask` | `purpose.test` #7DD3A8 |
| `debug` | Debug | `ladybug` | `purpose.debug` #F28B82 |
| `docs` | Doküman | `book.closed` | `purpose.docs` #E8D48A |
| `deploy` | Deploy | `square.and.arrow.up` | `purpose.deploy` #6FD0E0 |
| `refactor` | Refactor | `arrow.left.arrow.right` | `purpose.refactor` #F5B97A |
| `research` | Araştırma | `magnifyingglass` | `purpose.research` #B8C0CC |
| `shell` | Kabuk | `terminal` | `purpose.shell` #A8A6A0 |

> Tasarımdaki çizgi ikonlar SVG path'leri olarak `Assets.xcassets` içinde **şablon (template) görüntü** şeklinde tutulur; renk koddan verilir. SF Symbols eşdeğerleri yedektir.

### 13.2 Sinyaller ve ağırlıklar

Sınıflandırıcı **kural tabanlı, yerel ve deterministiktir** (ağ çağrısı yok). Her olay bir puan vektörü üretir:

| Sinyal | Örnek | Katkı |
|---|---|---|
| İlk istek anahtar kelimeleri (TR + EN) | "test yaz", "write tests" → test; "incele", "review", "PR" → review; "çöküyor", "crash", "stack trace", "hata" → debug; "taşı", "çıkar", "yeniden adlandır", "refactor" → refactor; "deploy", "staging'e çıkar", "rollout" → deploy; "runbook", "README", "doküman" → docs; "nasıl çalışıyor", "bul", "araştır" → research | +3.0 |
| Araç çağrısı: dosya yazma/düzenleme | `Edit`, `Write`, `apply_patch`, `write_file`, `replace` | code +1.0 |
| Bash komutu deseni | `vitest|jest|pytest|go test|cargo test|xcodebuild test` → test; `gh pr (diff|view|review)|git diff` → review; `kubectl|helm|terraform apply|deploy` → deploy | +2.0 |
| Yazılan dosya uzantısı | `.md`, `.mdx`, `docs/` → docs; `*_test.*`, `tests/` → test | +1.5 |
| Yalnızca okuma araçları (ilk 5 araçta yazma yok) | `Read`, `Grep`, `Glob`, `read_file`, `search` | research +1.0 |
| Git dalı öneki | `fix/` → debug; `test/` → test; `docs/` → docs; `refactor/` → refactor; `feat/` → code | +1.0 |
| Ajan yok (düz kabuk) | `agent == .none` | shell = kesin |

Kelime eşleşmesi küçük harfe çevrilmiş, Türkçe karakterler normalize edilmiş (`ı→i`, `ş→s` vb. eşleşme için ikili tablo) metin üzerinde yapılır. İstek metni **yalnızca bellekte** işlenir, saklanmaz.

### 13.3 Karar algoritması (histerezisli)

```swift
struct PurposeClassifier {
    var scores: [Purpose: Double] = [:]
    var current: Purpose = .code
    var source: PurposeSource = .automatic
    var eventsSinceChange = 0

    let decay = 0.85          // her yeni istekte eski puanlar sönümlenir
    let margin = 1.5          // değişim için gereken fark
    let minEvents = 2         // değişimden önce en az olay

    mutating func ingest(_ contribution: [Purpose: Double], isNewPrompt: Bool) -> Purpose? {
        guard source == .automatic else { return nil }
        if isNewPrompt { scores = scores.mapValues { $0 * decay } }
        for (p, w) in contribution { scores[p, default: 0] += w }
        eventsSinceChange += 1

        guard let (best, bestScore) = scores.max(by: { $0.value < $1.value }) else { return nil }
        let currentScore = scores[current, default: 0]
        if best != current, bestScore - currentScore >= margin, eventsSinceChange >= minEvents {
            current = best
            eventsSinceChange = 0
            return best            // UI'a ikon değişimi
        }
        return nil
    }
}
```

- **Elle seçim:** Inspector'daki amaç ızgarası veya `kovan purpose <ad>` komutu `source = .manual` yapar; otomatik değişim durur. "Otomatik"e dönüş düğmesi puanları korur ve yeniden değerlendirir.
- **İlk ikon:** Oturum açılışında ajan varsa `code`, yoksa `shell`. İlk istekten sonra sınıflandırma ≤ 2 sn içinde güncellenir. Bunun için oturumun **ilk** otomatik kararı `minEvents` koşulundan muaftır (başlangıç amacı bir karar değil varsayılandır; `margin` yine aranır); sonraki her değişim `minEvents` bekler.
- **Olay sayımı:** yalnızca istekler ve araç çağrıları olay sayılır; başlatma komutu ve dal öneki puan ekler ama sayaca yazılmaz. Düz kabuk kesin olarak `shell`'dir ve yeniden sınıflandırılmaz.
- **Animasyon:** İkon değişimi 180 ms çapraz geçiş; sidebar, sekme şeridi ve başlıkta eşzamanlı.

---

## 14. Hesap ve model yönetimi

### 14.1 Hesap profili yaşam döngüsü

1. **Oluştur:** Ad, rozet harfi, renk, sağlayıcı, ajan türü.
2. **Kimlik:**
   - Mevcut hesap (Claude Code): ev dizinindeki bir hesap listeden seçilir ya da kısa koduyla bulunur ve bağlanır; dizin kullanıcınındır (bkz. §10.3 "Mevcut hesabı bağlama").
   - OAuth tabanlı CLI'lar (Claude Code, Codex ile ChatGPT girişi): Kovan profil dizinini oluşturur ve CLI'ı bu dizinle bir "giriş oturumu" sekmesinde başlatır; giriş CLI'ın kendi akışıyla yapılır.
   - API anahtarı: Kullanıcı anahtarı girer → Keychain'e yazılır → profilde yalnızca referans.
3. **Hook kurulumu:** Adaptörün `installHooks` çağrısı; değişiklik farkı gösterilir, onay alınır.
4. **Doğrulama:** "Bağlantıyı test et" — CLI'ı `--version` ve (destekleniyorsa) kimlik durumunu yazdıran bir komutla çalıştırır.
5. **Sil:** Hook'ları kaldır, Keychain girdisini sil; profil dizinini silme **isteğe bağlı** ve açık onaylı. Bağlanan (mevcut) hesabın dizini hiçbir koşulda silinmez.

> **Uygulama notu (2026-12-09).** Hook adımında kullanıcı kurulumu onaylamadan da profili kaydedebilir ("Hook olmadan kaydet"); bu durumda CLI yapılandırmasına dokunulmaz ve oturum durumu güncellenmez. Tasarıma eklenen bir seçenektir, kaldırılması lead kararıdır — [[2026-12-09-feat-f1-ui-09-profil-ekrani-ve-baslatici]].

### 14.2 Model kataloğu

- Paketle gelen `models.json` + kullanıcı geçersiz kılmaları (`~/.config/kovan/models.toml`).
- Katalog yalnızca **görüntüleme ve seçim** içindir; doğruluk kaynağı CLI'dır. CLI'dan gelen `modelChanged` olayı her zaman kazanır.

```json
{
  "version": 1,
  "providers": {
    "anthropic": [
      { "id": "claude-opus-5-5",   "display": "Claude Opus 5.5",   "short": "Opus 5.5",   "contextWindow": 200000 },
      { "id": "claude-sonnet-5-5", "display": "Claude Sonnet 5.5", "short": "Sonnet 5.5", "contextWindow": 200000 },
      { "id": "claude-haiku-5-5",  "display": "Claude Haiku 5.5",  "short": "Haiku 5.5",  "contextWindow": 200000 }
    ],
    "openai": [
      { "id": "gpt-5", "display": "GPT-5", "short": "GPT-5" }
    ],
    "google": [
      { "id": "gemini-2.5-pro", "display": "Gemini 2.5 Pro", "short": "Gemini 2.5 Pro" }
    ]
  }
}
```

> Model kimlikleri ve bağlam boyutları örnektir; yayın öncesinde sağlayıcı belgeleriyle güncellenir. Katalog uzaktan güncellenmez (gizlilik); uygulama güncellemeleriyle gelir.

### 14.3 Değiştirme semantiği

| İşlem | Davranış |
|---|---|
| **Model değiştir (⌘⇧M)** | Adaptörün `modelSwitchStrategy`'sine göre: (a) canlı enjeksiyon, (b) aynı oturumu `resume` ile yeniden başlatma, (c) yeni sekme. Palet, uygulanacak stratejiyi satırda açıkça yazar. |
| **Hesap değiştir (⌘⇧A)** | Hesap ortam değişkenine bağlı olduğundan **her zaman yeni süreç** gerekir. Ajan oturum geçmişi hesabın kendi dizininde tutulduğu için devam ettirme genelde mümkün değildir. Varsayılan: aynı dizinde, yeni hesapla **yeni sekme** açılır; eski sekme korunur. |
| **⌥⏎ (palette)** | Seçimi mevcut sekmeye değil, yeni sekmeye uygular. |

### 14.4 Kullanım göstergeleri

Inspector'daki "Hesap kullanımı" ve "Bağlam penceresi" yalnızca **CLI'ın sağladığı verilerden** beslenir:

- Bağlam: Claude Code status line JSON'undaki `context_window` alanları; diğer ajanlarda hook yükünde varsa.
- Maliyet: status line'daki toplam maliyet (API faturalandırmalı oturumlarda anlamlı).
- **Güncelleme (2026-12-08):** Claude Code status line yükü `rate_limits` (beş saatlik, yedi günlük, harcama limiti) alanlarını yapılandırılmış olarak veriyor; adaptör bunları `accountUsageUpdated(AccountUsage)` olayına çevirir ([[integration-map#Event Mapping]]).
- **Güncelleme (2026-12-09) — oturum kaydı.** Gerçek CLI'larla (Claude Code 2.1.340, codex-cli 0.175.0) model ve bağlam sağ panele ulaşmadı: Claude'da yalnızca status line'a bağlıydı, Codex'te kaynak yoktu. İki CLI da her hook yükünde CLI'ın kendi oturum kaydının yolunu (`transcript_path`, JSON Lines) verir; Kovan model ve bağlamı bu kayıttan da okur:
  - **Okuma:** `TranscriptUsageReader` (aktör) oturum başına dosyayı kaldığı yerden okur (ilk okumada son 512 KB, yarım satır bir sonraki okumaya kalır, çağrı başına en fazla 4 MB). Satırlar önce metin olarak süzülür; yalnızca eşleşenler JSON olarak ayrıştırılır ve yalnızca model kimliği ile sayılar alınır. Kayıttaki istem, araç girdisi ve yanıt metni saklanmaz, günlüğe yazılmaz, olaya konmaz. Yol mutlak, `.jsonl` uzantılı, normal bir dosya olmalıdır.
  - **Claude Code:** `"type":"assistant"` satırları (`isSidechain: true` alt ajan satırları ve `<synthetic>` model atlanır): model = `message.model`; kullanılan bağlam = `usage.input_tokens + cache_creation_input_tokens + cache_read_input_tokens` (son asistan mesajı); pencere = katalogdaki `contextWindow`, yoksa 200 000; kullanılan 200 000'i aşarsa 1 000 000 (1M bağlam kipi).
  - **Codex CLI:** `turn_context` satırı → `payload.model`; `event_msg` / `token_count` satırı → kullanılan = `info.last_token_usage.total_tokens`, pencere = `info.model_context_window`.
  - Status line yolu yerinde kalır (Claude'da maliyet ve hesap kullanımı yalnızca ondan gelir); iki kaynak aynı olayları üretir, son gelen geçerlidir.
- **Branch (2026-12-09).** `SessionMeta.gitBranch` CLI'dan gelmez: Kovan oturum dizininden yukarı doğru `.git`'i bulur ve `HEAD`'i okur (`ref: refs/heads/<ad>` → ad; ayrık HEAD → kısa hash; worktree'de `.git` dosyasının `gitdir:` yolu izlenir). `git` süreci çalıştırılmaz. Dizin değişince (OSC 7), sekme gösterilince ve ajanın oturum başı, araç sonu, tur sonu olaylarında yenilenir; amaç sınıflandırıcısına da girer (§13.2). — [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]]
- Plan limitleri (ör. "5 saatlik pencere"): CLI'lar bunu yapılandırılmış biçimde sunmadıkça **gösterilmez**; tasarımdaki çubuk, veri yoksa "Veri yok" durumuna düşer. Kovan, sağlayıcı web panellerini kazımaz.

---

## 15. Kullanıcı arayüzü mimarisi

### 15.1 Pencere yapısı (tasarımla eşleme)

| Bölge | Boyut (varsayılan) | Uygulama |
|---|---|---|
| Başlık çubuğu | 48 pt | `NSWindow` `titlebarAppearsTransparent`, `fullSizeContentView`; SwiftUI `TitlebarAccessory`: trafik ışıklarının yanında sidebar düğmesi, uygulama adı + çalışma alanı, ortada ⌘K arama düğmesi, sağda böl (iki sekmeyi yan yana gösterir, 2026-12-11), "Yeni ajan" ve sağ panel düğmesi (2026-12-11, [[ROADMAP#^f3-ui-11]]; panel açıkken düğme seçili) |
| Sidebar | 288 pt (220–420 ayarlanabilir), ⌘0 ya da başlık çubuğu düğmesiyle gizlenir | `NSSplitViewItem(sidebarWithViewController:)`; içerik SwiftUI; görünürlüğü pencere tercihlerinde (`window.json`) |
| Sekme şeridi | 40 pt | SwiftUI `ScrollView(.horizontal)` + sürükle-bırak |
| Bölme başlığı | 64 pt | SwiftUI; model ve hesap açılır düğmeleri |
| Terminal yüzeyi | esnek | AppKit `TerminalSurfaceView` (Metal katmanı) |
| Hızlı giriş (composer) | 96 pt, gizlenebilir | SwiftUI `TextEditor` + gönder |
| Inspector | 300 pt, ⌥⌘I ya da başlık çubuğu düğmesiyle aç/kapa (görünürlüğü çalışma alanı kaydında) | `NSSplitViewItem(inspectorWithViewController:)`; iki sekme (2026-12-10): "Oturum" (oturum, bağlam, yan asistan — 2026-12-11'den beri oturumdan bağımsız, kendi hesabı ve modeliyle) ve "Gezgin" (çalışma dizininin ağacı; ssh'ta onayla uzak dizin) — [[0016-remote-explorer-over-ssh]] |
| Durum çubuğu | 28 pt | SwiftUI |

### 15.2 Sidebar uygulaması

- **Veri:** `SidebarViewModel` — `WorkspaceStore` ve `SessionStore`'dan türetilmiş, süzme (hesap çipi) uygulanmış `[GroupNode]`.
- **Görünüm:** Performans ve sürükle-bırak için **`NSOutlineView`** (SwiftUI `NSViewRepresentable` ile), satır hücreleri `NSHostingView` içinde SwiftUI. 50+ oturumda SwiftUI `List` + `OutlineGroup`'tan daha öngörülebilir kaydırma ve yeniden sıralama sağlar.
- **Satır içeriği:** 30 pt amaç ikonu karosu, başlık (13 pt, tek satır, kesme), ikinci satır: 14 pt hesap rozeti + model kısa adı, sağda 7 pt durum noktası ve `⌘n` kısayolu.
- **Grup başlığı:** açma oku, klasör ikonu, ad, onay-bekliyor noktası, çalışıyor nabzı, görünen oturum sayısı.
- **Etkileşimler:** tek tık = odak; çift tık = yeniden adlandır; sürükle = sırala / grup değiştir; sağ tık menüsü (yeniden adlandır, amaç, hesapla yeniden başlat, kapat); `⌫` = kapat (onaylı).
- **Erişilebilirlik:** Her satır `NSAccessibility` etiketiyle: "Checkout refactor, Şirket hesabı, Claude Opus 5.5, çalışıyor".

### 15.3 Terminal yüzeyi

> [!note] ADR-0012
> MVP'de çizim, glif atlası, kirli satır izleme ve `NSTextInputClient` motorun verdiği yüzeydedir ([[0012-engine-provides-surface]]). `TerminalSurfaceView` bu yüzeyi barındıran ince bir kapsayıcıdır; aşağıdaki maddeler yüzeyin karşılaması gereken davranışı tanımlar. Uygulama kısayolları yüzeye ulaşmadan önce `KeymapService` tarafından ayrılır.

- `TerminalSurfaceView: NSView, NSTextInputClient` — IME (Türkçe Q/F klavye, ölü tuşlar, Option kombinasyonları), `keyDown` → `KeymapService` → motor.
- **Option tuşu (2026-12-09):** Option klavye düzenine bırakılır; düzenin ürettiği karakter yazılır (Türkçe Q: ⌥4 → `$`, ⌥Q → `@`). Yazı üretmeyen tuşlarda (oklar, Home / End, Page Up / Down, Delete, Backspace, Enter, Tab, Esc, F tuşları, sayısal tuş takımı) Option Meta kalır: ⌥← / ⌥→ kelime atlar, ⌥⌫ kelime siler, ⌥⏎ ajan CLI'sinde yeni satır açar. Option+harfin `ESC`+harf olarak gitmesi (her tuşta Meta) varsayılan değildir. — [[2026-12-09-fix-terminal-option-key-scrollbar]]
- **Kaydırma çubuğu (2026-12-09):** yüzeyin sağında sürekli görünen standart (legacy) `NSScroller`: tutup sürükleyerek scrollback'te gezilir, boşluğa tıklamak sayfa atlar. Terminal sütunları çubuğun genişliği kadar daralır. Alternatif ekranda scrollback olmadığından çubuk pasiftir. Sistemin "kaydırma çubuklarını göster" tercihi izlenmez (overlay biçiminde çubuk tutulamaz).
- `CAMetalLayer` arka uç; `NSView.displayLink(target:selector:)` (macOS 14+) ile ekranın yenileme hızına (ProMotion 120 Hz) senkron çizim.
- Yalnızca **kirli satırlar** yeniden yüklenir; glif atlası (`MTLTexture`), hücre başına örnekli (instanced) çizim.
- `isVisible == false` iken çizim durur; emülasyon (feed) devam eder.

### 15.4 Bölme (split) modeli

```swift
indirect enum PaneNode: Codable {
    case leaf(SessionID)
    case split(axis: Axis, ratio: Double, first: PaneNode, second: PaneNode)
}
```

Sekme şeridi "aktif grubun" oturumlarını gösterir; bir sekme tek bir oturum ya da bir bölme ağacı olabilir (v1: bölmeler tek sekme içinde). Bir sekme ayrıca bir dosya düzenleyici olabilir ([[#15.9 Dosya düzenleyici sekmesi]]); düzenleyiciler bellekte, oturum değildir.

> [!note] Uygulama (2026-12-11, [[ROADMAP#^f3-ui-12]]) — iki sekmelik bölme
> Bölme ağacından önce, grubun **iki sekmesini** aynı anda gösteren tek düzeyli bölme geldi: `TabSplit { first, second: TabRef, axis: yan yana | alt alta, ratio 0.2–0.8, odaktaki bölme }`, grup başına, yalnızca bellekte (`AppModel.splits`). Bölme, öndeki sekme iki sekmeden biriyken görünür; içerik alanı iki bölmeye ayrılır (her birinde bölme başlığı + terminal ya da düzenleyici), odaktaki bölmenin üstünde bal rengi çizgi, aradaki 1 pt ayırıcı sürüklenir.
> - **Eşleşme:** terminal + terminal ya da terminal + düzenleyici; iki düzenleyici yan yana olmaz (pencerede tek Monaco yüzeyi, [[0021-monaco-editor-tab]]).
> - **Kurallar:** ⌘D / ⌘⇧D (ve başlık çubuğundaki böl düğmesi) öndeki sekmeyi şeritteki bir sonrakiyle (yoksa öncekiyle) eşler; eşlenecek sekme yoksa yanına yeni bir kabuk açılır. Aynı kısayol bölmeyi kapatır, öteki ekseni çevirir. Gruptaki başka bir sekmeyi seçmek odaktaki bölmenin yerini alır; seçilen bir düzenleyici, varsa düzenleyici bölmesinin yerini alır. Bölmedeki sekme kapanınca ya da başka gruba taşınınca bölme biter. Başka grubun sekmesi öne gelince iki bölme de ekrandan çıkar; gruba dönünce bölme geri gelir.
> - **Görünürlük:** ikinci bölmedeki terminal ekranda sayılır (`SessionStore.shownBeside`): çizmeye devam eder, okunmadı işareti ve bildirim almaz; düzenleyici öndeyken yanındaki terminal gizlenmez.
> - Bölme ağacı, yakınlaştırma ve kalıcılık [[ROADMAP#^f3-ui-01]]'de kalır.

### 15.5 Onay kartı

`pendingApproval != nil` iken terminal çıktısının altında (scrollback'in sonunda, akışın üzerinde değil) yerel SwiftUI kartı: araç adı, komut (tek satır, monospace, yatay kaydırmalı), adaptörün sağladığı açıklama, düğmeler:

- **Evet, çalıştır** (⏎) → `allow/once`
- **Bu oturumda hep izin ver** → `allow/session`
- **Hayır, başka yol dene** (esc) → `deny`

`approvalCapability == .none` ise düğmeler gizlenir; kart "Onay terminalde bekleniyor" der ve odak terminale verilir.

> **Uygulama notu (2026-12-09).** Karttan karar verme profil başına ve isteğe bağlıdır: hook kurulumunda "Onayları Kovan'daki karttan ver (deneysel)" işaretlenirse onay hook'u `--decision-timeout` ile kurulur ve yanıtı bekler; işaretlenmezse (varsayılan) karar her zaman CLI'nin kendi istemindedir ve kart yalnızca bilgi verir. Bekleme süreleri kısadan uzuna sıralıdır — kart 50 sn, köprü 55 sn, hook 60 sn — böylece her taraf arkasındakinden önce vazgeçer ve son çare CLI'nin kendi istemidir. Kartta bugün iki düğme vardır ("Evet, çalıştır", "Hayır, başka yol dene"); "Bu oturumda hep izin ver" çıktı biçimi gerçek CLI ile doğrulanana dek sunulmaz; ⏎ / esc kısayolları terminalin tuşlarını çalmamak için bağlanmamıştır.

### 15.6 Hızlı giriş (composer)

> [!warning] Kaldırıldı (2026-12-09) — [[0015-side-assistant-headless-cli|ADR-0015]]
> Terminalin altındaki composer kaldırıldı. Mesajlaşma alanı sağ panelde **yan asistan** olarak yaşar: kendi seçilen hesabı ve modeliyle (2026-12-11, önceden etkin oturumunkiyle), terminaldeki ajandan ayrı bir sohbet; her mesaj hesabın CLI'sini başsız, salt okunur kipte çalıştırır. Aşağıdaki metin ilk tasarımı belgeler.

TUI tabanlı ajanlar kendi giriş alanlarını çizer; composer bunun yerine geçmez, **yardımcıdır**:

- Çok satırlı metin, `@` ile dosya önerisi (cwd'deki dosyalar), `/` ile ajanın slash komut listesi (adaptörden).
- Gönderim: `engine.encodePaste(text)` (bracketed paste: `ESC[200~ … ESC[201~`) + `\r`.
- Ön plan süreci alternate screen'de bir tam ekran uygulaması (vim, less) ise composer devre dışı. Uygulama (2026-12-09): motor `TerminalSignal.alternateScreen` bildirir; kural yalnızca düz kabuk sekmesinde uygulanır — alternate screen'i kendisi kullanan bir ajan composer metnini almaya devam eder.
- Ayar: "Composer'ı varsayılan olarak gizle".

### 15.7 Tema ve tasarım token'ları

Token'ların kaynağı tasarım sistemidir (`Design/design-system/`, [[ui-design#Tasarım sistemi]]); uygulamada `DesignTokens` (`KovanColor.Hex`, `KovanSpace`, `KovanRadius`, `KovanSize`) ve `KovanTextStyle` olarak aynı adlarla tanımlanır (özet: Ek C). Açık tema aynı token adlarıyla ikinci bir settir; değerleri tasarım sisteminin `light` sütunundadır, uygulanması Faz 3. Kontrast testleri birim testlerinde otomatiktir (`DesignSystemTests`): metin çiftleri ≥ 4.5:1, metin girişi kenarı ve odak halkası ≥ 3:1.

### 15.8 Klavye kısayolları (varsayılan)

| Kısayol | Eylem |
|---|---|
| ⌘T | Yeni ajan (başlatıcı) |
| ⌘⇧T | Yeni düz kabuk sekmesi |
| ⌘W | Sekmeyi kapat |
| ⌘1 … ⌘9 | Sidebar sırasındaki n. oturuma git |
| ⌘[ / ⌘] | Gruptaki önceki/sonraki sekme |
| ⌥⌘↑ / ⌥⌘↓ | Önceki/sonraki grup |
| ⌘K | Komut paleti |
| ⌘⇧M | Model değiştir (palet, model kapsamı) |
| ⌘⇧A | Hesap değiştir (palet, hesap kapsamı) |
| ⌘⇧N | Yeni sekme grubu |
| ⌘D / ⌘⇧D | Gruptaki iki sekmeyi yan yana / alt alta göster; tekrar: tek sekme (2026-12-11, [[#15.4 Bölme (split) modeli]]). Düzenleyici klavyedeyken ⌘D Monaco'nundur. |
| ⌥⌘I | Inspector aç/kapat |
| ⌘0 | Sidebar aç/kapat |
| ⌘⇧U | Sıradaki onay bekleyen oturuma git |
| ⌘F | Ara |
| ⌘↑ / ⌘↓ | Önceki/sonraki komut (OSC 133) |

Tüm kısayollar `config.toml` ile yeniden atanabilir; çakışmalar ayarlar ekranında uyarılır.

### 15.9 Dosya düzenleyici sekmesi

Karar ve gerekçe: [[0021-monaco-editor-tab]] · paket [[ROADMAP#^f3-ui-08]].

- **Açma:** Gezgin'de yerel bir dosyaya tıklamak (tek ya da çift), ⏎ / boşluk ya da bağlam menüsündeki "Düzenleyicide aç" dosyayı etkin sekme grubunda bir düzenleyici sekmesinde açar. Aynı (sembolik bağı çözülmüş) yol o grupta zaten açıksa o sekme öne gelir. Uzak dosya açılmaz.
- **Sekme:** düzenleyici bir oturum değildir; `SessionMeta` ve şema değişmez.

```swift
@MainActor @Observable final class EditorDocument {   // KovanUI
    let id: EditorID; let url: URL; let groupID: GroupID
    var phase: Phase          // loading · ready · failed(TextFileError)
    var isDirty: Bool; var cursor: (line: Int, column: Int); var language: String?
    var conflict: Conflict?   // changedOnDisk · saveFailed(String)
}
@MainActor @Observable final class EditorStore {        // KovanUI
    private(set) var documents: [EditorID: EditorDocument]; private(set) var activeEditorID: EditorID?
    func documents(in: GroupID) -> [EditorDocument]
    // open · activate · deactivate · close · save · overwrite · reload
}
protocol TextFileStoring: Sendable {                    // KovanCore
    func read(_ url: URL) async throws(TextFileError) -> TextFileContents
    func write(_ text: String, to url: URL, byteOrderMark: Bool, expecting: TextFileStamp?) async throws(TextFileError) -> TextFileStamp
}
```

- **Sekme şeridi:** önce grubun terminalleri, sonra editörleri. Editör sekmesinde dil ikonu, dosya adı, kaydedilmemiş değişiklik için ● ve fareyle üstüne gelince × gösterilir.
- **Etkin sekme:** `EditorStore.activeEditorID` doluysa içerik alanında editör gösterilir. Bu sırada grubun etkin terminali arka plandadır: `SessionStore.conceal()` ile `isVisible = false` olur ve çizim durur. `SessionStore.focus` (sidebar, palet, ⌘1…9, bildirim) editörü arka plana alır.
- **Sekme geçişi ve kapatma:** ⌘[ ⌘] grubun terminal ve editör sekmelerini sırayla dolaşır. ⌘W öndeki sekmeyi kapatır.
- **İçerik alanı:** başlık satırında yol, dil, satır : sütun ve kaydedilmemiş değişiklik görünür. Altında Monaco (`EditorHostView`) ve gerektiğinde uyarı şeridi (`EditorNoticeView`) bulunur.
- **Köprü (`EditorWebHost`):** pencere başına bir `WKWebView`, editör başına bir Monaco modeli.

  | Yön | Mesaj | İçerik |
  |---|---|---|
  | Swift → JS | `open` | `id`, `path`, `text` (model kurulur, dil dosya adından seçilir) |
  | Swift → JS | `show` / `close` | `id` |
  | Swift → JS | `replace` | `id`, `text` (diskten yükleme; model kaydedilmiş sayılır) |
  | Swift → JS | `requestSave` / `markSaved` | `id` / `id`, `version` |
  | JS → Swift | `ready` | — |
  | JS → Swift | `opened` | `id`, `language` |
  | JS → Swift | `dirty` | `id`, `dirty` |
  | JS → Swift | `cursor` | `id`, `line`, `column` (en çok 10 Hz) |
  | JS → Swift | `save` | `id`, `text`, `version` |
  | Swift → JS | `setPreview` | `id`, `mode` (`editor` · `split` · `preview`) |
  | JS → Swift | `openLink` | `id`, `href` (önizlemede tıklanan bağlantı) |

- **Kaydetme:**
  - ⌘S, Dosya → Kaydet ya da kapatma onayındaki "Kaydet", JS'ten metni ister ve `TextFileStoring.write(…, expecting: stamp)` ile yazar.
  - Başarıda JS'e `markSaved` gönderilir.
  - `changedOnDisk` hatasında uyarı şeridi açılır: "Üzerine yaz" damgasız yazar, "Diskten yükle" `replace` gönderir.
- **Markdown önizlemesi** ([[ROADMAP#^f3-ui-09]]):
  - `EditorDocument.previewMode` (`EditorPreviewMode`: editor / split / preview) yalnızca Markdown dosyalarında vardır (`supportsPreview`).
  - Başlıktaki seçici ve ⇧⌘V (`AppModel.togglePreviewOfActiveEditor()`) modu değiştirir; son seçilen mod yeni Markdown dosyalarına geçer.
  - Önizlemedeki bağlantılar `openLink` ile gelir: `#` sayfada kalır, göreli yol düzenleyici sekmesinde açılır, `http(s)` / `mailto` varsayılan uygulamada açılır.
  - Yerel görseller açık Markdown dosyalarının klasörlerinden `kovan-editor://local/` ile sunulur ([[0021-monaco-editor-tab#Güncelleme (2026-12-10) — Markdown önizlemesi]]).
- **Kapatma:**
  - Kaydedilmemiş değişiklik varsa uygulama "Kaydet / Kaydetme / Vazgeç" diye sorar (`AppModel.onConfirmEditorClose`).
  - Grup silinirken bu editörler meşgul sekme gibi sayılır.
  - Çıkışta kaydedilmemiş dosya varsa onay istenir.

---

## 16. Komut paleti (⌘K)

### 16.1 Kapsamlar

`Tümü`, `Terminaller`, `Dosyalar`, `Modeller`, `Hesaplar`, `Komutlar`. ⇥ ile kapsam değişir; ⌘⇧M / ⌘⇧A paleti ilgili kapsamda açar ve üstte **hedef sekmeyi** gösterir.

### 16.2 İndeks ve eşleştirme

- Öğe türleri: `SessionItem`, `EditorItem`, `ModelItem(model, account)`, `AccountItem`, `CommandItem`.
- `EditorItem`: bütün gruplardaki açık düzenleyici sekmeleri ([[#15.9 Dosya düzenleyici sekmesi]]) — başlık dosya adı, alt satır klasörü, sağda grup ve kaydedilmemiş işareti; klasör, grup ve dil adıyla da bulunur. ⏎ sekmeyi öne getirip klavyeyi düzenleyiciye verir; başka gruptaki bir dosya sekme şeridini o gruba geçirir, sidebar'daki terminal seçimi değişmez (görülmemiş bir terminal "görüldü" sayılmasın diye).
- Eşleştirici: alt dizi (subsequence) bulanık eşleştirme, puanlama: kelime başı eşleşmesi +, ardışık karakter +, boşluk –; Türkçe karakter katlama.
- Sıralama: puan → son kullanım (MRU) → bağlam uygunluğu (ör. model kapsamında, hedef sekmenin sağlayıcısındaki modeller önce).
- **Model + hesap çaprazı:** "sonnet" araması, Sonnet'i sunan her hesap için ayrı satır üretir ("Şirket ile", "Kişisel ile").
- Performans hedefi: 1.000 öğede tuş başına < 2 ms.

### 16.3 Eylemler

| Tuş | Eylem |
|---|---|
| ⏎ | Hedef sekmeye uygula |
| ⌥⏎ | Yeni sekmede aç |
| ⌘⏎ | Yeni bölmede aç |
| esc | Kapat |

---

## 17. Performans ve Apple Silicon optimizasyonu

| Konu | Yaklaşım |
|---|---|
| Mimari | Yalnızca `arm64` derleme; `-O`, Whole Module Optimization, LTO |
| İş parçacıkları | Oturum başına IO okuma kaynağı; ayrıştırma oturumun seri kuyruğunda; aktif sekme `userInteractive` QoS (P çekirdekleri), arka plan `utility` (E çekirdekleri) |
| Render | Metal; yalnızca görünür yüzeyler; kirli satır izleme; glif atlası paylaşımlı (yazı tipi + boyut başına) |
| Bellek | Scrollback halka tamponu; satırlar sıkıştırılmış hücre biçimi (UTF-32 + stil kimliği); stil tablosu tekilleştirme; 10.000 satır varsayılan, isteğe bağlı diske taşma (zstd) |
| Büyük çıktı | Çıktı patlamalarında render'ı en fazla ekran yenileme hızında birleştir; DEC 2026 senkron çıktı desteği |
| Enerji | Pencere arka plandayken render 0; imleç yanıp sönmesi durur; çalışan ajan yoksa `ProcessInspector` taraması durur |
| Başlangıç | Veritabanı ve düzen yükleme paralel; kabuklar tembel (görünür olunca) başlatılır, ajan sekmeleri "geri yüklemek için tıkla" yer tutucusuyla |
| Ölçüm | `os_signpost` ile: `keystroke→present`, `feed`, `frame`, `spawn`; Instruments şablonu repoda |

---

## 18. Güvenlik ve gizlilik

### 18.1 Platform

- **Hardened Runtime** açık; JIT yok; kitaplık doğrulaması açık.
- **App Sandbox kapalı** (terminal keyfi süreç başlatmalı). Bu nedenle Mac App Store dışı dağıtım.
- Developer ID ile imza + **notarization**; Sparkle güncellemeleri EdDSA imzalı.

### 18.2 Tehdit modeli (özet)

| Tehdit | Önlem |
|---|---|
| Başka bir yerel sürecin sahte hook olayı göndermesi | Soket 0600, oturum başına belirteç, `LOCAL_PEERPID` ile süreç ağacı doğrulaması |
| Sahte olayla onay kararı alma | Kararlar yalnızca UI'dan; soket istemcisi karar **veremez**, yalnızca isteyebilir |
| API anahtarı sızıntısı | Keychain; yalnızca çocuk süreç ortamı; log maskeleme (`sk-…`, `AIza…` desenleri); çökme raporlarında ortam yok |
| Hook kurulumunun kullanıcı ayarlarını bozması | Atomik yazma (geçici dosya + `rename`), yedek (`settings.json.kovan-bak`), fark gösterimi, tek tıkla kaldırma |
| Ajanın çıktısıyla terminal kaçış saldırısı | OSC 52 pano yazma varsayılan "sor"; OSC 8 bağlantıları ⌘+tık ile ve şema beyaz listesiyle (`http`, `https`, `file`) |
| Parola girişlerinin kaydedilmesi | Kabuk parola istemlerinde `EnableSecureEventInput`; composer geçmişine yazılmaz |
| Komut geçmişinin dışarı gitmesi | Kovan ağ çağrısı yapmaz (güncelleme denetimi hariç, kapatılabilir); telemetri varsayılan kapalı |
| Uzak gezginin kullanıcı adına bağlantı açması | Yalnızca oturum ve makine başına açık onaydan sonra; kullanıcının kendi `ssh`'ı ve yapılandırması, `BatchMode=yes` (parola / host anahtarı sorulmaz, kimlik bilgisi görülmez), yönlendirme ve yerel / uzak komut kapalı, uzakta yalnızca salt okunur `sh -s` betiği; terminalde geçilen başka kullanıcı olarak listeleme ayrı onayla, yalnızca parolasız `sudo -n` ya da o kullanıcının anahtarıyla (parola asla); çıktı güvenilmez girdi (boyut, süre, öğe sınırı; denetim karakterleri gösterilmez); hiçbir şey saklanmaz — [[0016-remote-explorer-over-ssh]] |

### 18.3 Veri minimizasyonu

- İstek metinleri ve araç girdileri yalnızca sınıflandırma için bellekte işlenir.
- `agent_event.summary` en fazla 120 karakter ve gizli veri desenlerinden arındırılmış.
- Debug modu (payload saklama) açıkça etkinleştirilir ve 24 saat sonra kendiliğinden kapanır.

---

## 19. Yapılandırma

`~/.config/kovan/config.toml` (uygulama ayarları ekranı ile çift yönlü senkron):

```toml
[appearance]
theme = "dark"                 # dark | light | system
font_family = "JetBrains Mono"
font_size = 13
line_height = 1.69             # 22 pt / 13 pt
ligatures = true

[terminal]
scrollback_lines = 10000
shell = "login"                # login | /bin/zsh | ...
shell_integration = true
confirm_close_running = true

[agents]
approvals_from_kovan = false   # PermissionRequest kararlarını Kovan kartından ver
decision_timeout_ms = 0
notify_on_completion_after_s = 30

[agents.generic]
patterns = ["aider", "opencode"]

[purpose]
auto = true
margin = 1.5

[keys]
"cmd+k" = "palette.open"
"cmd+shift+m" = "palette.models"
"cmd+shift+a" = "palette.accounts"
"opt+cmd+up" = "group.previous"
"opt+cmd+down" = "group.next"

[[profiles]]
id = "sirket"
name = "Şirket"
badge = "Ş"
color = "account.teal"
provider = "anthropic"
agent = "claude-code"
plan = "Claude Team"
config_dir = "~/.kovan/profiles/sirket/claude"
default_model = "claude-opus-5-5"
```

> Profillerin gizli alanları bu dosyaya **yazılmaz**; Keychain'de tutulur.

---

## 20. Proje ve kod yapısı

### 20.1 Depo düzeni

```
kovan/
├── Kovan.xcodeproj
├── App/                          # @main, AppDelegate, pencere denetleyicileri, Assets, Info.plist
├── Packages/
│   ├── KovanCore/                # Alan modeli, durum makinesi, sınıflandırıcı, olay tipleri (UI'sız, platformsuz)
│   ├── KovanTerminal/            # TerminalEngine protokolü, SwiftTerm/libghostty uyarlayıcıları, PTYHost, ProcessInspector
│   ├── KovanAgents/              # AgentAdapter'lar, hook kurulum, model kataloğu
│   ├── KovanIPC/                 # EventBridge (sunucu), mesaj şeması (Codable)
│   ├── KovanPersistence/         # GRDB şema, göçler, depolar (repository)
│   ├── KovanSecurity/            # Keychain, log maskeleme
│   └── KovanUI/                  # SwiftUI görünümleri, tasarım token'ları, palet; store'lar ve uygulama katmanı servisleri (ADR-0009)
├── Tools/
│   ├── kovan-hook/               # Yardımcı ikili (SwiftPM executable)
│   └── kovan-cli/                # İsteğe bağlı `kovan` CLI
├── Resources/
│   ├── shell-integration/        # kovan.zsh, kovan.bash, kovan.fish
│   ├── models.json
│   └── terminfo/
├── Tests/
│   ├── Fixtures/hooks/<agent>/<version>/*.json
│   └── Perf/
└── kovan-vault/                  # Obsidian kasası — bütün proje dokümanları (ADR-0011)
    ├── adr/
    └── sdd.md                    # bu doküman
```

Dokümanlar özgün tasarımdaki `Docs/` klasörü yerine kasada durur: [[0011-docs-in-vault]].

### 20.2 Bağımlılık kuralları

```
KovanUI ──► KovanCore, KovanAgents (yalnızca protokoller), KovanTerminal (yalnızca protokoller)
App     ──► tüm paketler (bileşim kökü / dependency injection)
KovanAgents ──► KovanCore
KovanIPC    ──► KovanCore
KovanTerminal ──► KovanCore
KovanPersistence ──► KovanCore
kovan-hook ──► KovanIPC (yalnızca mesaj şeması)
```

`KovanCore` hiçbir Apple UI çatısına bağımlı değildir ve Linux'ta da derlenebilir (CI'da hızlı birim testleri için).

### 20.3 Store'lar (özet API)

Store'lar, `SessionRuntime` ve uygulama katmanı servisleri (`NotificationService`, `KeymapService`) `KovanUI` paketindedir; altyapıya yalnızca protokollerle erişir, somut servisleri `App/` enjekte eder ([[0009-stores-in-kovanui]]).

Portlar: `KovanCore/Ports` içinde `WorkspaceRepository`, `SessionRepository`, `AccountRepository`, `AgentEventLog`, `SecretStore`; `KovanTerminal` içinde `TerminalHosting`, `TerminalProcess` (2026-12-09: `foregroundProcess()`, `hasRunningChildren`, `watchForeground(mode:)` → `ForegroundWatching`), `TerminalEngine`, `TerminalSurface`. İmzalar: [[core-map#Repositories]], [[core-map#Security]], [[terminal-map#Engine Abstraction]].

```swift
@MainActor @Observable
final class SessionStore {
    private(set) var sessions: [SessionID: SessionRuntime]
    private(set) var activeSessionID: SessionID?

    func openAgent(profile: AccountID, model: ModelRef?, in group: GroupID, cwd: URL) async throws
    func openShell(in group: GroupID, cwd: URL) async throws
    func focus(_ id: SessionID)
    func close(_ id: SessionID, force: Bool) async
    func setPurpose(_ id: SessionID, _ purpose: Purpose?)      // nil = otomatik
    func switchModel(_ id: SessionID, to model: ModelRef, newTab: Bool) async throws
    func switchAccount(_ id: SessionID, to account: AccountID) async throws  // yeni sekme açar
    func resolveApproval(_ id: SessionID, _ decision: ApprovalDecision)
    func apply(_ event: AgentEvent, to id: SessionID)          // EventBridge'den
}

@MainActor @Observable
final class WorkspaceStore {
    private(set) var groups: [TabGroup]
    var accountFilter: AccountID?            // sidebar çipleri
    func createGroup(name: String, root: URL?) -> GroupID
    func toggleCollapsed(_ id: GroupID)
    func move(session: SessionID, to group: GroupID, at index: Int)
}
```

### 20.4 Kodlama standartları

- Swift 6 strict concurrency; `@unchecked Sendable` yalnızca gerekçeli yorumla.
- SwiftLint + swift-format (repo yapılandırması); PR'larda zorunlu.
- Herkese açık API'lerde DocC yorumları.
- Hata türleri: modül başına `enum …Error: LocalizedError`; kullanıcıya gösterilen metinler String Catalog'dan.

---

## 21. Test stratejisi

### 21.1 Birim testleri

Çatı: SwiftPM paketlerindeki birim, sözleşme ve entegrasyon testleri Swift Testing ile yazılır; XCUITest ve `XCTMetric` performans testleri XCTest'te kalır ([[0010-swift-testing-unit-tests]]).

- `SessionStateMachine.reduce` — tüm geçiş tablosu için tablo güdümlü testler.
- `PurposeClassifier` — TR/EN istek örnekleri, araç dizileri, histerezis (titreme olmaması).
- Komut paleti eşleştiricisi — puanlama ve Türkçe karakter katlama.
- Log maskeleme, Keychain sarmalayıcı (test anahtarlığı ile).

### 21.2 Terminal doğruluk testleri

- Altın (golden) testler: bayt dizisi → beklenen ızgara anlık görüntüsü.
- `vttest` ve `esctest` senaryolarının otomatik koşturulması (motor değişiminde regresyon).
- Unicode: birleşik karakterler, emoji genişliği, Türkçe `İ/ı` büyük-küçük harf, sağdan sola metin kaydırma.

### 21.3 Adaptör sözleşme testleri

- `Tests/Fixtures/hooks/<agent>/<cli-sürümü>/<olay>.json` — gerçek CLI sürümlerinden kaydedilmiş hook yükleri.
- Her adaptör için: `normalize(fixture) == beklenen [AgentEvent]`.
- **Gece işi (nightly):** CI'da en güncel CLI sürümlerini kurar, sahte bir projede kısa senaryolar çalıştırır (API anahtarı gerektirmeyen yollar + gizli CI anahtarlı sınırlı akış), yeni yük örneklerini kaydeder ve farkları raporlar.
- Hook kurulumu: boş, mevcut kullanıcı hook'lu ve bozuk `settings.json` girdileri için idempotentlik ve geri alma testleri.

### 21.4 Entegrasyon ve UI testleri

- PTY: `spawn → write → read → resize → terminate` yaşam döngüsü; zombi süreç kalmaması.
- EventBridge: geçersiz belirteç, yabancı PID, taşma, eşzamanlı 50 oturum.
- XCUITest: yeni grup, sekme açma, süzme, palet ile model değiştirme, onay kartı akışı (sahte adaptör ile).
- Görsel anlık görüntü testleri (swift-snapshot-testing): sidebar satırı, durumlar, açık/koyu tema.

### 21.5 Performans testleri

- `XCTMetric` ile: başlangıç, sekme açma, 100 MB `cat`, 50 oturum bellek.
- Gecikme: sentetik tuş olayı → `present` signpost aralığı; p50/p95 eşikleri CI'da gerileme kapısı.

### 21.6 CI

- GitHub Actions macOS arm64 koşucuları: derleme, birim, sözleşme, UI (kritik akışlar), performans (gece).
- Sürüm dalında: imzalama, noter onayı, DMG, Sparkle appcast.

---

## 22. Derleme, dağıtım ve güncelleme

| Konu | Karar |
|---|---|
| Minimum OS | macOS 14 Sonoma |
| Mimari | arm64 |
| Lisans | Apache-2.0; katkılar DCO 1.1 (`Signed-off-by`); üçüncü taraf lisansları `NOTICE`'ta ve uygulama paketinde — [[0017-apache-license-dco]] |
| Kaynak | GitHub'da genel depo ([[ROADMAP#^f2-ops-05]]) |
| Paket | Ana kanal GitHub Releases'ta notarize `.dmg` (sürükle-bırak) + Sparkle; önce kendi Homebrew tap'i, resmi `homebrew/cask` popülerlik ölçütünden sonra; Mac App Store yok — [[0007-developer-id-distribution]] (2026-12-10) |
| İmza | Developer ID Application; `kovan-hook` ve `kovan` CLI da imzalı; içten dışa, Hardened Runtime ve güvenli zaman damgasıyla; uygulama ve DMG notarize edilip zımbalanır |
| Sürüm paketi | Testlerden geçen SwiftPM derlemesinden kurulur (`scripts/make-app.sh` → `scripts/release.sh`); Xcode projesi geliştirme içindir — [[0019-release-from-swiftpm-build]] (2026-12-10) |
| Güncelleme | Sparkle 2.10.1, EdDSA imzalı appcast (GitHub Pages; DMG'ler Releases'ta); kanal: kararlı / beta (menüden "Beta Sürümlerini Al"); otomatik denetim Sparkle'ın izin sorusuyla, menüden kapatılabilir; sistem profili gönderilmez — [[0020-sparkle-updates]] |
| CLI kurulumu | Ayarlar → "Komut satırı aracını kur" → `/usr/local/bin/kovan` sembolik bağlantısı (yetki istemi ile) |
| Sürümleme | SemVer; `CFBundleShortVersionString` + derleme numarası |
| Kaldırma | "Tüm hook'ları kaldır" komutu; uygulama silinmeden önce önerilir |

---

## 23. Gözlemlenebilirlik

- **Loglama:** `Logger(subsystem: "app.kovan", category: …)` — kategoriler: `pty`, `engine`, `ipc`, `adapter.claude`, `adapter.codex`, `adapter.gemini`, `classifier`, `persistence`, `ui`. Varsayılan seviye `info`; gizli alanlar `privacy: .private`.
- **Signpost'lar:** §17'deki ölçüm noktaları.
- **Teşhis paketi:** Yardım → "Teşhis paketi oluştur": sürümler, entegrasyon sağlığı, son 200 normalize olay (özetler), performans sayaçları. Ortam değişkenleri ve istek metinleri **dahil edilmez**. Kullanıcı paketi görüp elle paylaşır.
- **Çökme raporları:** Varsayılan kapalı; isteğe bağlı.

---

## 24. Yol haritası

> [!note] Güncel sıra (2026-12-10)
> Lead 2026-12-09'da yol haritasını yayın önceliğine göre yeniden düzenledi. İş paketleri, durumları ve tamamlanma koşulları [[ROADMAP]]'te tutulur; bu tablo yalnızca fazların özetidir. Önceki tablodaki "Faz 2 — Çoklu sağlayıcı" ve "Faz 3 — Cila ve ölçek" kapsamları aşağıdaki fazlara dağıtıldı.

| Faz | Çıktılar |
|---|---|
| **Faz 0 — Spike'lar ve kararlar** | SwiftTerm ile PTY + Metal render (libghostty koşullu ertelendi); Claude Code ve Codex için gerçek CLI'dan hook fikstürleri; açık soruların kapatılması (Gemini / Antigravity sonraya) — [[ROADMAP#Faz 0]] |
| **Faz 1 — MVP** | Tek pencere; sidebar ağacı + gruplar; sekme şeridi; düz kabuk + Claude Code adaptörü; hesap profilleri; durum makinesi; bildirimler; amaç sınıflandırıcı; inspector; ⌘K; kalıcılık; shell entegrasyonu — [[ROADMAP#Faz 1]] |
| **Faz 2 — Yayın kapısı ve açık beta (0.x)** | MVP'nin gerçek CLI'larla kabulü; Apache-2.0 + DCO ([[0017-apache-license-dco]]); Developer ID imzası ve notarization; Sparkle 2; genel GitHub deposu; kendi Homebrew tap'i. Öne alınanlar: oturumu yeniden başlatma, karttan karar, Codex adaptörü, yan asistan — [[ROADMAP#Faz 2 — Yayın kapısı ve açık beta (0.x)]] |
| **Faz 3 — Çalışma alanı** | Bölmeler; yerel model profilleri; Değişiklikler bölmesi ve diff yorumundan ajana; hesaba göre süzme; `kovan` CLI ve yerel kontrol API'si; sağ panel gezgini (yerel + SSH) — [[ROADMAP#Faz 3 — Çalışma alanı: bölmeler, değişiklikler, yerel modeller]] |
| **Faz 4 — Ajanın gördüğü yüzeyler** | Tarayıcı bölmesi (WKWebView) ve ajan API'si; isteğe bağlı worktree; cihaz MCP yardımcısı — [[ROADMAP#Faz 4 — Ajanın gördüğü yüzeyler: tarayıcı, worktree, cihazlar]] |
| **Faz 5 — Cila ve ölçek** | Açık tema; erişilebilirlik denetimi; performans kapısı; teşhis paketi; resmi `homebrew/cask`; `kovand` mimari ADR'si — [[ROADMAP#Faz 5 — Cila ve ölçek]] |
| **Faz 6 — Uzaktan erişim ve iOS (v2)** | `kovand` arka plan servisi; iOS onay ve durum uygulaması; uçtan uca şifreli aktarıcı — [[ROADMAP#Faz 6 — Uzaktan erişim ve iOS (v2)]] |
| **v2 adayları** | Gemini / Antigravity adaptörü; gömülü simülatör / emülatör görüntüsü; SSH profilleri; oturum paylaşımı; ekip ayarları; grafik protokolleri |

### 24.1 MVP kabul kriterleri

- [ ] 3 grup × 3 oturum, en az 2 farklı Claude hesabıyla aynı anda çalışıyor; hesaplar arası sızıntı yok.
- [ ] Onay bekleyen oturum, kapalı grupta bile grup başlığında ve durum çubuğunda görünüyor; macOS bildirimi tıklanınca doğru sekmeye gidiyor.
- [ ] "Testleri yaz" isteğiyle açılan oturumun ikonu ≤ 2 sn içinde Test'e dönüyor; elle seçilen amaç korunuyor.
- [ ] ⌘K → "opus" → ⏎ ile aktif sekmenin modeli değişiyor ve başlık/sidebar/inspector güncelleniyor.
- [ ] Uygulama yeniden açıldığında gruplar, sekmeler, dizinler geri geliyor.
- [ ] NFR-01, NFR-02, NFR-05 hedefleri M1 temel modelde karşılanıyor.

---

## 25. Riskler ve açık sorular

### 25.1 Riskler

| Risk | Olasılık | Etki | Azaltma |
|---|---|---|---|
| Ajan CLI'larının hook şemalarının sık değişmesi | Yüksek | Orta | Opsiyonel alanlar, sözleşme fikstürleri, gece işi, "entegrasyon sağlığı" ekranı |
| libghostty API kararsızlığı | Orta | Orta | `TerminalEngine` soyutlaması; sabitlenmiş commit; SwiftTerm yedeği |
| Hook kurulumunun kullanıcı yapılandırmasını bozması | Düşük | Yüksek | Atomik yazma, yedek, fark onayı, tek tık kaldırma |
| Klavye enjeksiyonuyla model değiştirmenin yanlış zamanda çalışması | Orta | Orta | Yalnızca boşta + boş istem; aksi hâlde kuyruğa al |
| Hesap limitlerinin görünür olmaması (kullanıcı beklentisi) | Yüksek | Düşük | Yalnızca CLI verisi; veri yoksa açıkça "Veri yok" |
| Sağlayıcı kullanım koşullarıyla çelişen çok hesap kullanımı | Düşük | Yüksek | Kovan yalnızca kullanıcının kendi hesaplarını yerel olarak ayırır; koşulları hatırlatan bilgi notu |
| App Sandbox olmaması nedeniyle güven algısı | Orta | Düşük | Açık kaynak entegrasyon betikleri, şeffaf hook farkları, ağ çağrısı yok |

### 25.2 Açık sorular (Faz 0'da kapatılacak)

| # | Soru | Sorumlu |
|---|---|---|
| Q1 | Claude Code `PermissionRequest` hook'unun karar çıktı biçimi ve karar vermeyen hook'ta varsayılan davranış — **Belge düzeyinde kapandı (2026-12-08):** çıktı `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"\|"deny"}}}`; karar yazmayan hook'ta davranış belgede açık değil, kayıtlı fikstürle doğrulanacak ([[integration-map#Known Issues / Gotchas]]). | Ajan entegrasyonu |
| Q2 | Codex'te çalışan oturumda model değiştirme komutu ve `resume` ile model değiştirme — **Belge düzeyinde kapandı (2026-12-09):** `/model [model]` oturum içinde modeli değiştirir; `codex resume <id>` devam ettirir (bkz. §10.4). | Ajan entegrasyonu |
| Q3 | Gemini CLI'da kullanıcı dizinini (OAuth kimliğini) profil başına ayırmanın resmi yolu — **Belge düzeyinde yanıt (2026-12-09):** `GEMINI_CLI_HOME`. Ancak Gemini CLI'nin Antigravity CLI ile değiştirildiği notu nedeniyle hedef CLI kararı bekliyor (bkz. §10.5). **Sonraki faza ertelendi (lead, 2026-12-09)** — [[ROADMAP#^f2-agt-02]]. | Ajan entegrasyonu |
| Q4 | Gemini CLI `Notification` olayının türleri (onay / girdi bekleme ayrımı) — **Belge düzeyinde yanıt (2026-12-09):** belgelenen tek tür `ToolPermission`; girdi bekleme ayrımı yok (bkz. §10.5). Gemini / Antigravity ile birlikte sonraki faza ertelendi (2026-12-09). | Ajan entegrasyonu |
| Q5 | MVP motoru: SwiftTerm Metal arka ucu NFR-01/06'yı karşılıyor mu? — **Kapandı (2026-12-08): evet, test makinesinde; SwiftTerm ile devam** ([[0002-terminal-engine-abstraction]]). Temel M2 doğrulaması açık. | Terminal |
| Q6 | Composer varsayılan açık mı kapalı mı? (kullanıcı testi) — **Konusuz kaldı (2026-12-09):** composer kaldırıldı; yerine yan asistan ([[0015-side-assistant-headless-cli]], [[ROADMAP#^f0-urun-01]]). | Ürün / tasarım |
| Q7 | Ürün adı "Kovan" kesin mi? (marka araştırması) — **Kapandı (2026-12-09): evet, ürün adı Kovan** (lead kararı; [[ROADMAP#^f0-urun-02]]). | Ürün |

---

## 26. Ekler

### Ek A — Normalize olay → UI etkisi

| Olay | Sidebar | Sekme şeridi | Başlık | Inspector | Durum çubuğu | Bildirim |
|---|---|---|---|---|---|---|
| `sessionStarted` | satır eklenir/günceller | sekme | model, hesap | oturum bilgisi | — | — |
| `promptSubmitted` | yeşil nabız | — | "Çalışıyor" | — | çalışan +1 | — |
| `toolWillRun` | — | — | — | (amaç olabilir) | — | — |
| `approvalRequested` | bal sarısı nokta, grup başlığı noktası | rozet | "Onay bekliyor" | — | onay +1 | koşullu |
| `turnCompleted` | mavi nokta (okunmadı) | — | "Tamamlandı" | — | çalışan −1 | koşullu |
| `contextUpdated` | — | — | — | bağlam çubuğu | — | — |
| `modelChanged` | model kısa adı | — | model düğmesi | model satırı | model | — |

### Ek B — `kovan-hook` çıkış kodları

| Kod | Anlam |
|---|---|
| 0 | Her zaman (bilgilendirme ve karar olayları) — ajan akışı bozulmaz |
| (yok) | Kovan, ajanı engellemek için çıkış koduna **asla** güvenmez; engelleme yalnızca açık karar JSON'u ile |

### Ek C — Tasarım token'ları (koyu tema)

Kaynak: `Design/design-system/api/tokens.md` (tam liste, açık tema değerleri ve kullanım notları). Uygulamada adlar camelCase'dir (`surface-ground` → `KovanColor.surfaceGround`).

| Grup | Token → değer (koyu) | Kullanım |
|---|---|---|
| Yüzey | `surface-ground` #0E0F12 · `surface-chrome` #121316 · `surface-raised` #15171A · `surface-overlay` #16181B · `surface-tile` #1C1E22 · `surface-hover` #1A1C20 · `surface-selected` #22252B | Terminal zemini · krom (başlık, sidebar, sekme şeridi, inspector, durum çubuğu) · girişler ve seçiciler · palet · karolar ve kbd · üzerine gelme · seçili satır |
| Çizgi | `line-subtle` #1E2024 · `line` #24262B · `line-strong` #2A2C31 · `line-selected` #4A4D55 · `line-control` #60646C | Bölge içi · bölgeler arası · düğme ve kart kenarı · seçili öğe kenarı · metin girişi kenarı (≥ 3:1) |
| Metin | `ink-strong` #F3F1EC · `ink` #ECEAE4 · `ink-secondary` #A8A6A0 · `ink-muted` #8F8D87 · `ink-disabled` #5F5D59 | Başlıklar · gövde · ikincil bilgi · etiket, sayı, kısayol · yalnızca süs glifleri |
| Bal | `honey` #F2B544 (`honey-edge`, `honey-ink`, `focus-ring` koyu temada aynı) · `honey-soft` #2A2418 · `honey-wash` #1A1710 · `honey-line` #5A4A22 · `on-honey` #1A1407 | Tek birincil eylem ve "bekliyor" durumu · ton zemin · onay kartı zemini ve kenarı · bal üstünde metin |
| Durum | `status-running` #7DD3A8 · `status-waiting` #F2B544 · `status-done` #8AB4F8 · `status-failed` #F28B82 · `status-idle` #A8A6A0 (her birinin `-soft` hap zemini var) | Şekille birlikte: çember (nabız), altıgen, halka, baklava, nokta |
| Amaç | `purpose-code` #8AB4F8 · `-review` #C7A6F5 · `-test` #7DD3A8 · `-debug` #F28B82 · `-docs` #E8D48A · `-deploy` #6FD0E0 · `-refactor` #F5B97A · `-research` #B8C0CC · `-shell` #A8A6A0 | Yalnızca amaç ikonunun çizgisi |
| Hesap | Ek D | Rozet dolgusu, ajan ● işareti, ölçer |
| Diff | `diff-add-ink` #B4EBCB / `diff-add-bg` #172720 · `diff-del-ink` #F6B7B1 / `diff-del-bg` #2A1A1A | Ekleme / silme satırı |
| Diğer | `scrim` rgba(5,6,8,.62) · `term-gutter` #6E6C67 · `on-account` #0E0F12 · `shadow-overlay` (yalnızca palet ve açılır menüler) | |
| Ölçek | boşluk 4 · 8 · 12 · 16 · 20 · 24 · 32 · 48 — yarıçap 4 · 6 · 8 · 10 · 14 · hap — boyut: rozet 14, ikon 16, karo 30, kontrol 28 / 32 / 36, alan 44, başlık 48, sekme şeridi 40, durum çubuğu 28, sidebar 288, inspector 300 | |

Yazı tipleri: arayüz **Inter** (yedek: SF Pro), terminal **JetBrains Mono** (yedek: SF Mono / Menlo). Yazı stilleri `display`, `title` 15/600, `heading` 13/600, `body` 13/400, `body-strong` 13/500, `small` 12, `caption` 11.5, `overline` 11/600 büyük harf, `terminal` 13/22 mono, `mono-small` 11.5 mono, `kbd` 11/500 mono. Paketlenen yazı tipleri OFL lisanslıdır; lisans dosyaları `Resources/Fonts/` altında.

### Ek D — Hesap rozeti ve renk kuralları

- Rozet: 14 pt (satır, sekme), 16 pt (palet sağ bilgisi), 18 pt (çip, seçici), 28 pt (palet baş işareti); köşe yarıçapı 4 / 4 / 5 / 7 pt; tek harf, kalın, `on-account` renginde.
- Hesaplar yalnızca renkle değil **harfle** de ayrılır; aynı harf iki profile verilemez (doğrulama).
- Hesap rengi paleti 8 renk (tasarım sistemi, koyu tema): `account.teal` #5EC8B8, `account.pink` #EE8FB5, `account.violet` #A99BF5, `account.lime` #C3D66B, `account.sky` #7CC4F0, `account.apricot` #F4A86A, `account.sand` #D9C38A, `account.sage` #9CC9A0. Durum renkleriyle (`status-*`) çakışmaz; `on-account` harfi her birinde ≥ 4.5:1.
- Profilde saklanan eski token'lar geriye uyumlu çizilir: `account.peach` → apricot, `account.lilac` → sage (veritabanı değişmez).

### Ek E — Kaynaklar

- Claude Code hooks referansı: https://code.claude.com/docs/en/hooks
- Claude Code hooks rehberi: https://code.claude.com/docs/en/hooks-guide
- Claude Code status line: https://code.claude.com/docs/en/statusline
- Claude Code ortam değişkenleri (`CLAUDE_CONFIG_DIR`): https://code.claude.com/docs/en/env-vars
- Codex hooks: https://developers.openai.com/codex/hooks
- Codex gelişmiş yapılandırma (profiller, `--model`): https://developers.openai.com/codex/config-advanced
- Codex yapılandırma referansı: https://developers.openai.com/codex/config-reference
- Gemini CLI hooks: https://geminicli.com/docs/hooks/ · referans: https://geminicli.com/docs/hooks/reference/
- Gemini CLI yapılandırma: https://geminicli.com/docs/cli/configuration
- Ghostty / libghostty: https://ghostty.org/docs/about · https://mitchellh.com/writing/libghostty-is-coming
- SwiftTerm: https://github.com/migueldeicaza/SwiftTerm
- Shell entegrasyonu (OSC 7 / 133): https://wezterm.org/shell-integration.html · https://learn.microsoft.com/windows/terminal/tutorials/shell-integration
- iTerm2 kaçış dizileri (OSC 9, 9;4): https://iterm2.com/3.6/documentation-escape-codes.html

> Ajan CLI'larının davranışı hızla değişir; bu dokümandaki CLI ayrıntıları Aralık 2026 itibarıyla belgelenmiş hâlleridir ve Faz 0 sözleşme testleriyle yeniden doğrulanmalıdır.

## İlişkiler

- [[HOME]] · [[project-overview]] · [[ROADMAP]] · [[ui-design]] · [[schema]] · [[methodology]]
- Alanlar: [[domain-window-layout]] · [[domain-terminal-core]] · [[domain-agent-adapters]] · [[domain-event-bridge]] · [[domain-session-state]] · [[domain-purpose]] · [[domain-accounts]] · [[domain-approval]] · [[domain-palette]] · [[domain-settings]] · [[domain-security]]
