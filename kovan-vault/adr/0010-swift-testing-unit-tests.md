---
title: "ADR-0010 — Birim testi çatısı: Swift Testing; UI ve performans testleri XCTest"
type: adr
project: workspace
domains: []
status: accepted
updated: 2026-12-08
description: SwiftPM paketlerindeki birim, sözleşme ve entegrasyon testleri Swift Testing ile yazılır; XCUITest ve `XCTMetric` performans testleri XCTest'te kalır.
aliases: [Test çatısı kararı]
tags: [type/adr, project/workspace]
related: ["[[sdd#21. Test stratejisi]]", "[[methodology]]", "[[workspace-map]]", "[[HOME]]"]
---
# ADR-0010 — Birim testi çatısı: Swift Testing; UI ve performans testleri XCTest

**Durum:** kabul edildi (2026-12-08) · **İş paketi:** [[ROADMAP#^f0-ops-01]]

## Bağlam

[[sdd#21. Test stratejisi]] test türlerini sayar ama birim testlerinin çatısını adlandırmaz; yalnızca UI testleri için XCUITest ve performans için `XCTMetric` geçer. Faz 1 iskeleti her pakete test hedefi ekleyeceği için çatı önceden belli olmalıdır. Testlerin büyük bölümü tablo ya da fikstür güdümlüdür: `SessionStateMachine.reduce` geçiş tablosu, `PurposeClassifier` örnekleri, `normalize(fixture) == beklenen [AgentEvent]`.

Yerel araç zinciri (2026-12-08): Swift 6.4.2, Xcode 27.2 — Swift Testing araç zinciriyle birlikte gelir.

## Seçenekler

| Seçenek | Artı | Eksi |
|---|---|---|
| **XCTest (her şey)** | Tek çatı; XCUITest ve `XCTMetric` ile aynı | Tablo güdümlü testler döngüyle yazılır, başarısız satır ayrı raporlanmaz; `async` ve Swift 6 eşzamanlılık desteği daha zayıf |
| **Swift Testing (birim) + XCTest (UI, performans)** | Parametreli testler (`@Test(arguments:)`) her tablo satırını ayrı raporlar; `#expect` hata iletileri; etiketler; Linux'ta da çalışır | İki çatı bir arada; ekip ikisini de bilmeli |

## Karar

- SwiftPM paketlerindeki (`Packages/*`, `Tools/*`) **birim, sözleşme ve entegrasyon testleri Swift Testing** ile yazılır (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`).
- **XCTest** yalnızca kendi API'sini gerektiren yerlerde kalır: XCUITest ile kritik UI akışları ([[sdd#21.4 Entegrasyon ve UI testleri]]) ve `XCTMetric` ile performans testleri ([[sdd#21.5 Performans testleri]], `Tests/Perf/`).
- Tablo ve fikstür güdümlü testler parametreli test olarak yazılır; her geçiş ya da fikstür ayrı bir test durumudur.
- Paylaşılan dış kaynağa dokunan testler (test anahtarlığı, geçici dizindeki soket, PTY) sıralı çalışacak biçimde işaretlenir (`.serialized`).
- Test hedefleri `{Modül}Tests` adını alır; göç testlerinin adı `Migration` içerir, böylece `swift test --filter Migration` süzgeci çalışır.

## Sonuçlar

- Kalite kapısı komutları değişmez: `swift test --package-path …` iki çatının testlerini de koşturur.
- `KovanCore` testleri Linux'ta da koşabilir ([[sdd#20.2 Bağımlılık kuralları]]).
- Görsel anlık görüntü testleri (swift-snapshot-testing) Swift Testing ile yazılır; kitaplığın o günkü sürümü bunu kararlı desteklemiyorsa XCTest'e düşülür. Seçim `F1-UI-01` iskeletinde doğrulanır ve [[app-map]] notuna yazılır.
- [[sdd#21.1 Birim testleri]] bölümüne çatı satırı eklendi.

## İlişkiler
- [[methodology#Testing Conventions]] · [[workspace-map#CI / CD]]
- [[sdd#21. Test stratejisi]]
- [[project-overview#Açık kararlar (ADR adayları)]] · [[methodology#Architecture Decisions]]
