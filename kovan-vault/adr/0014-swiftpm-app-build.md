---
title: "ADR-0014 — Gözetimsiz derleme SwiftPM ile; Xcode projesi IDE ve dağıtım için"
type: adr
project: workspace
domains: []
status: accepted
updated: 2026-12-10
description: "Kök `Package.swift` aynı `App/` kaynaklarını çalıştırılabilir hedef olarak derler; kalite kapısı ve CI `swift build --product Kovan` kullanır, çünkü Xcode SwiftTerm'in derleme eklentisi için etkileşimli güven onayı ister."
aliases: [Uygulama derleme yolu kararı]
tags: [type/adr, project/workspace]
related: ["[[workspace-map]]", "[[0002-terminal-engine-abstraction]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0014 — Gözetimsiz derleme SwiftPM ile; Xcode projesi IDE ve dağıtım için

**Durum:** kabul edildi (2026-12-08) · **İş paketi:** [[ROADMAP#^f1-term-02]]

## Bağlam

SwiftTerm 1.99.6 kitaplık hedefine koşulsuz bir derleme eklentisi (`SwiftTermBuildInfoPlugin`) bağlar; eklenti kitaplığın gereksindiği kaynak dosyalarını üretir. Xcode bir paket eklentisini çalıştırmadan önce kullanıcıdan bir kez etkileşimli güven onayı ("Trust & Enable") ister; `xcodebuild` bu onay olmadan `Validate plug-in` adımında durur. Doğrulamayı atlayan bayrak (`-skipPackagePluginValidation`) bir güvenlik denetimini kapatır; bunu lead'in açık kararı olmadan kullanmıyoruz.

`swift build` ise eklentileri kendi korumalı alanında, onay istemeden çalıştırır — paket testleri ve spike zaten bu yolla derleniyordu.

## Seçenekler

- **A — Yalnızca Xcode, doğrulamayı atla.** Bir güvenlik denetimini kalıcı olarak kapatır.
- **B — Yalnızca Xcode, lead'in onayını bekle.** Gözetimsiz derleme ve CI çalışmaz.
- **C — İki yol:** kök `Package.swift` aynı `App/` kaynaklarını derler; Xcode projesi IDE, imzalama ve dağıtım için kalır.
- **D — SwiftTerm'i üretilmiş dosyalarıyla depoya kopyala.** Bakım yükü yüksek; yükseltmeler elle birleştirilir.

## Karar

**C.**

- Depo kökünde `Package.swift`: `Kovan` çalıştırılabilir hedefi, yolu `App/`, yedi yerel pakete bağımlı.
- Kalite kapısı ve CI uygulamayı `swift build --product Kovan` ile derler.
- `Kovan.xcodeproj` aynı kaynakları derlemeye devam eder: IDE, Info.plist, imzalama, Hardened Runtime, paketleme. Xcode yolunun çalışması için lead Xcode'da eklentiye bir kez güven verir.
- `App/` altına yalnızca iki yolun da derleyebildiği dosyalar konur; hedefe özel dosyalar (`Kovan.entitlements`) kök pakette `exclude` ile dışlanır.

## Sonuçlar

- İki derleme tanımı var; `App/` dışındaki bir kaynak ya da yeni bir paket ikisine de eklenmelidir — [[workspace-map#Xcode Project]].
- SwiftPM yolu kendi başına paket (`.app`) üretmez; `scripts/make-app.sh` SwiftPM çıktısından ad-hoc imzalı `build/Kovan.app` kurar (Info.plist, kaynak paketleri, `Contents/Helpers/kovan-hook`). ~~Yerel kullanım içindir; dağıtım Xcode projesi ve sürüm iş akışıyla yapılır.~~ **Değişti (2026-12-10):** dağıtılan paket de bu yoldan kurulur, Developer ID ile imzalanır ve notarize edilir — [[0019-release-from-swiftpm-build]].
- CI'da Xcode derlemesi isteniyorsa doğrulamayı atlama bayrağını eklemek lead'in kararıdır — [[workspace-map#Known Issues / Gotchas]].

## İlişkiler
- [[workspace-map#Xcode Project]] · [[workspace-map#CI / CD]]
- [[methodology#Architecture Decisions]]
