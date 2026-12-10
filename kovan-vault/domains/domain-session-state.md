---
title: Oturum durumu ve bildirimler
type: domain
project: shared
domains: [session-state]
status: active
updated: 2026-12-11
description: Oturum durum makinesi, sinyal önceliği, okunmadı işareti, grup ve durum çubuğu toplamları ve bildirim politikası.
aliases: [Durum makinesi, Bildirim, Oturum]
tags: [type/domain, domain/session-state]
related: ["[[sdd#12. Oturum durum makinesi]]", "[[schema]]", "[[HOME]]"]
---
# Oturum durumu ve bildirimler

Her oturumun bir durumu vardır: başlıyor, boşta, çalışıyor, onay bekliyor, girdi bekliyor, tamamlandı, hata, çıktı. Bu durum sekmede, grup başlığında ve durum çubuğunda yansır; ekip lideri onay bekleyen ajanı o sekmeye gitmeden görür. Durum, ajan olaylarından ve terminal sinyallerinden saf bir fonksiyonla türetilir.

## Tasarım
- Kaynak: [[sdd#12. Oturum durum makinesi]] — geçişler [[sdd#12.1 Durumlar ve geçişler]], kurallar [[sdd#12.2 Kurallar]], bildirimler [[sdd#12.3 Bildirim politikası]]
- Olay → UI etkisi: [[sdd#Ek A — Normalize olay → UI etkisi]]
- Gereksinimler: FR-10, FR-15, FR-16; US-02, US-04 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- İlgili alanlar: [[domain-agent-adapters]] · [[domain-event-bridge]] · [[domain-terminal-core]] · [[domain-approval]] · [[domain-purpose]] · [[domain-window-layout]]

## Veri modeli
| Table | Durum |
|---|---|
| `session` | planned |

`session.status` ve `session.unread_done` bu alanın çıktısıdır. Ayrıntı: [[schema]].

## İş kuralları
- Durumlar: `starting`, `idle`, `running`, `awaitingApproval`, `awaitingInput`, `completed`, `failed`, `exited` (FR-10).
- `reduce(durum, olay) → (yeni durum, yan etkiler)` saf fonksiyondur; yan etkiler bildirim, Dock rozeti, ses ve okunmadı işaretidir.
- Öncelik: hook olayları > OSC sinyalleri > sezgisel çıkarımlar. Son 30 sn içinde hook olayı gelen oturumda sezgisel geçişler devre dışıdır.
- `completed` oturum görünür değilken oluşursa `hasUnreadCompletion = true`; oturum görüntülenince temizlenir ve durum `idle` olur.
- Grup başlığı: oturumlarından biri `running` ise yeşil nabız; `awaitingApproval` / `awaitingInput` varsa bal sarısı nokta. Durum çubuğu global sayımları gösterir.
- Düz kabuk sekmelerinde durum OSC 133 sinyallerinden türetilir (istem → `idle`, komut → `running`, çıkış kodu → `completed` / `failed`).
- Bildirimler görünürlüğe göre değişir: onay beklerken görünür oturumda kart, görünmezde sidebar rozeti, uygulama arka plandayken macOS bildirimi + Dock rozeti. Tamamlanma bildirimi yalnızca en az 30 sn süren turlar için (ayarlanabilir).
- Bildirime tıklamak ilgili oturuma odaklanır (`userInfo.sessionID`).

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Durum noktası, grup başlığı göstergeleri, durum çubuğu sayımları, `NotificationService` (`UNUserNotificationCenter`, Dock rozeti), ⌘⇧U | [[sdd#12.3 Bildirim politikası]], [[sdd#15.2 Sidebar uygulaması]] |
| Core | `SessionStatus`, `SessionStateMachine.reduce`, yan etki değerleri, bildirim matrisi, toplama kuralları | [[sdd#12.2 Kurallar]] |
| Terminal | OSC 133 A/B/C/D ve süreç çıkışı sinyalleri | [[sdd#9.4 Shell entegrasyonu]] |
| Integration | Adaptörlerin CLI olaylarını durum etkisi olan `AgentEvent`'lere çevirmesi | [[sdd#10.3 Claude Code adaptörü]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | 0/1 | [[schema]] |
| App | yok | [[app-map]] |
| Core | var — `SessionStateMachine.reduce`, `SideEffect`, tam geçiş tablosu testleri | [[core-map#State Machine]] |
| Terminal | yok | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [x] `reduce` girdisi `SessionInput`; zaman ve görünürlük `ReduceContext` ile — [[0013-shared-types-and-reducer-input]].
- [x] Süreç her durumdan `exited`'a geçer; tablo tamdır — [[0013-shared-types-and-reducer-input]].
- [x] Geri yüklenen oturum `exited` olarak yüklenir — [[0013-shared-types-and-reducer-input]].
- [ ] [REVIEW NEEDED] Onay reddedildiğinde (`deny`) durumun `running`'e mi döneceği diyagramda "karar verildi" olarak tek geçişle verilmiş; CLI davranışı Q1 ile birlikte doğrulanmalı.

## Son değişiklikler
- 2026-12-11 [[2026-12-11-feat-window-layout-yan-yana-sekmeler]] — bölmenin öteki terminali ekranda sayılıyor (`shownBeside`): çizmeye devam ediyor, okunmadı işareti ve bildirim almıyor
- 2026-12-09 [[2026-12-09-docs-hook-log-findings]] — rozet gerçek CLI'larda doğrulandı; ilk isteme kadarki `starting` boşluğunun nedeni bulundu
- 2026-12-09 [[2026-12-09-fix-session-state-agent-status-badge]] — ajan sekmesinin durumu hook gelmese de terminal etkinliğinden çıkarılıyor; status line verisi sezgiyi artık susturmuyor
- 2026-12-09 [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] — oturumun branch'i Kovan'ca okunuyor ve olaylarda yenileniyor; oturum kaydından model ve bağlam
- 2026-12-09 [[2026-12-09-fix-inceleme-bulgulari]] — inceleme bulgularının düzeltilmesi
- 2026-12-09 [[2026-12-09-feat-f2-ui-01-oturumu-yeniden-baslat]] — biten oturumu yerinde yeniden başlatma, ajan sohbetini sürdürme
- 2026-12-09 [[2026-12-09-feat-f1-ui-08-bildirimler-ve-rozetler]] — bildirim servisi, Dock rozeti, dikkat işaretleri
- 2026-12-09 [[2026-12-09-feat-ajan-oturumlarini-bagla]] — ajan olayları durum makinesine bağlandı (`SessionStore.apply`)
- 2026-12-08 [[2026-12-08-feat-f1-core-02-03-alan-modeli]] — durum makinesi ve yan etkiler `KovanCore`'da
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
