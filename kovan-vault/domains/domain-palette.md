---
title: Komut paleti
type: domain
project: shared
domains: [palette]
status: active
updated: 2026-12-11
description: ⌘K paleti — kapsamlar, bulanık eşleştirme ve sıralama, model + hesap çaprazı, eylemler.
aliases: [⌘K, Palet]
tags: [type/domain, domain/palette]
related: ["[[sdd#16. Komut paleti (⌘K)]]", "[[schema]]", "[[HOME]]"]
---
# Komut paleti

⌘K paleti, klavyeden ayrılmadan terminal, model ve hesap arasında geçiş yapmanın yoludur. Tek bir arama kutusunda oturumlar, modeller (hesap çaprazıyla), hesaplar ve komutlar listelenir; ⌘⇧M ve ⌘⇧A paleti doğrudan ilgili kapsamda açar.

## Tasarım
- Kaynak: [[sdd#16. Komut paleti (⌘K)]] — kapsamlar [[sdd#16.1 Kapsamlar]], eşleştirme [[sdd#16.2 İndeks ve eşleştirme]], eylemler [[sdd#16.3 Eylemler]]
- Gereksinimler: FR-13; H1; US-05 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- Görsel kaynak: [[ui-design]] (komut paleti maketi)
- İlgili alanlar: [[domain-accounts]] · [[domain-window-layout]] · [[domain-settings]] · [[domain-session-state]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

İndeks çalışma zamanında store'lardan ve model kataloğundan kurulur.

## İş kuralları
- Kapsamlar: `Tümü`, `Terminaller`, `Dosyalar`, `Modeller`, `Hesaplar`, `Komutlar`; ⇥ ile değişir.
- ⌘⇧M paleti model kapsamında, ⌘⇧A hesap kapsamında açar ve üstte hedef sekmeyi gösterir.
- Öğe türleri: `SessionItem`, `EditorItem`, `ModelItem(model, account)`, `AccountItem`, `CommandItem`.
- Açık dosyalar ([[ROADMAP#^f3-ui-10]]): bütün gruplardaki düzenleyici sekmeleri; ⏎ sekmeyi öne getirir, başka gruptaki dosya sekme şeridini o gruba geçirir — [[domain-window-layout]].
- Eşleştirme alt dizi (subsequence) tabanlı bulanık eşleştirmedir: kelime başı ve ardışık karakter artı, boşluk eksi puan; Türkçe karakterler katlanır.
- Sıralama: puan → son kullanım (MRU) → bağlam uygunluğu (model kapsamında hedef sekmenin sağlayıcısındaki modeller önce).
- Model + hesap çaprazı: "sonnet" araması, Sonnet'i sunan her hesap için ayrı satır üretir ("Şirket ile", "Kişisel ile").
- Eylemler: ⏎ hedef sekmeye uygula, ⌥⏎ yeni sekmede aç, ⌘⏎ yeni bölmede aç, esc kapat.
- Model satırı, uygulanacak değiştirme stratejisini açıkça yazar — [[domain-accounts]].
- Performans: 1.000 öğede tuş başına < 2 ms.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | `CommandPalette` görünümü, öğe indeksi, bulanık eşleştirici, MRU, kapsam ve eylem tuşları | [[sdd#16.2 İndeks ve eşleştirme]] |
| Core | — | — |
| Terminal | — | — |
| Integration | Model kataloğu ve adaptörün `modelSwitchStrategy` bilgisi palet satırlarına kaynak olur | [[sdd#14.3 Değiştirme semantiği]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | eşleştirici; terminaller, açık dosyalar, komutlar, modeller ve hesaplar | [[app-map#Command Palette]] · `Palette/PaletteSources.swift` |
| Core | — | [[core-map]] |
| Terminal | — | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [ ] [REVIEW NEEDED] MVP'de (Faz 1) palet yalnızca terminaller + modeller kapsamını içeriyor; hesap ve komut kapsamlarının fazı yol haritasında açık yazılmamış — [[sdd#24. Yol haritası]].
- [ ] [REVIEW NEEDED] MRU sırasının kalıcı olup olmadığı ve nerede tutulacağı belirtilmemiş.
- [ ] [REVIEW NEEDED] `Komutlar` kapsamındaki komut listesi tasarımda tanımlı değil.
- [x] Eşleştirici UI'sız saf mantık olarak `KovanUI` içinde (`PaletteMatcher`); `swift test` ile sınanıyor, Linux koşusu gerekirse `KovanCore`'a taşınabilir.

## Son değişiklikler
- 2026-12-11 [[2026-12-11-feat-window-layout-yan-yana-sekmeler]] — palet komutları "Yan yana böl", "Alt alta böl", "Bölmeyi kapat"; [[2026-12-11-feat-window-layout-panel-gizle-goster]] — "Kenar çubuğunu göster ya da gizle"
- 2026-12-10 [[2026-12-10-feat-palette-acik-dosyalar]] — açık düzenleyici dosyaları palette: "Dosyaya geç" bölümü ve "Dosyalar" kapsamı
- 2026-12-09 [[2026-12-09-feat-palet-komutlari-ve-baglam-menusu]] — yeni komutlar: yeni ajan, hesaplar, yeniden başlat, sıradaki bekleyen
- 2026-12-09 [[2026-12-09-feat-model-ve-hesap-degistirme]] — modeller ve hesaplar kapsamı, ⌥⏎ ile yeni sekme
- 2026-12-08 [[2026-12-08-feat-f1-ui-07-palet-ve-composer]] — palet: eşleştirici, terminaller ve komutlar, kaplama sunumu
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
