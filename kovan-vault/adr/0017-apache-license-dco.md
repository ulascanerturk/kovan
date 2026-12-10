---
title: "ADR-0017 — Lisans: Apache-2.0, katkılar DCO ile"
type: adr
project: workspace
domains: [security]
status: accepted
updated: 2026-12-10
description: "Kovan GitHub'da Apache-2.0 lisansıyla açık kaynak yayımlanır; katkılar CLA yerine DCO 1.1 (Signed-off-by) ile kabul edilir. Kökte LICENSE ve NOTICE; üçüncü taraf lisansları NOTICE'ta ve uygulama paketinde; 'Kovan' adı ve logosu lisansa dahil değil. Yeni bağımlılıklar Apache-2.0 ile uyumlu olmalı."
aliases: [Lisans kararı, Apache-2.0, DCO]
tags: [type/adr, project/workspace, domain/security]
related: ["[[ROADMAP#^f2-ops-01]]", "[[ROADMAP#^f2-ops-05]]", "[[0007-developer-id-distribution]]", "[[sdd#22. Derleme, dağıtım ve güncelleme]]", "[[workspace-map#Signing & Distribution]]", "[[methodology#Architecture Decisions]]", "[[HOME]]"]
---
# ADR-0017 — Lisans: Apache-2.0, katkılar DCO ile

**Durum:** kabul edildi · **Karar veren:** lead (2026-12-09, yol haritası yeniden düzenlemesi) · **Yazıya dökülme:** 2026-12-10 — [[ROADMAP#^f2-ops-01]]

## Bağlam
Yol haritası yayını öne aldı: MVP kabulünden sonra imzalı, notarize bir açık beta ve GitHub'da genel bir depo ([[ROADMAP#Faz 2 — Yayın kapısı ve açık beta (0.x)]]). Depo açılmadan ve README yazılmadan önce lisans ve katkı kuralı belli olmalı ([[ROADMAP#^f2-ops-05]]).

Durum (2026-12-10):
- Kodun tamamı lead'e ait; dışarıdan katkı alınmadı. Lisans seçmek serbest.
- Üçüncü taraf bileşenler: SwiftTerm 1.99.6 (MIT) ve GRDB.swift 7.12.1 (MIT) SwiftPM ile çekiliyor, kaynağa gömülü değil. Uygulama paketinde Inter ve JetBrains Mono yazı tipleri var (SIL OFL-1.1; lisans metinleri `Packages/KovanUI/Sources/KovanUI/Resources/Fonts/` içinde). Planlanan Sparkle 2 de MIT.
- İleride bir iOS uygulaması `KovanCore`'u kullanabilir ve App Store'da yayımlanabilir ([[ROADMAP#^f6-ui-01]]). Gelir modeli açık bir soru: Mac uygulaması açık kaynak, iOS uygulaması ve aktarıcı ücretli olabilir ([[ROADMAP#Faz 6 — Uzaktan erişim ve iOS (v2)]]).

## Seçenekler
| Seçenek | Artı | Eksi |
|---|---|---|
| **Apache-2.0** | Açık patent izni ve patent misillemesi maddesi; App Store ile uyumlu; şirketlerin katkı vermesi kolay; open-core'u kapatmaz | Değişiklik bildirimi (§4b) ve NOTICE yükümlülüğü biraz iş çıkarır |
| MIT | En kısa ve yaygın | Patent izni yok |
| GPL-3.0 / AGPL | Türevler açık kalır | App Store dağıtımıyla bağdaşmaz; iOS ve open-core yolunu kapatır; kurumsal katkıyı caydırır |
| MPL-2.0 | Dosya düzeyinde copyleft | Swift ekosisteminde az; kazancı belirsiz |

Katkı için: **DCO** (Developer Certificate of Origin) katkıcının hakkını her commit'te beyan ettirir ve imza süreci gerektirmez. **CLA** yeniden lisanslama hakkı verir ama katkıyı yavaşlatır ve hukuki bir belge yönetmeyi gerektirir.

## Karar
- **Lisans:** bütün depo Apache License 2.0 altındadır (`SPDX-License-Identifier: Apache-2.0`).
- **Katkı:** DCO 1.1. Her commit `Signed-off-by: Ad Soyad <e-posta>` taşır (`git commit -s`). CLA yoktur. Yapay zekâ desteğiyle yazılan bir değişikliği, onu gönderen insan imzalar ve DCO'yu o beyan eder. Uzak depoda DCO denetimi CI'da yapılır ([[ROADMAP#^f2-ops-05]]).
- **Dosyalar** (depo açılırken, [[ROADMAP#^f2-ops-05]]):
  - Kökte `LICENSE` (Apache-2.0 tam metni) ve `NOTICE`: telif satırı ve üçüncü taraf bileşenlerin listesi, lisanslarıyla.
  - Kaynak dosyalarına lisans başlığı eklenmez; kök `LICENSE` yeterlidir.
- **Üçüncü taraf lisansları:** `NOTICE`'ta listelenir. Uygulama paketinde bir "Teşekkürler" metni olarak gelir (MIT ve OFL lisans metnini dağıtımla birlikte ister). Yazı tiplerinin OFL metinleri zaten paketin kaynaklarında.
- **Ad ve logo:** Apache-2.0 §6 marka hakkı vermez. "Kovan" adı, logosu ve uygulama ikonu lisansa dahil değildir. Çatallar kendi adlarını ve ikonlarını kullanır. Kısa bir marka notu README'de yer alır ([[ROADMAP#^f2-ops-05]]).
- **Bağımlılık kuralı:** yeni bir üçüncü taraf bağımlılık ya da gömülü varlık Apache-2.0 ile uyumlu bir lisans taşımalıdır.
  - Kabul: MIT, BSD-2/3, Apache-2.0, ISC, Zlib; yazı tipi ve görseller için OFL-1.1 ve CC-BY.
  - Kabul değil: GPL, LGPL (statik bağlama), AGPL, SSPL, lisanssız ya da "yalnızca kişisel kullanım" varlıklar.
  - Yeni bağımlılık zaten ADR gerektiriyor; o ADR lisansı da belirtir ([[methodology]]).

## Sonuçlar
- Kovan'ın kaynağı herkes tarafından kullanılabilir, değiştirilebilir ve dağıtılabilir; patent izni açıktır.
- iOS uygulaması `KovanCore`'u App Store'da kullanabilir. Gelir modeli kararı (open-core) bu lisansla açık kalır.
- Yeniden lisanslama, katkı alındıktan sonra her katkıcının onayını gerektirir (CLA yok); bu bilinçli bir tercihtir.
- [[0007-developer-id-distribution]] dağıtım sırasıyla birlikte güncellendi: ana kanal notarize DMG + Sparkle, önce kendi Homebrew tap'i.
- Depo açılmadan önce geçmiş denetimi ([[ROADMAP#^f2-ops-02]]) yapılır: Apache-2.0 bütün geçmişi kapsar ve açılan geçmiş geri alınamaz.

## İlişkiler
- [[ROADMAP#^f2-ops-01]] · [[ROADMAP#^f2-ops-05]] · [[0007-developer-id-distribution]]
- [[sdd#22. Derleme, dağıtım ve güncelleme]] · [[workspace-map#Signing & Distribution]] · [[methodology#Architecture Decisions]]
