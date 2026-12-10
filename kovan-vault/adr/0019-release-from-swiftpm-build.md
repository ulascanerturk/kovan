---
title: "ADR-0019 — Sürüm paketi SwiftPM yolundan kurulur, Developer ID ile imzalanır ve notarize edilir"
type: adr
project: workspace
domains: [security]
status: accepted
updated: 2026-12-10
description: "Dağıtılan Kovan.app, Xcode arşivinden değil, testlerden geçen SwiftPM derlemesinden (scripts/make-app.sh) kurulur; scripts/release.sh içten dışa Developer ID ile imzalar (Hardened Runtime, güvenli zaman damgası), uygulamayı ve DMG'yi notarize edip zımbalar. Kimlik bilgisi olmadan --dry-run aynı zinciri ad-hoc çalıştırır. ADR-0014'teki 'dağıtım Xcode projesinden' kararının yerini alır."
aliases: [Sürüm paketi kararı, Release from SwiftPM]
tags: [type/adr, project/workspace, domain/security]
related: ["[[0014-swiftpm-app-build]]", "[[0007-developer-id-distribution]]", "[[0017-apache-license-dco]]", "[[release-signing]]", "[[ROADMAP#^f2-ops-03]]", "[[workspace-map#Signing & Distribution]]", "[[HOME]]"]
---
# ADR-0019 — Sürüm paketi SwiftPM yolundan kurulur, Developer ID ile imzalanır ve notarize edilir

**Durum:** kabul edildi (lead, 2026-12-10) · **Paket:** [[ROADMAP#^f2-ops-03]] · **Runbook:** [[release-signing]]

## Bağlam
[[0014-swiftpm-app-build]] iki derleme yolu kurdu: kalite kapısı ve CI uygulamayı `swift build` ile derler; Xcode projesi "IDE, imzalama ve dağıtım için" kalır. Ancak Xcode derlemesi SwiftTerm'in derleme eklentisine bir kez etkileşimli güven ister. CI'da bunu aşmanın tek yolu `-skipPackagePluginValidation`, yani bir güvenlik denetimini kapatmak. Ayrıca dağıtılan ikili, testlerden geçen ikiliden farklı bir derleme tanımından gelirdi.

## Seçenekler
| Seçenek | Artı | Eksi |
|---|---|---|
| **A — SwiftPM çıktısını imzala (`make-app.sh` + `release.sh`)** | Testlerden geçen derleme yolu dağıtılır; CI'da güven onayı ve denetim kapatma yok; yerelde ve CI'da aynı betik | Paket kurulumu elle (Info.plist, kaynaklar, ikon) — `make-app.sh` bunu zaten yapıyor |
| B — `xcodebuild archive` + `-exportArchive` (developer-id) | Xcode'un standart yolu | CI'da eklenti doğrulamasını atlamak gerekir; iki derleme tanımı dağıtımda ayrışabilir |

## Karar
**A.**
- `scripts/make-app.sh` paketi kurar (sürüm ve derleme numarası tek kaynaktan: `Kovan.xcodeproj`'daki `MARKETING_VERSION` ve `CURRENT_PROJECT_VERSION`). Üçüncü taraf lisansları `Contents/Resources/Acknowledgements.txt` olarak eklenir ([[0017-apache-license-dco]]).
- `scripts/release.sh` paketi şöyle işler:
  1. **İmza, içten dışa:** önce `Contents/Helpers/kovan-hook` (`app.kovan.hook`), sonra uygulama. Hardened Runtime ve güvenli zaman damgası; entitlements boş (istisna yok).
  2. **Doğrulama:** imzanın Developer ID olduğu, zaman damgasının ve (verildiyse) takım kimliğinin doğru olduğu denetlenir.
  3. **Uygulamanın notarization'ı ve zımbalanması:** kopyalandıktan sonra çevrimdışı da açılabilsin diye.
  4. **DMG:** uygulama ve `/Applications` kısayolu, HFS+, UDZO; DMG imzalanır, notarize edilir ve zımbalanır.
  5. **Son doğrulama:** DMG bağlanır, içindeki uygulama doğrulanır, `spctl` değerlendirmesi yapılır. Çıktı `build/release/Kovan-<sürüm>.dmg` ve SHA-256'sı.
- **Kimlik bilgileri** yalnızca Keychain'den kullanılır: imza kimliği (`KOVAN_SIGN_IDENTITY`) ve notarytool profili (`KOVAN_NOTARY_PROFILE`, varsayılan `kovan-notary`). Betik hiçbir sırrı okumaz ya da yazdırmaz.
- **`--dry-run`:** aynı zinciri ad-hoc imzayla ve notarization olmadan çalıştırır. CI her PR'da bunu yapar (`build-test.yml`, `release-dry-run`).
- **CI sürüm işi** `.github/workflows/release.yml`: `v*` etiketi ya da elle tetikleme.
  - Sertifika ve API anahtarı sırlardan geçici bir keychain'e alınır; iş bitince keychain her durumda silinir.
  - Xcode sürümü sabitlenir (yerelle aynı, 27.2).
  - DMG artefakt olarak yüklenir. Yayımlama (GitHub Release, appcast) [[ROADMAP#^f2-ops-04]] ve [[ROADMAP#^f2-ops-05]] paketlerinde.
- **Xcode projesi** geliştirme (IDE, hata ayıklama) için kalır ve yerel geliştirmede ad-hoc imzalıdır.

## Sonuçlar
- [[0014-swiftpm-app-build]]'teki "dağıtım Xcode projesi ve sürüm iş akışıyla yapılır" sonucu bu kararla değişti; ADR-0014'e not düşüldü.
- Info.plist anahtarları iki yerde tanımlı kalır: `make-app.sh` ve projenin `INFOPLIST_KEY_*` ayarları. Sürüm ve derleme numarası artık tek kaynaktan.
- İlk gerçek imza ve notarization, lead'in kimlik bilgileriyle ve onayıyla yerelde yapılır ([[release-signing]]). CI sürüm işi ancak depo açılıp sırlar girildiğinde çalışır.
- Sparkle 2 ([[ROADMAP#^f2-ops-04]]) eklendiğinde, Sparkle'ın gömülü yardımcıları da içten dışa imza sırasına girer.
