---
title: Kovan — Proje Genel Bakışı
type: design
project: shared
domains: []
status: draft
updated: 2026-12-10
description: Alt projeler (app, core, terminal, integration, workspace), birbirleriyle ve ajan CLI'larıyla nasıl konuştukları, veri akışı ve açık kararlar (ADR adayları).
aliases: [Genel bakış, Proje özeti]
tags: [type/design]
related: ["[[sdd]]", "[[ROADMAP]]", "[[HOME]]"]
---
# Kovan — Proje Genel Bakışı

## Amaç

Kovan, Apple Silicon Mac'ler için yerel bir terminal emülatörüdür; yapay zekâ kodlama ajanlarını (Claude Code, Codex CLI, Gemini CLI) birden fazla hesap ve modelle aynı anda çalıştırmayı ergonomik hâle getirir. Terminaller klasör mantığında dikey bir ağaçta durur; her oturumun sağlayıcısı, modeli, hesabı, amacı ve durumu her zaman görünür. Kovan modelleri barındırmaz ve çağırmaz — CLI'ları yönetir ([[sdd#1.2 Ürün özeti]], [[sdd#2. Ürün hedefleri ve kapsam dışı]]).

Bu not alt projelerin haritasıdır; ayrıntının doğruluk kaynağı [[sdd]], görsel değerlerin kaynağı [[ui-design]] notudur.

## Projeler

Depo tek bir Xcode uygulaması ve onu oluşturan SwiftPM paketleridir ([[sdd#20.1 Depo düzeni]]). Paket iskeletleri ve Xcode projesi kuruldu ([[2026-12-08-chore-f1-iskelet]]); özellik kodu henüz yok.

### App — `App/` + `Packages/KovanUI/`
- **Kullanıcı:** uygulamanın son kullanıcısı (çok projeli / çok hesaplı geliştirici, ekip lideri).
- **Sorumluluk:** pencere, sidebar ağacı, sekme şeridi, terminal yüzeyi, inspector, durum çubuğu, ⌘K paleti, onay kartı, composer; store'lar ve niyetler (`KovanUI` içinde — [[0009-stores-in-kovanui]]); bildirimler.
- **Veri kaynağı:** yalnızca store'lar; store'lar `core`, `terminal` ve `integration` servislerinden beslenir.
- **Teknoloji:** Swift 6, SwiftUI + AppKit, Metal.
- **Harita:** [[app-map]]

### Core — `Packages/KovanCore/` + `KovanPersistence/` + `KovanSecurity/`
- **Kullanıcı:** diğer bütün paketler.
- **Sorumluluk:** alan modeli, `AgentEvent`, oturum durum makinesi, amaç sınıflandırıcı; SQLite şeması, göçler ve depolar; Keychain ve log maskeleme.
- **Veri kaynağı:** `kovan.sqlite` (GRDB), macOS Keychain.
- **Teknoloji:** Swift 6; `KovanCore` UI'sız ve platformsuz.
- **Harita:** [[core-map]], [[schema]]

### Terminal — `Packages/KovanTerminal/` + `Resources/shell-integration/`
- **Kullanıcı:** `app` (çizim ve girdi), `integration` (süreç bilgisi ve sinyaller).
- **Sorumluluk:** `TerminalEngine` soyutlaması ve motor uyarlayıcıları, PTY ve süreç yaşam döngüsü, süreç denetleyici, OSC sinyalleri, kabuk entegrasyonu, performans hedefleri.
- **Veri kaynağı:** PTY bayt akışı, `libproc`.
- **Teknoloji:** Swift 6, SwiftTerm (MVP), `forkpty`, `DispatchSource`.
- **Harita:** [[terminal-map]]

### Integration — `Packages/KovanAgents/` + `Packages/KovanIPC/` + `Tools/`
- **Kullanıcı:** ajan CLI'ları (`kovan-hook` üzerinden) ve `app` store'ları.
- **Sorumluluk:** CLI adaptörleri, hook kurulumu, olay normalizasyonu, `EventBridge` soket sunucusu, mesaj şeması, `kovan-hook` ve isteğe bağlı `kovan` CLI, model kataloğu, sözleşme fikstürleri.
- **Veri kaynağı:** CLI hook yükleri (JSON), CLI yapılandırma dizinleri, `models.json`.
- **Teknoloji:** Swift 6, Unix domain socket + JSON Lines.
- **Harita:** [[integration-map]]

### Çalışma alanı — depo kökü
- **Sorumluluk:** `Kovan.xcodeproj`, paket grafiği, SwiftLint / swift-format, CI, imzalama, notarization, Sparkle, Homebrew, performans düzeneği; bu kasa ve AI araçları.
- **Harita:** [[workspace-map]]

## Veri akışı

```mermaid
flowchart LR
  subgraph APP["app — App/ + KovanUI"]
    UI[Görünümler] -->|niyet| ST[Store'lar]
    ST -->|durum| UI
  end
  subgraph CORE["core"]
    SM[SessionStateMachine]
    PC[PurposeClassifier]
    DB[(kovan.sqlite)]
    KC[(Keychain)]
  end
  subgraph TERM["terminal"]
    TE[TerminalEngine]
    PTY[PTYHost]
    PI[ProcessInspector]
  end
  subgraph INT["integration"]
    AD[AgentAdapter'lar]
    EB[EventBridge]
  end
  CLI[[Ajan CLI süreci]]
  HOOK[[kovan-hook]]

  UI -->|tuş| TE --> PTY <--> CLI
  PTY -->|bayt| TE -->|TerminalSignal| SM
  TE -->|ızgara| UI
  CLI -->|hook| HOOK -->|JSON satırı, Unix soketi| EB --> AD -->|AgentEvent| SM
  AD --> PC
  PI --> AD
  SM --> ST
  PC --> ST
  ST <--> DB
  KC -->|yalnızca çocuk süreç ortamı| PTY
  ST -->|karar| EB -->|decision| HOOK
```

Üç ana akış ([[sdd#5.3 Ana veri akışları]]): klavye girdisi → ekran; ajan olayı → UI; terminal çıktısından sinyal. Paketler arası izin verilen bağımlılıklar: [[workspace-map#Package Graph]].

## Açık kararlar (ADR adayları)

- [x] **Terminal motoru doğrulaması (Q5):** SwiftTerm test makinesinde NFR-01/06'yı karşıladı; SwiftTerm ile devam, yüzey motordan gelir — [[0002-terminal-engine-abstraction]], [[0012-engine-provides-surface]].
- [x] **Store'ların paketi:** `KovanUI`; altyapıya protokollerle erişir, somut servisleri `App/` enjekte eder — [[0009-stores-in-kovanui]].
- [x] **Birim testi çatısı:** Swift Testing; XCUITest ve `XCTMetric` XCTest'te kalır — [[0010-swift-testing-unit-tests]].
- [x] **Doküman konumu:** `Docs/` yerine bu kasa — [[0011-docs-in-vault]].
- [x] **Mevcut kararların kaydı:** SDD'deki ADR-001…008 `adr/` notlarına taşındı — [[methodology#Architecture Decisions]].
- [x] **Composer varsayılanı (Q6):** konusuz — composer kaldırıldı, yerine yan asistan ([[0015-side-assistant-headless-cli]], [[ROADMAP#^f0-urun-01]]).
- [x] **Ürün adı (Q7):** "Kovan" kesin — lead kararı (2026-12-09), [[ROADMAP#^f0-urun-02]].

Ajan CLI'larına bağlı açık sorular (Q1–Q4) karar değil doğrulama işidir: [[ROADMAP#^f0-agt-01]], [[ROADMAP#^f0-agt-02]], [[ROADMAP#^f0-agt-03]]; Claude Code ve Codex için kayıt yolu [[record-hook-fixtures]].

### Keşifte bulunan tasarım boşlukları

Bunlar ADR adayı olabilir; ilgili notta ayrıntılı duruyor:

- ~~`TerminalSignal`, `SpawnSpec`, `ProcessInfoSnapshot` tiplerinin paketi~~ — karar: [[0013-shared-types-and-reducer-input]]
- Profillerin doğruluk kaynağı: `config.toml` mı `account_profile` tablosu mu — [[domain-accounts#Açık sorular]]
- TOML kitaplığı ve yapılandırma modelinin paketi — [[domain-settings#Açık sorular]]
- Karar bekleme süresi ile `kovan-hook` süre bütçesinin ilişkisi — [[domain-approval#Açık sorular]]
- Şema ↔ Swift tipi uyumsuzlukları — [[schema#Known Issues / Gotchas]]

## İlişkiler

- [[HOME]] · [[sdd]] · [[ui-design]] · [[ROADMAP]] · [[methodology]]
- Haritalar: [[app-map]] · [[core-map]] · [[terminal-map]] · [[integration-map]] · [[workspace-map]] · [[schema]]
