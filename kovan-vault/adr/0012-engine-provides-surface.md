---
title: "ADR-0012 — Terminal yüzeyi ve render motor uyarlayıcısından gelir"
type: adr
project: terminal
domains: [terminal-core, window-layout]
status: accepted
updated: 2026-12-08
description: "MVP'de Kovan kendi Metal renderer'ını yazmaz: motor (`TerminalEngine`) opak bir yüzey (`TerminalSurface`) verir, klavye/IME ve çizim motorun içindedir; PTY okuması toplu yapılır, etkileşimli yankıda kare hemen istenir."
aliases: [Yüzey kararı, TerminalSurface]
tags: [type/adr, project/terminal, domain/terminal-core]
related: ["[[0002-terminal-engine-abstraction]]", "[[terminal-map]]", "[[app-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0012 — Terminal yüzeyi ve render motor uyarlayıcısından gelir

**Durum:** kabul edildi (2026-12-08) · **İş paketi:** [[ROADMAP#^f0-term-01]] · **Ölçümler:** [[2026-12-08-feat-f0-term-01-swiftterm-spike]]

## Bağlam

Tasarım iki katman öngörüyordu: motor yalnızca emülasyon yapar (`feed`, `encodeKey`, `snapshot`), çizimi ise Kovan'ın kendi `TerminalSurfaceView`'ı üstlenir — `CAMetalLayer`, glif atlası, kirli satır izleme, `NSTextInputClient` ([[sdd#15.3 Terminal yüzeyi]]). Bu, tasarım yazılırken SwiftTerm'in yalnızca CoreText ile çizdiği varsayımına dayanıyordu.

F0-TERM-01 spike'ı SwiftTerm 1.99.6'nın bunların hepsini içerdiğini gösterdi: glif atlaslı ve satır önbellekli Metal renderer, ayrı render döngüsü, görünmezken duran kare sürücüsü, IME, seçim, arama, erişilebilirlik, her iş parçacığından çağrılabilen besleme ve OSC 7 / 133 / 9 / 777 / 9;4 / 8 / 52 geri çağrıları. Ölçümler bu yolun NFR-01 ve NFR-06'yı test makinesinde karşıladığını gösterdi ([[0002-terminal-engine-abstraction#Doğrulama sonucu (F0-TERM-01)]]).

Aynı spike iki şey daha gösterdi: Darwin PTY okuma başına yaklaşık 1 KiB verir ve her okuma için ayrı olay işlemek verimi yarıya indirir; SwiftTerm kareleri ekran ritmine bağlar, bu yüzden art arda gelen tuşlarda yankı bir kareye kadar bekler.

## Seçenekler

| Seçenek | Artı | Eksi |
|---|---|---|
| **A — Kendi Metal renderer'ımız** (tasarımdaki hâl) | Çizim üzerinde tam denetim; motor değişse de yüzey aynı kalır | Haftalarca iş (atlas, şekillendirme, BiDi, IME, seçim, erişilebilirlik); MVP'yi geciktirir; ölçülen bir ihtiyaç yok |
| **B — Yüzeyi motor verir** | MVP'de çizim, IME ve seçim hazır; ölçülen performans yeterli; UI yine somut motoru bilmez | `TerminalEngine` sözleşmesi değişir; motor değişiminde yüzey davranışı da değişir; çizim ayrıntılarında motorun sunduğuyla sınırlıyız |

## Karar

**B.** MVP'de Kovan kendi renderer'ını yazmaz.

1. **Yüzey motordan gelir.** `TerminalEngine` bir `TerminalSurface` üretir; UI onu opak bir `NSView` olarak gömer. UI katmanı somut motor tipini yine görmez ([[0002-terminal-engine-abstraction]] kuralı korunur): `import SwiftTerm` yalnızca motor uyarlayıcısındadır.
2. **Klavye motorun içindedir.** Tuş, IME, yapıştırma ve fare girdisini yüzey işler ve PTY'ye yazılacak baytları bir işleyiciyle dışarı verir. Sözleşmedeki `encodeKey` kalkar. Uygulama kısayolları yüzeye ulaşmadan önce `KeymapService` tarafından ayrılır.
3. **Sözleşme** ([[sdd#ADR-002 — Terminal motoru: soyutlama + iki aday]] içindeki kod bu kararla güncellendi):

```swift
public protocol TerminalEngine: AnyObject, Sendable {
    func feed(_ bytes: [UInt8])                                   // PTY çıktısı; her iş parçacığından
    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void)   // tuş, yapıştırma, fare, sorgu yanıtı → PTY
    @MainActor func encodePaste(_ text: String) -> [UInt8]        // composer; bracketed paste destekli
    func snapshot(rows: Range<Int>) async -> GridSnapshot         // arama, sınıflandırma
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
```

4. **PTY okuması toplu yapılır.** `PTYHost` okuma kaynağı `EAGAIN` aldığında, elindeki parti zaten dolu bir çekirdek parçası kadarsa (≥ 1 KiB) kısa bir süre (≈ 100 µs) daha okumayı dener; tek tuş yankısı gibi küçük çıktılar bekletilmez.
5. **Etkileşimli yankıda kare hemen istenir.** Uyarlayıcı küçük (≤ 256 bayt) bir parti beslediğinde `requestImmediateFrame()` çağırır.

## Sonuçlar

- [[sdd#15.3 Terminal yüzeyi]] güncellendi: `TerminalSurfaceView` artık motorun yüzeyini barındıran ince bir kapsayıcıdır.
- Kendi renderer'ımız ancak ölçülen bir ihtiyaç doğarsa (NFR-04 ölçek testi, libghostty'ye geçiş) yeniden gündeme gelir ve yeni bir ADR ister.
- Motor yüzeyinin veremediği görsel ayrıntılar (maketteki imleç ve seçim renkleri, satır aralığı) `TerminalAppearance` ile sınırlıdır; tutmayan değerler [[ui-design#Sapmalar ve kararlar]] bölümüne yazılır.
- `TerminalEngine` `Sendable` kalır: `feed` her iş parçacığından çağrılabilir, yüzey `@MainActor`'dır — [[terminal-map#Known Issues / Gotchas]] içindeki yalıtım sorusu kapandı.
- `encodeKey` kalktığı için programla tuş göndermek (onay kısayolu, palet eylemi) doğrudan `PTYHost.write` ile yapılır; uygulama imleç kipine bağlı tuşlar gerekirse sözleşmeye ayrı bir yöntem eklenir.
- SwiftTerm paketi `swift-tools-version: 6.2` ister ve geçişli olarak `swift-argument-parser` ile (yalnızca Apple dışı platformlarda bağlanan) `swift-png` paketlerini çözer — [[workspace-map#Package Graph]].

## İlişkiler
- [[terminal-map#Engine Abstraction]] · [[terminal-map#PTY & Process]] · [[app-map#AppKit Bridges]]
- [[domain-terminal-core]]
- [[methodology#Architecture Decisions]]

> [!note] Sözleşme eki (2026-12-09)
> Motor alternatif ekrana giriş / çıkışı `TerminalSignal.alternateScreen(Bool)` ile bildirir; `TerminalProcess` ön plan sürecini (`foregroundProcess()`, `hasRunningChildren`, `watchForeground(mode:)`) arayüz katmanına somut `PTYHandle` tipini göstermeden açar. Ayrıntı: [[terminal-map#Engine Abstraction]], [[2026-12-09-feat-on-plan-sureci-ve-alternatif-ekran]].
