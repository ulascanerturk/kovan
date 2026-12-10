---
title: "ADR-0011 — Doküman konumu: Docs/ yerine kovan-vault/"
type: adr
project: workspace
domains: []
status: accepted
updated: 2026-12-10
description: Proje dokümanları tasarımdaki `Docs/` klasörü yerine `kovan-vault/` Obsidian kasasında durur; SDD `kovan-vault/sdd.md`, ADR'ler `kovan-vault/adr/`.
aliases: [Doküman konumu kararı]
tags: [type/adr, project/workspace]
related: ["[[sdd#20.1 Depo düzeni]]", "[[workspace-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0011 — Doküman konumu: Docs/ yerine kovan-vault/

**Durum:** kabul edildi (2026-12-08) · **İş paketi:** [[ROADMAP#^f0-ops-02]]

## Bağlam

[[sdd#20.1 Depo düzeni]] dokümanları `Docs/` altına koyuyordu (`Docs/SDD.md`, `Docs/adr/`). Depo AI destekli geliştirme için kurulurken bütün dokümanlar bağlantılı bir Obsidian kasasına (`kovan-vault/`) yerleştirildi: her notun frontmatter'ı, wikilink'leri ve kararlı çapaları var; ajanlar kasa yardımcısıyla dosyanın tamamı yerine tek bölüm okuyor. Bu, tasarımdaki düzenden sapmadır ve kayda geçmelidir.

## Seçenekler

- **`Docs/` (tasarımdaki düzen)** — yaygın alışkanlık; ama iki doküman ağacı (kasa + `Docs/`) kopyaların ayrışmasına yol açar.
- **`kovan-vault/` (tek kaynak)** — bağlantı grafiği, denetlenebilir bütünlük (`vault.py check`), ajanlar için ucuz okuma.

## Karar

Proje dokümanlarının tek yeri `kovan-vault/` kasasıdır:

| Tasarımdaki yol | Yeni yer |
|---|---|
| `Docs/SDD.md` | `kovan-vault/sdd.md` ([[sdd]]) |
| `Docs/adr/` | `kovan-vault/adr/` (`NNNN-slug.md`) |

`Docs/` klasörü oluşturulmaz. Kasa dışında kalanlar: yerel geliştirme araçlarının kendi dosyaları, alt projelerdeki çatı üretimi `README.md` dosyaları ve koddaki DocC yorumları.

## Sonuçlar

- [[sdd#20.1 Depo düzeni]] ağacı güncellendi.
- Depo kökündeki orijinal `Kovan-Yazilim-Tasarim-Dokumani.md` kaldırıldı; kasa kopyası ([[sdd]]) tek doğruluk kaynağıdır. Özgün metin git geçmişinde duruyor (`5797d57`).
- Kasa dışına yazılan her Markdown dokümanı bu karara aykırıdır; kural [[methodology]] notunda yazılı.

## İlişkiler
- [[workspace-map#Repository Layout]] · [[methodology]]
- [[project-overview#Açık kararlar (ADR adayları)]] · [[methodology#Architecture Decisions]]
