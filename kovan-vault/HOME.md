---
title: Kovan
type: moc
project: shared
status: active
updated: 2026-12-11
description: Kasanın giriş noktası — alt projeler ve haritaları, 11 alan notu, tasarım ve planlama notları, kararlar ve son çalışma.
aliases: [Ana Sayfa, Home]
tags: [type/moc]
---
# Kovan

Kovan, Apple Silicon Mac'ler için çok hesaplı ve çok modelli bir ajan terminalidir: Claude Code, Codex CLI ve Gemini CLI gibi yapay zekâ kodlama ajanlarını klasör mantığında dikey bir sekme ağacında, her oturumun modeli, hesabı, amacı ve durumu görünür olacak şekilde çalıştırır. Depo tek bir Xcode uygulaması (`App/`) ve onu oluşturan SwiftPM paketleridir; paket iskeletleri ve Xcode projesi kuruldu, özellik kodu henüz yok.

## Projeler
| Proje | Klasör | Harita | Durum |
|---|---|---|---|
| App — uygulama hedefi ve `KovanUI` (SwiftUI + AppKit) | `App/`, `Packages/KovanUI/` | [[app-map]] | iskelet kuruldu |
| Core — `KovanCore`, `KovanPersistence`, `KovanSecurity` | `Packages/KovanCore/` … | [[core-map]] | iskelet kuruldu |
| Terminal — `KovanTerminal` ve kabuk entegrasyonu | `Packages/KovanTerminal/`, `Resources/` | [[terminal-map]] | iskelet kuruldu |
| Integration — `KovanAgents`, `KovanIPC`, `kovan-hook`, `kovan` CLI | `Packages/KovanAgents/` …, `Tools/` | [[integration-map]] | iskelet kuruldu |
| Çalışma alanı — Xcode projesi, CI, dağıtım | depo kökü | [[workspace-map]] | Xcode projesi, lint ve CI hazır |

## Alanlar
- [[domain-window-layout|Pencere ve sekme grupları]] — çalışma alanı, sidebar ağacı, sekme şeridi, bölmeler, inspector, composer, düzenin geri yüklenmesi
- [[domain-terminal-core|Terminal çekirdeği]] — PTY ve süreç yönetimi, emülasyon ve render, süreç denetleyici, OSC sinyalleri, kabuk entegrasyonu
- [[domain-agent-adapters|Ajan entegrasyonu]] — CLI adaptörleri: algılama, başlatma, hook kurulumu, olay normalizasyonu, model değiştirme
- [[domain-event-bridge|Olay köprüsü]] — `kovan-hook`, JSON Lines mesaj şeması, EventBridge sunucusu
- [[domain-session-state|Oturum durumu ve bildirimler]] — durum makinesi, sinyal önceliği, okunmadı işareti, bildirim politikası
- [[domain-purpose|Amaç sınıflandırma]] — dokuz amaç sınıfı, sinyaller, histerezis, sekme ikonu
- [[domain-accounts|Hesap ve model yönetimi]] — profil yaşam döngüsü ve izolasyonu, model kataloğu, değiştirme semantiği
- [[domain-approval|Onay akışı]] — onay isteğinin karta ulaşması ve kararın CLI'a iletilmesi
- [[domain-palette|Komut paleti]] — ⌘K: kapsamlar, bulanık eşleştirme, model + hesap çaprazı
- [[domain-settings|Yapılandırma ve tema]] — `config.toml`, temalar, klavye kısayolları
- [[domain-security|Güvenlik ve gizlilik]] — Keychain, IPC doğrulaması, hook kurulum güvenliği, veri minimizasyonu

## Tasarım ve planlama
- [[sdd]] — yazılım tasarım dokümanı: gereksinimler, mimari, ADR-001…008, alan modeli, şema, sözleşmeler, yol haritası, açık sorular
- [[ui-design]] — `Design/` altındaki görsel maketlerin dizini (ana pencere, ⌘K paleti, ikon ve durum dili)
- [[project-overview]] — alt projeler, veri akışı ve açık kararlar
- [[ROADMAP]] — fazlar ve iş paketleri (taslak)
- [[schema]] · [[methodology]]

## Kararlar (ADR)
- [[0001-swift6-swiftui-appkit-hybrid|ADR-0001]] — Swift 6 + SwiftUI/AppKit hibrit
- [[0002-terminal-engine-abstraction|ADR-0002]] — `TerminalEngine` soyutlaması; MVP'de SwiftTerm (ölçümle doğrulandı)
- [[0003-sqlite-grdb-persistence|ADR-0003]] — kalıcılık: SQLite (GRDB.swift)
- [[0004-keychain-secrets|ADR-0004]] — gizli bilgiler yalnızca Keychain'de
- [[0005-hook-first-agent-integration|ADR-0005]] — ajan entegrasyonu: hook öncelikli
- [[0006-unix-socket-jsonl-ipc|ADR-0006]] — IPC: Unix domain socket + JSON Lines
- [[0007-developer-id-distribution|ADR-0007]] — dağıtım: Developer ID + notarization, App Store dışı
- [[0008-unidirectional-data-flow|ADR-0008]] — tek yönlü veri akışı + `@Observable` store'lar
- [[0009-stores-in-kovanui|ADR-0009]] — store'lar ve uygulama katmanı servisleri `KovanUI` paketinde
- [[0010-swift-testing-unit-tests|ADR-0010]] — birim testleri Swift Testing; UI ve performans testleri XCTest
- [[0011-docs-in-vault|ADR-0011]] — dokümanlar `Docs/` yerine `kovan-vault/` içinde
- [[0012-engine-provides-surface|ADR-0012]] — terminal yüzeyi ve render motordan gelir; toplu PTY okuma, anında kare
- [[0013-shared-types-and-reducer-input|ADR-0013]] — paylaşılan tipler `KovanCore`'da; `reduce` girdisi ve tam geçiş tablosu
- [[0014-swiftpm-app-build|ADR-0014]] — gözetimsiz derleme SwiftPM ile; Xcode projesi IDE ve dağıtım için
- [[0015-side-assistant-headless-cli|ADR-0015]] — composer kaldırıldı; sağ panelde CLI'nin başsız kipiyle çalışan yan asistan
- [[0016-remote-explorer-over-ssh|ADR-0016]] — sağ panel iki sekme; dosya gezgini, ssh'ta onaylı salt okunur uzak listeleme (ağ kuralına istisna); kullanıcı geçişinde ikinci onayla sudo -n / doğrudan
- [[0017-apache-license-dco|ADR-0017]] — lisans Apache-2.0, katkılar DCO ile; NOTICE ve üçüncü taraf lisansları; ad ve logo lisans dışı
- [[0018-public-repository-export|ADR-0018]] — genel depo filtrelenmiş dışa aktarımdır: lead kimliği ve imzası, özel dosyalar ve worklog'lar dışarıda, push öncesi denetim
- [[0019-release-from-swiftpm-build|ADR-0019]] — sürüm paketi SwiftPM yolundan; Developer ID imzası, uygulama ve DMG notarization (ADR-0014'ün dağıtım sonucunu değiştirir)
- [[0020-sparkle-updates|ADR-0020]] — güncellemeler Sparkle 2.10.1 ile; appcast GitHub Pages'te, EdDSA imzalı, kararlı / beta; yalnızca yapılandırılmış paketli derlemede ve izinle
- [[0021-monaco-editor-tab|ADR-0021]] — dosya düzenleyici sekmesi: WKWebView içinde gömülü Monaco 0.58.0; ağsız (`kovan-editor://`, CSP), güvenli kaydetme, editörler bellekte
- Açık adaylar: [[ROADMAP#Faz 0]] · [[project-overview#Açık kararlar (ADR adayları)]] · durum tablosu: [[methodology#Architecture Decisions]]

## Operasyon
- [[manual-verification|Elle doğrulama — Faz 1 kabulü]] — gerçek CLI, klavye / fare ve bildirim gerektiren denetimlerin sıralı listesi
- [[release-signing|Sürüm imzası ve notarization]] — Apple hesabından alınacaklar, imzalı ve notarize DMG, doğrulama, CI sırları
- [[public-export|Genel depo dışa aktarımı]] — genel depoyu üretme, push öncesi geçmiş denetimi ve kontrol listesi
- [[record-hook-fixtures|Hook fikstürü kaydı]] — gerçek Claude Code / Codex hook yüklerini arındırılmış sözleşme fikstürüne çevirme (F0-AGT-01/02)

## Son çalışma
- [[2026-12-11-chore-repo-surum-0-1-4]] — **Kovan 0.1.4 hazırlığı**: asistan düzeltmesi (güncel Codex modelleri, hızlı yanıt ve ilerleme, büyüyen girdi); sürüm 0.1.4 (6), sürüm notu, kuru çalıştırma
- [[2026-12-11-fix-agent-adapters-asistan-modeller-yanit-girdi]] — **F3-AGT-03 düzeltmesi**: Codex modelleri CLI'den, Claude asistanı yalnızca okuma araçlarıyla, akan ilerleme ve süre, girdi 10 satır ve imleci izliyor
- [[2026-12-11-chore-repo-surum-0-1-3]] — **Kovan 0.1.3 yayımlandı**: panelleri gizleme, bağımsız asistan, yan yana sekmeler; GitHub Release, appcast, tap 0.1.3; Sparkle ile 0.1.2 → 0.1.3 doğrulandı
- [[2026-12-11-feat-window-layout-yan-yana-sekmeler]] — **F3-UI-12**: gruptaki iki sekme yan yana ya da alt alta (terminal + terminal, terminal + düzenleyici); ⌘D / ⌘⇧D, böl düğmesi, sekme menüsü, sürüklenen ayırıcı
- [[2026-12-11-feat-agent-adapters-bagimsiz-asistan]] — **F3-AGT-03**: yan asistan oturumdan bağımsız (kendi hesabı ve modeli, tek konuşma); öndeki sekmeyi maskeli bağlam olarak okuyor; Codex asistan kipi
- [[2026-12-11-feat-window-layout-panel-gizle-goster]] — **F3-UI-11**: sol ve sağ panel başlık çubuğundaki düğmelerle, ⌘0 / ⌥⌘I ve menüden gizlenip gösteriliyor; sidebar'ın görünürlüğü `window.json`'da
- [[2026-12-10-feat-repo-appcast-surum-notlari]] — **Appcast'te sürüm notları**: `packaging/release-notes/<sürüm>.md` Sparkle penceresinde; 0.1.2 notu yayındaki appcast'e eklendi
- [[2026-12-10-chore-repo-surum-0-1-2]] — **Kovan 0.1.2 yayımlandı**: Gezgin'den dosya düzenleyici, Markdown önizlemesi, paletten açık dosyalar; GitHub Release, appcast, tap 0.1.2; Sparkle ile 0.1.1 → 0.1.2 doğrulandı
- [[2026-12-10-feat-palette-acik-dosyalar]] — **F3-UI-10**: ⌘K paletinde açık dosyalar ("Dosyaya geç" bölümü, "Dosyalar" kapsamı); F3-UI-08 / 09 elle doğrulandı
- [[2026-12-10-feat-window-layout-markdown-onizleme]] — **F3-UI-09**: Markdown önizlemesi (Düzenle / Bölünmüş / Önizleme, ⇧⌘V; markdown-it + DOMPurify, yerel görseller, kod renklendirme); elle doğrulama bekliyor
- [[2026-12-10-feat-window-layout-gezginden-dosya-editoru]] — **F3-UI-08**: Gezgin'de tıklanan dosya sekme grubunda düzenleyici sekmesi (Monaco, VS Code tarzı renklendirme, ⌘S, çakışma denetimi); elle doğrulama bekliyor
- [[2026-12-10-chore-repo-surum-0-1-1]] — **Kovan 0.1.1 yayımlandı**: GitHub Release, appcast, tap 0.1.1; Sparkle ile 0.1.0 → 0.1.1 güncellemesi doğrulandı (Faz 2 dağıtım koşulu ✅)
- [[2026-12-10-test-app-kosul-tabanli-bekleme]] — **Test hijyeni**: CI'da kırılan onay testleri koşul tabanlı beklemede; testler gerçek tercihlere ve kurulum yoluna dokunmuyor; secret scanning uyarısı (sahte anahtar) kapatıldı
- [[2026-12-10-chore-repo-homebrew-tap]] — **Kendi Homebrew tap'i**: `brew install --cask ulascanerturk/kovan/kovan`; style, audit, livecheck ve fetch temiz; F2-OPS-06 ✅
- [[2026-12-10-docs-docs-ilk-surum-v0-1-0]] — **Kovan 0.1.0 yayımlandı**: imzalı ve notarize DMG GitHub Releases'ta; appcast lead'in sitesinde; F2-OPS-03 / 04 / 05 ✅
- [[2026-12-10-chore-repo-ilk-genel-yayin]] — genel depo açıldı (ilk push); gerçek imza ve notarization doğrulandı; ilk CI koşusunun hataları düzeltildi (`xcode-27`, IPC yarışları)
- [[2026-12-10-chore-repo-f2-ops-05-depo-hazirligi]] — F2-OPS-05 hazırlığı: README, LICENSE, NOTICE, CONTRIBUTING, SECURITY, şablonlar, DCO denetimi; genel geçmiş tek başlangıç commit'iyle; araç içeriği özel notta
- [[2026-12-10-feat-app-f2-ops-04-sparkle]] — F2-OPS-04: Sparkle 2.10.1, güncelleme menüsü ve beta kanalı, imza zincirinde Sparkle, `scripts/appcast.sh`; anahtar ve Pages adresi bekleniyor
- [[2026-12-10-feat-ci-f2-ops-03-imza-notarization]] — F2-OPS-03 hazırlığı: `scripts/release.sh` (imza, notarization, DMG, `--dry-run`), `release.yml`, teşekkür metni; gerçek imza kimlik bilgilerini bekliyor
- [[2026-12-10-chore-repo-f2-ops-02-gecmis-denetimi]] — F2-OPS-02: geçmiş denetimi (gizli bilgi ve kişisel veri yok); genel depo filtrelenmiş dışa aktarım, denetim aracı ve runbook
- [[2026-12-10-docs-docs-f2-ops-01-lisans-adr]] — F2-OPS-01: lisans ADR'si (Apache-2.0 + DCO); ADR-0007 dağıtım sırası, sdd §22 ve §24 yeni yol haritasına uyarlandı
- [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]] — gezgin ssh'ta `su` / `sudo -i` sonrası uzak kullanıcıyı ve `cd`'yi izliyor; onayla root olarak listeleme (parolasız sudo, sonra doğrudan); ağaçta klavye ile gezinme
- [[2026-12-10-feat-window-layout-sag-panel-sekmeleri-gezgin]] — sağ panel "Oturum" / "Gezgin" sekmeleri; çalışma dizininin ağacı, ssh'ta onayla uzak dizin; uzak OSC 7 yerel dizine yazılmıyor
- [[2026-12-09-test-integration-f0-hook-fixture-recording]] — Faz 0 denetimi: gerçek CLI'dan fikstür kaydetme aracı hazır, kayıt lead'de (Faz 0 🟡); Q6 kapandı; Faz 2 sırası ve istemi
- [[2026-12-09-docs-hook-log-findings]] — köprü günlüğüyle doğrulama: Claude Code ve Codex hook'ları geliyor, rozet doğru; Claude `SessionStart` gelmiyor (açık)
- [[2026-12-09-fix-session-state-agent-status-badge]] — durum rozeti hook gelmese de terminal etkinliğinden çıkarılıyor ("Starting"de takılma); hook olayları günlüğe yazılıyor; Option ve kaydırma çubuğu doğrulandı
- [[2026-12-09-fix-terminal-option-key-scrollbar]] — terminalde Option+sayı ile karakter girişi (⌥4 → `$`) ve sağda sürüklenebilir kaydırma çubuğu; model ve bağlamın göründüğü lead tarafından doğrulandı
- [[2026-12-09-fix-repo-xcode-embed-kovan-hook]] — Xcode derlemesi `kovan-hook`'u pakete gömüyor: hook'lar, durum, onaylar, model ve bağlam Xcode'dan açılan uygulamada ilk kez çalışıyor
- [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] — inspector'da Model, Branch ve Bağlam penceresi: model ve bağlam CLI'ın oturum kaydından, branch `.git/HEAD`'den; gerçek Claude Code ve Codex doğrulaması işlendi
