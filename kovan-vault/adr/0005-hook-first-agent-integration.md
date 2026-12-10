---
title: "ADR-0005 — Ajan entegrasyonu: hook öncelikli, çıktı ayrıştırma son çare"
type: adr
project: integration
domains: [agent-adapters, session-state]
status: accepted
updated: 2026-12-08
description: Ajan durumu öncelikle CLI'ların resmi hook mekanizmalarından alınır; terminal çıktısını yorumlamak yalnızca yedek sinyaldir.
aliases: [ADR-005]
tags: [type/adr, project/integration, domain/agent-adapters]
related: ["[[sdd#ADR-005 — Ajan entegrasyonu: hook öncelikli, çıktı ayrıştırma son çare]]", "[[domain-agent-adapters]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0005 — Ajan entegrasyonu: hook öncelikli, çıktı ayrıştırma son çare

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-005 — Ajan entegrasyonu: hook öncelikli, çıktı ayrıştırma son çare]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Kovan her oturumun durumunu (çalışıyor, onay bekliyor, girdi bekliyor, bitti) göstermek zorundadır. Bu bilgi ya ajan CLI'larının hook'larından ya da terminal çıktısının yorumlanmasından gelebilir.

## Seçenekler

- **Resmi hook'lar** — yapılandırılmış JSON verir.
- **Ekran çıktısını ayrıştırma ("ekran kazıma")** — çıktı sürümden sürüme değişir, kırılgandır.

## Karar

Ajan durumu öncelikle CLI'ların resmi **hook** mekanizmalarından alınır. Terminal çıktısını yorumlamak yalnızca yedek sinyaldir.

## Sonuçlar

- Sinyal önceliği hook > OSC > sezgiseldir — [[sdd#12.2 Kurallar]].
- Her CLI için adaptör hook kurar; kurulum idempotent ve geri alınabilirdir — [[integration-map#Hook Installation]].
- Hook yükleri sürüme bağlıdır; sözleşme fikstürleri ve gece çalışan sürüm kayması işi gerekir — [[sdd#21.3 Adaptör sözleşme testleri]].
- Hook'u olmayan CLI'lar generic adaptörle, yalnızca terminal sinyalleriyle izlenir — [[sdd#10.6 Generic adaptör]].

## İlişkiler
- [[domain-agent-adapters]] · [[domain-session-state]] · [[integration-map]]
- [[0006-unix-socket-jsonl-ipc]]
- [[methodology#Architecture Decisions]]
