---
title: Ajan entegrasyonu
type: domain
project: shared
domains: [agent-adapters]
status: active
updated: 2026-12-11
description: Ajan CLI adaptörleri — algılama, başlatma, hook kurulumu, olay normalizasyonu, model değiştirme ve devam ettirme.
aliases: [Adaptör, Hook kurulumu, Claude Code, Codex, Gemini CLI]
tags: [type/domain, domain/agent-adapters]
related: ["[[sdd#10. Ajan entegrasyon katmanı]]", "[[schema]]", "[[HOME]]"]
---
# Ajan entegrasyonu

Kovan modelleri çağırmaz; Claude Code, Codex CLI ve Gemini CLI gibi ajan CLI'larını yönetir. Her CLI bir adaptörle bağlanır: adaptör süreci tanır, profile göre başlatma komutunu üretir, hook'ları kurar ve CLI'ın ham olaylarını ortak `AgentEvent` modeline çevirir. Yeni bir CLI desteklemek yalnızca yeni bir adaptör yazmaktır (H6, NFR-14).

## Tasarım
- Kaynak: [[sdd#10. Ajan entegrasyon katmanı]] — sözleşme [[sdd#10.1 Adaptör sözleşmesi]], olay modeli [[sdd#10.2 Normalize edilmiş olay modeli]]
- CLI bölümleri: [[sdd#10.3 Claude Code adaptörü]] · [[sdd#10.4 Codex CLI adaptörü]] · [[sdd#10.5 Gemini CLI adaptörü]] · [[sdd#10.6 Generic adaptör]]
- Karar: [[0005-hook-first-agent-integration]]
- Gereksinimler: FR-07, FR-08, FR-09, FR-19 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- İlgili alanlar: [[domain-event-bridge]] · [[domain-session-state]] · [[domain-accounts]] · [[domain-approval]] · [[domain-purpose]] · [[domain-terminal-core]] · [[domain-security]]

## Veri modeli
| Table | Durum |
|---|---|
| `agent_event` | planned |

`session.agent`, `session.agent_session_id`, `session.model_id` alanları adaptör olaylarıyla güncellenir. Ayrıntı: [[schema]].

## İş kuralları
- Ajan durumu öncelikle CLI'ların resmi hook'larından alınır; terminal çıktısını yorumlamak yalnızca yedek sinyaldir.
- Elle başlatılan ajanlar (`claude`, `codex`, `gemini`) süreç ağacından algılanır (FR-08).
- Ayrıştırma hoşgörülüdür: tüm alanlar opsiyonel, bilinmeyen alanlar yok sayılır, eksik alan çökertmez.
- Her adaptör desteklediği minimum CLI sürümünü bildirir; ayarlarda "Entegrasyon sağlığı" gösterilir (hook'lar kurulu mu, son olay, CLI sürümü).
- Hook kurulumu idempotenttir; mevcut kullanıcı hook'ları korunur; Kovan girişleri `kovan-hook` imzasıyla tanınır ve kaldırılabilir.
- Claude Code: profil başına `CLAUDE_CONFIG_DIR`; status line zincirleme kurulur; çalışan oturumda model `/model <id>` enjeksiyonuyla, yalnızca oturum boşta ve istem boşken değişir; `claude --resume <id>` ile devam edilir.
- Codex: profil başına `CODEX_HOME`; hook güveni kullanıcı onayı isteyebilir ve Kovan güven kontrolünü atlatan bayrakları kullanmaz; kullanıcının Codex profillerine dokunulmaz.
- Gemini: hook'lar kullanıcı düzeyi `settings.json` dosyasına bir kez kurulur, oturum ayrımı `KOVAN_SESSION_ID` ile yapılır; OAuth profili tekil, API anahtarlı profiller çoğul.
- Generic: hook yoksa çıktı akışı `running`, 2 sn sessizlik + istem satırı `idle` sayılır.
- Kovan ajanların token'larını okumaz, OAuth akışlarını taklit etmez.
- `ToolInputSummary` yalnızca araç adı, komutun ilk kelimeleri ve dosya uzantısını taşır; içerik ve tam komut saklanmaz.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Ajan başlatıcı (profil + model + dizin), hook farkı onay ekranı, "Entegrasyon sağlığı" görünümü | [[sdd#14.1 Hesap profili yaşam döngüsü]], [[sdd#10.7 Uyumluluk matrisi ve sürüm yönetimi]] |
| Core | `AgentEvent`, `AgentKind`, `agent_event` deposu (son 500 kayıt) | [[sdd#10.2 Normalize edilmiş olay modeli]], [[sdd#8.2 Veritabanı şeması (v1)]] |
| Terminal | Süreç denetleyicinin `matches(process:)` için süreç bilgisi sağlaması | [[sdd#9.3 Süreç denetleyici (ProcessInspector)]] |
| Integration | `AgentAdapter` ve dört adaptör, hook kurulum/kaldırma, model değiştirme stratejileri, sözleşme fikstürleri | [[sdd#10.1 Adaptör sözleşmesi]], [[sdd#21.3 Adaptör sözleşme testleri]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | 0/1 | [[schema]] |
| App | yok | [[app-map]] |
| Core | yok | [[core-map]] |
| Terminal | yok | [[terminal-map]] |
| Integration | kısmen — sözleşme, Claude Code ve Codex adaptörleri (gerçek CLI ile doğrulandı, 2026-12-09), hook kurulumu, model kataloğu, oturum kaydından model ve bağlam | [[integration-map#Adapters]] |

## Açık sorular
- [ ] [REVIEW NEEDED] Q1 — Claude Code `PermissionRequest` karar çıktı biçimi: [[ROADMAP#^f0-agt-01]].
- [ ] [REVIEW NEEDED] Q2 — Codex'te çalışan oturumda ve `resume` ile model değiştirme: [[ROADMAP#^f0-agt-02]].
- [ ] [REVIEW NEEDED] Q3, Q4 — Gemini'de profil başına kullanıcı dizini ve `Notification` türleri: [[ROADMAP#^f0-agt-03]].
- [ ] [REVIEW NEEDED] `StopFailure` olayı eşleme tablosunda var, kurulan hook listesinde yok — [[integration-map#Known Issues / Gotchas]].
- [ ] [REVIEW NEEDED] Adaptör başına minimum CLI sürümü tasarımda verilmemiş.

## Son değişiklikler
- 2026-12-11 [[2026-12-11-fix-agent-adapters-asistan-modeller-yanit-girdi]] — asistan: Codex modelleri CLI'nin kendi listesinden (`codex debug models`), katalogda güncel OpenAI modelleri; Claude yalnızca okuma araçlarıyla ve MCP'siz (plan kipi yok); akan ilerleme ve süre
- 2026-12-11 [[2026-12-11-feat-agent-adapters-bagimsiz-asistan]] — yan asistan oturumdan bağımsız: kendi hesabı ve modeli, tek konuşma, öndeki sekmeyi (terminal kaydırma geçmişi ya da belge) maskeli bağlam olarak okuyor; Codex asistan kipi (`codex exec`)
- 2026-12-09 [[2026-12-09-test-integration-f0-hook-fixture-recording]] — gerçek CLI'dan hook fikstürü kaydetme aracı (yapılandırmaya dokunmadan, arındırarak) ve kayıtlı fikstür sözleşme testi; kayıt lead'de
- 2026-12-09 [[2026-12-09-docs-hook-log-findings]] — köprü günlüğü: iki CLI'ın hook'ları geliyor; Claude `SessionStart` gelmiyor, Codex `SessionStart` ilk istemle geliyor
- 2026-12-09 [[2026-12-09-fix-session-state-agent-status-badge]] — Claude Code hook'ları atladığında (klasör güveni, kurum ayarı) rozet "Starting"de kalıyordu; durum artık çıktı etkinliğinden de okunuyor
- 2026-12-09 [[2026-12-09-fix-repo-xcode-embed-kovan-hook]] — Xcode derlemesinde hook'lar ilk kez Kovan'a ulaşıyor (`kovan-hook` pakette)
- 2026-12-09 [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] — model ve bağlam CLI'ın oturum kaydından (`transcriptPath` / `transcriptEvents`); gerçek Claude Code ve Codex ile hesap oluşturma, bağlama ve işlem doğrulandı
- 2026-12-09 [[2026-12-09-fix-window-layout-cursor-dock-icon-titlebar]] — Gemini / Antigravity sonraki fazlara ertelendi; öncelik Claude Code ve Codex'in gerçek CLI ile doğrulanması
- 2026-12-09 [[2026-12-09-feat-f2-ui-04-asistan-paneli-ve-terminal-ayarlari]] — adaptör sözleşmesine yan asistan kipi (`assistantPlan`, `assistantReply`)
- 2026-12-09 [[2026-12-09-feat-f2-ui-03-mevcut-hesabi-bagla]] — mevcut hesap keşfi; başlatmada hesabı değiştiren değişkenlerin kaldırılması
