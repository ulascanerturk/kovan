---
title: Terminal çekirdeği
type: domain
project: shared
domains: [terminal-core]
status: active
updated: 2026-12-11
description: PTY ve süreç yönetimi, terminal emülasyonu ve render, süreç denetleyici, OSC sinyalleri ve kabuk entegrasyonu.
aliases: [PTY, Emülasyon, Kabuk entegrasyonu]
tags: [type/domain, domain/terminal-core]
related: ["[[sdd#9. Terminal çekirdeği: PTY, süreç ve emülasyon]]", "[[schema]]", "[[HOME]]"]
---
# Terminal çekirdeği

Kovan önce iyi bir terminaldir: her oturum bir PTY ve içinde çalışan süreç ağacıdır; baytlar emülasyon motorunda ızgaraya dönüşür ve Metal ile çizilir. Üstteki bütün ajan katmanı bu çekirdeğin ürettiği sinyallere ve süreç bilgisine dayanır; performans hedefleri (bir karede tuş → glif) burada karşılanır.

## Tasarım
- Kaynak: [[sdd#9. Terminal çekirdeği: PTY, süreç ve emülasyon]]
- Motor kararı: [[0002-terminal-engine-abstraction]] · yüzey ve render: [[0012-engine-provides-surface]]
- Terminal yüzeyi: [[sdd#15.3 Terminal yüzeyi]] · Performans: [[sdd#17. Performans ve Apple Silicon optimizasyonu]]
- Gereksinimler: FR-01, FR-08, FR-20, FR-21, FR-24; NFR-01…08 — [[sdd#4. Gereksinimler]]
- İlgili alanlar: [[domain-session-state]] · [[domain-agent-adapters]] · [[domain-event-bridge]] · [[domain-security]] · [[domain-window-layout]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

`session.cwd`, `session.git_branch` ve `session.launch_cmd_json` bu alanın sinyalleriyle beslenir. İsteğe bağlı scrollback anlık görüntüleri veritabanında değil `scrollback/<session-uuid>.zst` dosyalarındadır — [[sdd#8.1 Dosya yerleşimi]].

## İş kuralları
- xterm-256color uyumlu emülasyon: TrueColor, alternate screen, bracketed paste, fare raporlama, OSC 8, OSC 52 (FR-01).
- Motor `TerminalEngine` protokolünün arkasındadır; MVP'de SwiftTerm, Faz 2'de libghostty değerlendirmesi. UI hiçbir zaman somut motor tipine bağımlı olmaz.
- Kabuk, kullanıcının giriş kabuğudur ve login modunda başlatılır; her oturuma `KOVAN_*` değişkenleri ve profilin izolasyon değişkeni enjekte edilir.
- Gizli değerler yalnızca çocuk sürecin `execve` ortamına girer.
- Sonlandırma sırası SIGHUP → SIGTERM → SIGKILL'dir; zombi süreç kalmaz.
- Süreç denetleyici ön plan sürecini ve süreç ağacını izler (elle başlatılan ajanları algılamak için); argümanlar saklanmaz; tarama aktif sekmede 500 ms, arka planda 2 sn ve yalnızca PTY etkinliğinde.
- Kabuk entegrasyonu kullanıcının rc dosyalarını değiştirmeden yüklenir ve OSC 7 / 133 / 2 üretir.
- OSC 7'deki host bu Mac değilse (ssh içindeki uzak kabuk) yol `remoteWorkingDirectory` sinyalidir ve yerel çalışma dizinine yazılmaz. Ön plandaki etkileşimli `ssh`'ın hedefi argümanlar atılmadan önce okunur ve yalnızca bellekte tutulur (uzak gezgin için) — [[0016-remote-explorer-over-ssh]], [[ROADMAP#^f3-term-01]].
- Görünmeyen sekmede çizim durur, emülasyon devam eder; boşta CPU ≈ %0 (NFR-07).
- Bir oturumun çökmesi diğerlerini etkilemez (NFR-08).
- Emülasyon kapsamı fazlara bağlıdır: Kitty klavye protokolü Faz 2, grafik protokolleri Faz 3.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | `TerminalSurfaceView` (IME, Metal, kirli satır çizimi), arama (⌘F), komutlar arası atlama (⌘↑/⌘↓) | [[sdd#15.3 Terminal yüzeyi]] |
| Core | Terminal sinyallerinin durum makinesine ve sınıflandırıcıya girdi olması | [[sdd#5.3 Ana veri akışları]] |
| Terminal | `TerminalEngine` + SwiftTerm uyarlayıcısı, `PTYHost`, `SpawnSpec`, `ProcessInspector`, OSC ayrıştırma, zsh/bash/fish betikleri, scrollback, signpost'lar | [[sdd#9.1 PTY oluşturma]], [[sdd#9.3 Süreç denetleyici (ProcessInspector)]], [[sdd#9.4 Shell entegrasyonu]] |
| Integration | Adaptörlerin `matches(process:)` ve `infer(from:)` ile süreç bilgisini ve sinyalleri kullanması | [[sdd#10.1 Adaptör sözleşmesi]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | yok | [[app-map]] |
| Core | yok | [[core-map]] |
| Terminal | kısmen — PTY, ortam, motor uyarlayıcısı | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [x] Q5 — SwiftTerm'in Metal arka ucu test makinesinde NFR-01/06'yı karşılıyor: [[0002-terminal-engine-abstraction#Doğrulama sonucu (F0-TERM-01)]].
- [ ] [REVIEW NEEDED] NFR-06 temel M2'de, NFR-04 çok oturumlu iskelette doğrulanmadı — [[terminal-map#Known Issues / Gotchas]].
- [ ] [REVIEW NEEDED] libghostty XCFramework derlemesi kanıtlanmadı; deneme ertelendi: [[ROADMAP#^f0-term-02]].
- [x] `TerminalSignal`, `SpawnSpec` ve `ProcessInfoSnapshot` `KovanCore`'da — [[0013-shared-types-and-reducer-input]].
- [x] Metal çizimi motor uyarlayıcısındadır; yüzeyi motor verir — [[0012-engine-provides-surface]].
- [ ] [REVIEW NEEDED] `session.git_branch` değerinin nasıl elde edileceği (hangi katman, ne sıklıkla) tasarımda belirtilmemiş.

## Son değişiklikler
- 2026-12-11 [[2026-12-11-feat-agent-adapters-bagimsiz-asistan]] — `TerminalEngine.bufferText(lastLines:)`: kaydırma geçmişi dahil tampon metni (yan asistanın bağlamı)
- 2026-12-10 [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]] — ssh içinde istem başlığından uzak kullanıcı ve dizin; uzak okuyucuda `sudo -n` / doğrudan erişim, `~kullanıcı` çözümü
- 2026-12-10 [[2026-12-10-feat-window-layout-sag-panel-sekmeleri-gezgin]] — uzak OSC 7 ayrımı, ssh hedefi ayrıştırma, yerel ve uzak (BatchMode ssh) dizin okuyucuları
- 2026-12-09 [[2026-12-09-fix-terminal-option-key-scrollbar]] — Option klavye düzeninin karakterini yazıyor (⌥4 → `$`), yazı üretmeyen tuşlarda Meta; sağda sürekli görünen, sürüklenebilir kaydırma çubuğu
- 2026-12-09 [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] — `GitBranchReader`: `git` çalıştırmadan `.git/HEAD`'den branch
- 2026-12-09 [[2026-12-09-fix-window-layout-cursor-dock-icon-titlebar]] — terminal, üstünü başka bir görünümün örttüğü noktalarda imleci (I-beam) dayatmıyor
- 2026-12-09 [[2026-12-09-feat-terminalde-arama]] — terminalde arama menü komutları
- 2026-12-09 [[2026-12-09-feat-on-plan-sureci-ve-alternatif-ekran]] — ön plan süreci ve alternatif ekran bilgisi arayüz katmanına açıldı
- 2026-12-08 [[2026-12-08-feat-f1-term-04-05-surec-ve-kabuk]] — `ProcessInspector`, kabuk entegrasyonu, PTY çıkış yolu
- 2026-12-08 [[2026-12-08-feat-f1-term-02-03-pty-ve-motor]] — `PTYHost`, oturum ortamı, motor sözleşmesi ve SwiftTerm uyarlayıcısı
