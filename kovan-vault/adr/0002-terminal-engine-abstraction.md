---
title: "ADR-0002 — Terminal motoru: soyutlama + iki aday"
type: adr
project: terminal
domains: [terminal-core]
status: accepted
updated: 2026-12-08
description: Terminal motoru `TerminalEngine` protokolü arkasındadır; MVP'de SwiftTerm, ölçütler karşılanmazsa libghostty. Ölçümle doğrulandı (F0-TERM-01, M4 Pro); temel M2 doğrulaması açık.
aliases: [ADR-002]
tags: [type/adr, project/terminal, domain/terminal-core]
related: ["[[sdd#ADR-002 — Terminal motoru: soyutlama + iki aday]]", "[[terminal-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0002 — Terminal motoru: soyutlama + iki aday

**Durum:** kabul edildi — ölçümle doğrulandı (Q5 kapandı, 2026-12-08) · **Kaynak:** [[sdd#ADR-002 — Terminal motoru: soyutlama + iki aday]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Emülasyon ve render motoru ürünün gecikme, verim ve enerji hedeflerini (NFR-01, NFR-04, NFR-06 — [[sdd#4.2 Fonksiyonel olmayan gereksinimler]]) doğrudan belirler. İki aday var ve hangisinin hedefleri karşıladığı ölçülmeden bilinmiyor; bu yüzden motor değiştirilebilir olmalı.

## Seçenekler

| Ölçüt | libghostty (Ghostty çekirdeği) | SwiftTerm |
|---|---|---|
| Dil | Zig çekirdek, C API | Saf Swift |
| Render | Metal (macOS), GPU hızlandırmalı | CoreText; isteğe bağlı Metal |
| Doğruluk / performans | Çok yüksek | İyi |
| API kararlılığı | Henüz kararlı değil | Kararlı, SPM paketi |
| Entegrasyon maliyeti | Yüksek (Zig derleme zinciri ya da önceden derlenmiş XCFramework) | Düşük |
| OSC özelleştirme | C geri çağrıları | Swift delegate |

## Karar

- Motor `TerminalEngine` protokolü arkasındadır; sözleşmenin metni SDD'dedir (yukarıdaki kaynak bölüm).
- **MVP'de SwiftTerm** kullanılır (hız ve risk).
- **libghostty spike'ı:** NFR-01/04/06 ölçütlerinde SwiftTerm yetersiz kalırsa geçiş yapılır.
- **Kural:** UI katmanı hiçbir zaman motorun somut tipine bağımlı olmaz.

## Sonuçlar

- `import SwiftTerm` yalnızca motor uyarlayıcısında bulunur; kalite kapısı bunu denetler — [[terminal-map#Engine Adapters]].
- Motor değişimi ya da üçüncü bir motor yeni bir ADR ister.
- Sözleşmenin biçimi [[0012-engine-provides-surface]] ile güncellendi: yüzey ve klavye motorun içindedir.

## Doğrulama sonucu (F0-TERM-01)

SwiftTerm 1.99.6, Metal renderer, kendi PTY okuyucumuz; Apple M4 Pro, 125 × 40 hücre. Ayrıntı ve koşullar: [[2026-12-08-feat-f0-term-01-swiftterm-spike]].

| Gereksinim | Hedef | Ölçülen | Sonuç |
|---|---|---|---|
| NFR-06 — `cat` 100 MB | < 1,5 sn (temel M2) | ASCII 0,68–0,70 sn · renkli 0,93–1,09 sn · UTF-8 1,11–1,20 sn | karşılandı (M4 Pro) |
| NFR-01 — tuş → kare, 120 Hz | p95 < 8 ms | normal yazım p95 1,1–2,9 ms · hızlı tekrar 9,2 ms, anında kareyle 1,3 ms | karşılandı (anında kare ile) |
| NFR-07 — boşta CPU | ≈ %0 | görünür %0,20 · simge durumunda %0,005 | karşılandı |
| NFR-05 — oturum başına bellek | < 25 MB | ≈ 11 MB (10 000 satır, yalnızca motor tamponları) | karşılandı |

- **Karar:** SwiftTerm ile devam. libghostty denemesi ([[ROADMAP#^f0-term-02]]) ertelendi; yalnızca ölçütler hedef donanımda ya da NFR-04 ölçek testinde karşılanmazsa yapılır.
- **Açık:** temel M2'de NFR-06 (renkli ve UTF-8 iş yükleri sınıra yaklaşabilir); NFR-04 (50 oturum) ölçülmedi; ölçülen kare zamanı GPU tamamlanmasıdır, ekrandaki tarama değil.

## İlişkiler
- [[terminal-map#Engine Abstraction]] · [[domain-terminal-core]]
- [[sdd#25.2 Açık sorular (Faz 0'da kapatılacak)]] — Q5
- [[methodology#Architecture Decisions]]
