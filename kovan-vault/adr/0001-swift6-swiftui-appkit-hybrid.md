---
title: "ADR-0001 — Dil ve UI çatısı: Swift 6 + SwiftUI/AppKit hibrit"
type: adr
project: app
domains: [window-layout, terminal-core]
status: accepted
updated: 2026-12-08
description: Uygulama Swift 6 (strict concurrency) ile yazılır; pencere kromu SwiftUI, terminal yüzeyi ve odak/klavye yönetimi AppKit.
aliases: [ADR-001]
tags: [type/adr, project/app]
related: ["[[sdd#ADR-001 — Dil ve UI çatısı: Swift 6 + SwiftUI/AppKit hibrit]]", "[[app-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0001 — Dil ve UI çatısı: Swift 6 + SwiftUI/AppKit hibrit

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-001 — Dil ve UI çatısı: Swift 6 + SwiftUI/AppKit hibrit]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Terminal yüzeyi düşük seviyeli klavye girdisi (IME, `NSTextInputClient`), Metal katmanı ve hassas odak yönetimi ister; bunlar AppKit'te olgundur. Arayüzün geri kalanı (sidebar satırları, inspector, palet, ayarlar) hızlı geliştirilebilir olmalıdır.

## Seçenekler

SDD ayrı bir seçenek karşılaştırması kaydetmiyor; karar gerekçesiyle birlikte verilmiş.

## Karar

- Uygulama **Swift 6** (strict concurrency) ile yazılır.
- Pencere iskeleti, sidebar, inspector, palet ve ayarlar **SwiftUI** ile; terminal yüzeyi ve odak/klavye yönetimi **AppKit (`NSView`)** ile yapılır.

## Sonuçlar

- SwiftUI ↔ AppKit köprüsü `NSViewRepresentable` ile kurulur.
- Pencere `NSWindow` + `NSSplitViewController` (sidebar / içerik / inspector) üzerinde SwiftUI barındırır — [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]].
- Sidebar ağacı `NSOutlineView` + SwiftUI satırlarıdır — [[sdd#15.2 Sidebar uygulaması]].
- Strict concurrency kuralları [[0008-unidirectional-data-flow]] ile birlikte uygulanır.

## İlişkiler
- [[app-map#Stack]] · [[app-map#AppKit Bridges]]
- [[domain-window-layout]] · [[domain-terminal-core]]
- [[methodology#Architecture Decisions]]
