---
title: "ADR-0006 — IPC: Unix domain socket + JSON Lines"
type: adr
project: integration
domains: [event-bridge]
status: accepted
updated: 2026-12-09
description: "`kovan-hook` ile ana uygulama Unix domain socket üzerinden, satır başına bir JSON nesnesiyle konuşur; XPC ve HTTP localhost reddedildi."
aliases: [ADR-006]
tags: [type/adr, project/integration, domain/event-bridge]
related: ["[[sdd#ADR-006 — IPC: Unix domain socket + JSON Lines]]", "[[domain-event-bridge]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0006 — IPC: Unix domain socket + JSON Lines

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-006 — IPC: Unix domain socket + JSON Lines]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Ajan CLI'ları hook olarak `kovan-hook` yardımcı ikilisini çağırır; ikili olayı ana uygulamaya iletmek zorundadır. Çağıran süreç uygulama paketinin dışındadır ve çağrı ajanın sıcak yolundadır.

## Seçenekler

- **Unix domain socket + JSON Lines**
- **XPC** — yardımcı ikilinin her ajan tarafından çağrılması ve paket dışı süreçlerden bağlantı açısından karmaşık.
- **HTTP localhost** — port çakışması, gereksiz saldırı yüzeyi.

## Karar

`kovan-hook` → ana uygulama iletişimi `~/Library/Application Support/Kovan/run/kovan.sock` üzerinden, satır başına bir JSON nesnesiyle yapılır.

## Sonuçlar

- Mesaj şeması sürümlüdür (v1) ve kırıcı değişiklik sayılır — [[sdd#11.3 Mesaj şeması (JSON Lines, sürüm 1)]].
- Soket 0600 izinlidir; her mesaj oturum belirteci ve süreç ağacı doğrulamasından geçer — [[sdd#11.4 Sunucu (EventBridge)]].
- `kovan-hook` yalnızca mesaj şemasına bağımlıdır; süre bütçesi ve çıkış kodu kuralları [[sdd#11.1 Tasarım ilkeleri]] bölümündedir.

## İlişkiler
- [[domain-event-bridge]] · [[integration-map]] · [[domain-security]]
- [[0005-hook-first-agent-integration]]
- [[methodology#Architecture Decisions]]

> [!note] Uygulama notu (2026-12-09)
> Soket yolu 103 baytı aşarsa soket kullanıcının özel geçici dizininde, veri klasörünün yolundan türetilen adla açılır (`DataLocation.socketURL`, `App/AppDelegate.swift`). Ayrıntı: [[2026-12-09-fix-uzun-soket-yolu]].
