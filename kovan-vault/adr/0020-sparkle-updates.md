---
title: "ADR-0020 — Güncellemeler: Sparkle 2.10.1, GitHub Pages'te EdDSA imzalı appcast"
type: adr
project: app
domains: [security, settings]
status: accepted
updated: 2026-12-10
description: "Kovan güncellemeleri Sparkle 2.10.1 ile alır (ilk ikili üçüncü taraf bağımlılık, MIT). Appcast GitHub Pages'te, DMG'ler GitHub Releases'ta; kararlı ve beta tek appcast'te kanal etiketiyle. Güncelleyici yalnızca paketlenmiş, demo olmayan ve besleme ile genel anahtarı tanımlı bir derlemede başlar. Otomatik denetim Sparkle'ın izin sorusuyla, menüden kapatılabilir; sistem profili gönderilmez."
aliases: [Sparkle kararı, Güncelleme kararı]
tags: [type/adr, project/app, domain/security, domain/settings]
related: ["[[ROADMAP#^f2-ops-04]]", "[[0007-developer-id-distribution]]", "[[0017-apache-license-dco]]", "[[0019-release-from-swiftpm-build]]", "[[release-signing]]", "[[workspace-map#Updates]]", "[[domain-security]]", "[[HOME]]"]
---
# ADR-0020 — Güncellemeler: Sparkle 2.10.1, GitHub Pages'te EdDSA imzalı appcast

**Durum:** kabul edildi (lead, 2026-12-10) · **Paket:** [[ROADMAP#^f2-ops-04]] · **Runbook:** [[release-signing]]

## Bağlam
[[0007-developer-id-distribution]] güncellemeleri Sparkle 2 ve EdDSA imzalı appcast ile yapmayı kararlaştırdı. Güncelleme denetimi Kovan'ın kendi başına yaptığı tek ağ çağrısıdır ve kapatılabilir olmalıdır ([[domain-security#İş kuralları]]). Yeni bir üçüncü taraf bağımlılık ADR gerektirir ve lisansını belirtir ([[0017-apache-license-dco]]).

## Karar
- **Bağımlılık:**
  - `sparkle-project/Sparkle` `exact: "2.10.1"` (2026-10-25), kök `Package.swift`'te yalnızca `Kovan` uygulama hedefine.
  - Paket, ikili XCFramework'ü SHA-256 ile sabitler.
  - Lisans MIT; içindeki bileşenler BSD ve benzeri izin verici lisanslar. Lisans metni `Acknowledgements.txt`'ye girer.
  - Sürüm araçları (`generate_keys`, `generate_appcast`) aynı sürümün `tar.xz`'inden, SHA-256 doğrulanarak `build/sparkle-tools/`'a indirilir (`scripts/appcast.sh`).
- **Barınma** (lead): appcast GitHub Pages'te, sabit adresle; DMG'ler GitHub Releases'ta. Kararlı ve beta sürümler tek appcast'te durur; beta öğeleri `<sparkle:channel>beta</sparkle:channel>` taşır. Etiketinde ön sürüm kısmı olan sürümler (`v0.2.0-beta.1`) beta kanalına girer.
- **İmza:** her güncelleme EdDSA ile imzalanır. Özel anahtar lead'in login Keychain'inde (`generate_keys`) ve CI sırrında; genel anahtar `scripts/update-feed.json`'da (gizli değil). `scripts/appcast.sh` imzasız bir öğe içeren appcast'i reddeder; `generate_appcast`, uygulamada genel anahtar yoksa sessizce imzasız üretir.
- **Uygulamada** (`App/Updates.swift`):
  - **Başlama koşulları:** güncelleyici (`SPUStandardUpdaterController`) yalnızca paketlenmiş, demo olmayan ve Info.plist'inde https besleme ile genel anahtar bulunan bir derlemede başlar. Geliştirme, demo ve yapılandırmasız derlemeler ağa çıkmaz.
  - **Otomatik denetim** (lead): Sparkle'ın varsayılanı. İkinci açılışta kullanıcıya bir kez sorulur; cevaba kadar ağ çağrısı yok.
  - **Kovan menüsü:** "Güncellemeleri Denetle…", "Güncellemeleri Otomatik Denetle" (Sparkle'ın kendi ayarı) ve "Beta Sürümlerini Al" (`updates.betaChannel`, varsayılan kapalı).
  - `SUEnableSystemProfiling = false`: sistem bilgisi gönderilmez.
- **İmza zinciri** ([[0019-release-from-swiftpm-build]]):
  - Sırası: Sparkle'ın `Installer.xpc`, `Downloader.xpc` (entitlements korunur), `Autoupdate`, `Updater.app`, framework; sonra `kovan-hook` ve uygulama.
  - Gerçek sürüm, besleme ve anahtar tanımlı değilse durur; bilinçli istisna `--no-updates`.
  - Ad-hoc imzalı yerel ve kuru çalıştırma paketleri Hardened Runtime'ı korur, ama kitaplık doğrulamasını `scripts/adhoc.entitlements` ile gevşetir. Ad-hoc bir süreç ad-hoc gömülü bir framework'ü başka türlü yükleyemez. Developer ID sürümü istisnasızdır ve betik bunu denetler.
- **Xcode projesi** değişmedi: `App/` kodu `#if canImport(Sparkle)` ile korunur, Xcode geliştirme derlemesinde güncelleyici olmaz.

## Güncelleme (2026-12-10) — besleme adresi
Lead kararı: appcast, lead'in var olan kişisel sitesinde Kovan'ın proje sayfasının altında durur: `https://ulascanerturk.github.io/projeler/kovan/appcast.xml`. O site ayrı bir depodur (`ulascanerturk/ulascanerturk.github.io`, Astro, kendi iş akışıyla yayımlanır); appcast oraya statik dosya olarak (`public/projeler/kovan/appcast.xml`) girer. Her sürümde appcast o depoda güncellenir. Genel anahtar `scripts/update-feed.json`'da.

## Güncelleme (2026-12-10) — sürüm notları
Lead isteği: güncelleme penceresi ne geldiğini söylesin. Her sürümün notu tek bir dosyadadır: `packaging/release-notes/<sürüm>.md` (İngilizce, Markdown, kısa: `**New**` / `**Fixed**` ve `- ` maddeleri; başlık ve iç içe liste yok, düz metin olarak çizilse de okunur kalsın diye).
- `scripts/appcast.sh` notu `generate_appcast --embed-release-notes` ile öğenin içine gömer (`<description sparkle:format="markdown">`). Notlar ayrı bir adresten indirilmez; güncelleme denetimi tek ağ isteği olarak kalır.
- Notu olmayan bir sürüm çıkmaz: `scripts/release.sh` (kuru çalıştırma da) ve `scripts/appcast.sh` dosya yoksa durur; bilerek notsuz bir appcast yalnızca `appcast.sh --no-release-notes` ile.
- GitHub Release metni aynı dosyadan ve sabit kurulum bölümünden oluşur — [[release-signing#2. Sürüm]].
- İmza DMG'yi kapsar, appcast'i değil: yayımlanmış bir öğeye sonradan not eklemek imzaları değiştirmez (0.1.2 böyle tamamlandı).

## Sonuçlar
- Kovan'ın kendi başına yaptığı tek ağ çağrısı güncelleme denetimidir ve kullanıcının izniyle başlar.
- Uygulama paketi yaklaşık 3 MB büyür (Sparkle.framework).
- Sparkle yükseltmesi üç yerde yapılır: `Package.swift`, `scripts/appcast.sh` (sürüm ve araçların SHA-256'sı) ve bu ADR.
- Paket derlemesi ikili rpath'lerinden geliştirme makinesinin mutlak yollarını siler (`make-app.sh`). Bunlar dağıtılan ikilide işe yaramaz ve yerel dizin yapısını açık ederdi.
- İlk yayın için lead'den: `generate_keys` ile EdDSA anahtar çifti (genel yarısı `update-feed.json`'a) ve GitHub Pages adresi ([[ROADMAP#^f2-ops-05]]).
