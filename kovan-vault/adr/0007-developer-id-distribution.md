---
title: "ADR-0007 — Dağıtım: Developer ID + noter onayı, App Store dışı"
type: adr
project: workspace
domains: [security]
status: accepted
updated: 2026-12-10
description: Kovan Mac App Store dışında dağıtılır — Developer ID imzası, Hardened Runtime, notarization ve Sparkle güncellemeleri; App Sandbox kapalı. Ana kanal notarize DMG + Sparkle, önce kendi Homebrew tap'i, resmi cask popülerlik eşiğinden sonra (2026-12-10).
aliases: [ADR-007]
tags: [type/adr, project/workspace, domain/security]
related: ["[[sdd#ADR-007 — Dağıtım: Developer ID + noter onayı, App Store dışı]]", "[[0017-apache-license-dco]]", "[[workspace-map]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0007 — Dağıtım: Developer ID + noter onayı, App Store dışı

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-007 — Dağıtım: Developer ID + noter onayı, App Store dışı]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Terminal emülatörü keyfi süreç başlatır; bu, App Sandbox ile bağdaşmaz. Mac App Store ise sandbox ister.

## Seçenekler

SDD ayrı bir seçenek karşılaştırması kaydetmiyor; Mac App Store yolu sandbox zorunluluğu nedeniyle dışlanmış.

## Karar

Kovan App Store dışında dağıtılır: Developer ID imzası, Hardened Runtime, notarization ve Sparkle güncellemeleri. App Sandbox kapalıdır.

## Sonuçlar

- Paket `.dmg` ve Homebrew cask'tır; `kovan-hook` ve `kovan` CLI da imzalanır; güncelleme Sparkle 2 ve EdDSA imzalı appcast ile yapılır — [[sdd#22. Derleme, dağıtım ve güncelleme]]. Kanalların sırası aşağıdaki güncellemede.
- Sandbox olmadığı için güven, [[sdd#18.2 Tehdit modeli (özet)]] bölümündeki önlemlerle kurulur.
- Güncelleme denetimi Kovan'ın tek ağ çağrısıdır ve kapatılabilir — [[domain-security#İş kuralları]].

## Güncelleme (2026-12-10) — dağıtım kanallarının sırası
Lead'in 2026-12-09 yol haritası kararıyla ([[ROADMAP#Yol haritası]] başındaki not), [[ROADMAP#^f2-ops-01]] kapsamında yazıldı:
- **Kaynak:** GitHub'da genel depo, Apache-2.0, katkılar DCO ile — [[0017-apache-license-dco]].
- **Ana kanal:** GitHub Releases'ta Developer ID imzalı, notarize `.dmg`; güncellemeler Sparkle 2 ile (EdDSA imzalı appcast; kararlı / beta kanalı; güncelleme denetimi kapatılabilir) — [[ROADMAP#^f2-ops-03]], [[ROADMAP#^f2-ops-04]].
- **Homebrew:**
  - Önce Kovan'ın kendi tap'i: `brew install --cask <sahip>/kovan/kovan`, `auto_updates true` (uygulamayı Sparkle günceller) — [[ROADMAP#^f2-ops-06]]. Uygulandı (2026-12-10): `ulascanerturk/homebrew-kovan`; Homebrew'un tap trust kuralı nedeniyle kısa ad `brew trust` ister — [[2026-12-10-chore-repo-homebrew-tap]].
  - Resmi `homebrew/cask`'a başvuru ancak Homebrew'un "Acceptable Casks" popülerlik ölçütü karşılandıktan sonra — [[ROADMAP#^f5-ops-03]].
- **Mac App Store:** yok (App Sandbox ile bağdaşmaz; yukarıdaki karar). İleride bir iOS uygulaması App Store'da olabilir; bu Mac dağıtımını etkilemez — [[ROADMAP#^f6-ui-01]].

## İlişkiler
- [[workspace-map#Signing & Distribution]] · [[domain-security]] · [[0017-apache-license-dco]]
- [[sdd#18.1 Platform]]
- [[methodology#Architecture Decisions]]
