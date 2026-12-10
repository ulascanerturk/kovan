---
title: "ADR-0003 — Kalıcılık: SQLite (GRDB.swift)"
type: adr
project: core
domains: [session-state, window-layout, accounts]
status: accepted
updated: 2026-12-08
description: Çalışma alanı, gruplar, oturum meta verisi, hesap profillerinin gizli olmayan alanları ve olay geçmişi SQLite'ta tutulur; erişim GRDB.swift ile.
aliases: [ADR-003]
tags: [type/adr, project/core]
related: ["[[sdd#ADR-003 — Kalıcılık: SQLite (GRDB.swift)]]", "[[schema]]", "[[core-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0003 — Kalıcılık: SQLite (GRDB.swift)

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-003 — Kalıcılık: SQLite (GRDB.swift)]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Kovan'ın kalıcı verisi ilişkiseldir (grup → oturum → olay), şeması sürümler arasında değişecektir ve uygulama çalışırken eşzamanlı okunur.

## Seçenekler

- **SQLite + GRDB.swift** — ilişkisel yapı, göç (migration) desteği, WAL ile eşzamanlı okuma, tek dosya yedeklenebilirlik.
- **Core Data / SwiftData** — SDD'ye göre şema ve sorgu kontrolü daha kapalı.

## Karar

Çalışma alanı, gruplar, oturum meta verisi, hesap profilleri (gizli olmayan alanlar) ve olay geçmişi SQLite'ta tutulur; erişim GRDB.swift ile yapılır.

## Sonuçlar

- Şema sürümlü `DatabaseMigrator` göçleriyle değişir; tablolar ve kurallar [[sdd#8.2 Veritabanı şeması (v1)]] ve [[schema]] notundadır.
- Gizli anahtarlar veritabanına girmez — [[0004-keychain-secrets]].
- GRDB.swift üçüncü taraf bağımlılıktır; yalnızca `KovanPersistence` içe aktarır — [[workspace-map#Package Graph]].

## İlişkiler
- [[schema]] · [[core-map]] · [[sdd#8. Kalıcılık ve veri depolama]]
- [[methodology#Architecture Decisions]]
