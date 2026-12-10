---
title: Onay akışı
type: domain
project: shared
domains: [approval]
status: active
updated: 2026-12-10
description: Ajanın onay isteğinin hook'tan karta ulaşması, kararın yerel UI'dan CLI'a iletilmesi ve zaman aşımı davranışı.
aliases: [Onay kartı, Karar]
tags: [type/domain, domain/approval]
related: ["[[sdd#15.5 Onay kartı]]", "[[schema]]", "[[HOME]]"]
---
# Onay akışı

Bir ajan araç çalıştırmak için izin istediğinde kullanıcı bunu o sekmeye gitmeden bildirim ve rozetle görür; sekmeye geçince terminal çıktısının altındaki karttan karar verir. Akış bütün katmanları keser: CLI hook'u → `kovan-hook` → EventBridge → durum makinesi → kart → karar → aynı bağlantı üzerinden CLI.

## Tasarım
- Kaynak: [[sdd#15.5 Onay kartı]]
- Karar iletimi: [[sdd#11.2 Çağrı biçimi]], [[sdd#11.3 Mesaj şeması (JSON Lines, sürüm 1)]], [[sdd#11.4 Sunucu (EventBridge)]]
- Adaptör yeteneği: `ApprovalCapability` — [[sdd#10.1 Adaptör sözleşmesi]]
- Gereksinimler: FR-16, FR-17 (Önemli); US-04 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- İlgili alanlar: [[domain-event-bridge]] · [[domain-agent-adapters]] · [[domain-session-state]] · [[domain-security]] · [[domain-settings]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

Bekleyen onay çalışma zamanı durumudur (`SessionRuntime.pendingApproval`); kalıcı değildir.

## İş kuralları
- `approvalRequested` olayı oturumu `awaitingApproval` durumuna geçirir; bildirim politikası görünürlüğe göre kart, sidebar rozeti ya da macOS bildirimi + Dock rozeti üretir.
- Kart terminal çıktısının altındadır (scrollback'in sonunda, akışın üzerinde değil): araç adı, tek satır komut, adaptörün açıklaması.
- Düğmeler: **Evet, çalıştır** (⏎) → `allow/once`; **Bu oturumda hep izin ver** → `allow/session`; **Hayır, başka yol dene** (esc) → `deny`.
- Adaptörün yeteneği `none` ise düğmeler gizlenir, kart "Onay terminalde bekleniyor" der ve odak terminale verilir.
- Kararlar yalnızca UI'dan çıkar: soket istemcisi karar isteyebilir, veremez.
- Karar yalnızca kullanıcı ayarlarda "Onayları Kovan'dan ver" (`approvals_from_kovan`, varsayılan kapalı) açtıysa beklenir; zaman aşımında `ask` döner ve CLI kendi istemini gösterir.
- Hook karar döndürmezse CLI kendi onay akışını gösterir; Kovan yalnızca kartı ve bildirimi gösterir.
- `keystrokes` yeteneği (tuş göndererek onay) kırılgandır ve özellik bayrağı arkasındadır.
- ⌘⇧U sıradaki onay bekleyen oturuma gider.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Onay kartı, `SessionStore.resolveApproval`, ⌘⇧U, bildirimden oturuma odak | [[sdd#15.5 Onay kartı]], [[sdd#20.3 Store'lar (özet API)]] |
| Core | `approvalRequested` geçişi ve yan etkileri; `ApprovalRequest` / `ApprovalDecision` tipleri | [[sdd#12.1 Durumlar ve geçişler]] |
| Terminal | — | — |
| Integration | `PermissionRequest` eşlemesi, `wantsDecision` ve `decision` mesajları, karar bekleme ve zaman aşımı, `ApprovalCapability` | [[sdd#11.4 Sunucu (EventBridge)]], [[sdd#10.3 Claude Code adaptörü]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | yok | [[app-map]] |
| Core | yok | [[core-map]] |
| Terminal | — | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [x] Q1 — Claude Code `PermissionRequest` karar çıktısı belgeden alındı ve adaptörde uygulandı; karar yazmayan hook'un davranışı ve oturum kapsamlı izin kayıtlı fikstürle doğrulanacak — [[integration-map#Known Issues / Gotchas]].
- [ ] [REVIEW NEEDED] `decision_timeout_ms` varsayılanı 0 (bekleme yok); "Onayları Kovan'dan ver" açıldığında bekleme süresi ne olacak ve CLI'ın kendi hook zaman aşımıyla nasıl bağdaşacak, belirtilmemiş — [[domain-event-bridge]].
- [ ] [REVIEW NEEDED] Yol haritasında karttan karar verme Faz 2'de; MVP'de (Faz 1) kartın yalnızca bilgilendirme olarak mı gösterileceği netleşmeli — [[sdd#24. Yol haritası]].
- [ ] [REVIEW NEEDED] `allow/session` kapsamının CLI tarafındaki karşılığı adaptör başına doğrulanmalı.

## Son değişiklikler
- 2026-12-10 [[2026-12-10-test-app-kosul-tabanli-bekleme]] — karttan karar süresinin testleri koşul tabanlı beklemede (CI'da zamanlayıcı geç çalışınca kırılıyordu)
- 2026-12-09 [[2026-12-09-test-integration-f0-hook-fixture-recording]] — kaydedici karar yazmaz: karar yazmayan `PermissionRequest` hook'unda CLI'ın davranışı (Q1) kayıt oturumunda gözlenecek
- 2026-12-09 [[2026-12-09-fix-ikinci-inceleme-bulgulari]] — ikinci inceleme bulgularının düzeltilmesi
- 2026-12-09 [[2026-12-09-feat-f2-ui-02-karttan-karar]] — karttan karar verme (profil başına, deneysel)
- 2026-12-09 [[2026-12-09-feat-f1-ui-08-bildirimler-ve-rozetler]] — onay bekleme kartı (kararsız sürüm)
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
