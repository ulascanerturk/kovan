---
title: "ADR-0008 — Mimari desen: tek yönlü veri akışı + @Observable store'lar"
type: adr
project: app
domains: [session-state, window-layout]
status: accepted
updated: 2026-12-08
description: Store'lar `@MainActor @Observable` sınıflardır, yan etkiler `actor` servislerdedir; UI yalnızca store'ları okur ve niyetleri store metotlarına iletir.
aliases: [ADR-008]
tags: [type/adr, project/app]
related: ["[[sdd#ADR-008 — Mimari desen]]", "[[app-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0008 — Mimari desen: tek yönlü veri akışı + @Observable store'lar

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-008 — Mimari desen]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Durum birçok kaynaktan değişir (PTY çıktısı, hook olayları, kullanıcı niyetleri) ve Swift 6 strict concurrency altında yarışsız kalmalıdır.

## Seçenekler

SDD ayrı bir seçenek karşılaştırması kaydetmiyor.

## Karar

- Store'lar `@MainActor @Observable` sınıflardır.
- Yan etkiler `actor` tabanlı servislerdedir (PTY, EventBridge, Persistence).
- UI yalnızca store'ları okur; niyetleri (intent) store metotlarına iletir.

## Sonuçlar

- Store API'sinin özeti [[sdd#20.3 Store'lar (özet API)]] bölümündedir.
- Store'ların ve uygulama katmanı servislerinin hangi pakette durduğu [[0009-stores-in-kovanui]] ile belirlendi.
- `@unchecked Sendable` yalnızca gerekçeli yorumla kullanılır — [[sdd#20.4 Kodlama standartları]].

## İlişkiler
- [[app-map#Stores & Services]] · [[domain-session-state]] · [[domain-window-layout]]
- [[0001-swift6-swiftui-appkit-hybrid]]
- [[methodology#Architecture Decisions]]
