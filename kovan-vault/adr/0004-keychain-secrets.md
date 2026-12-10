---
title: "ADR-0004 — Gizli bilgiler: Keychain"
type: adr
project: core
domains: [security, accounts]
status: accepted
updated: 2026-12-08
description: API anahtarları yalnızca macOS Keychain'de durur (servis `app.kovan.account`, hesap = profil UUID); veritabanında yalnızca referans tutulur.
aliases: [ADR-004]
tags: [type/adr, project/core, domain/security]
related: ["[[sdd#ADR-004 — Gizli bilgiler: Keychain]]", "[[domain-security]]", "[[methodology]]", "[[HOME]]"]
---
# ADR-0004 — Gizli bilgiler: Keychain

**Durum:** kabul edildi · **Kaynak:** [[sdd#ADR-004 — Gizli bilgiler: Keychain]] (SDD'de kararlaştırıldı; 2026-12-08'de ADR notuna taşındı — [[ROADMAP#^f0-ops-03]])

## Bağlam

Kovan hesap profilleri için API anahtarı taşır; anahtarların veritabanına, yapılandırma dosyasına ya da loglara sızması ürünün güven vaadini bozar ([[sdd#18. Güvenlik ve gizlilik]]).

## Seçenekler

SDD ayrı bir seçenek karşılaştırması kaydetmiyor.

## Karar

API anahtarları yalnızca macOS Keychain'de tutulur: `kSecClassGenericPassword`, servis `app.kovan.account`, hesap = profil UUID. Veritabanında yalnızca Keychain referansı bulunur (`account_profile.secret_refs_json`).

## Sonuçlar

- Gizli değerler yalnızca çocuk sürecin `execve` ortamına girer; Kovan'ın kendi ortamına, loglara, veritabanına, `config.toml`'a, çökme raporlarına ve teşhis paketine yazılmaz — [[domain-security#İş kuralları]].
- Testler giriş anahtarlığına dokunmaz; test anahtarlığı kullanılır — [[methodology]].

## İlişkiler
- [[domain-security]] · [[domain-accounts]] · [[schema]]
- [[sdd#18.3 Veri minimizasyonu]]
- [[methodology#Architecture Decisions]]
