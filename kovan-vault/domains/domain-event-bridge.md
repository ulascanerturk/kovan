---
title: Olay köprüsü
type: domain
project: shared
domains: [event-bridge]
status: active
updated: 2026-12-10
description: kovan-hook yardımcı ikilisi, Unix soketi üzerinden JSON Lines mesaj şeması ve EventBridge sunucusu.
aliases: [kovan-hook, IPC, EventBridge]
tags: [type/domain, domain/event-bridge]
related: ["[[sdd#11. Olay köprüsü]]", "[[schema]]", "[[HOME]]"]
---
# Olay köprüsü

Ajan CLI'ları hook olarak `kovan-hook` adlı küçük, durumsuz bir ikiliyi çağırır; ikili CLI'ın JSON'unu yerel bir Unix soketine iletir ve hemen çıkar. Kovan'daki `EventBridge` gelen satırı doğrular ve ilgili adaptöre verir. Bu kanal ajanın sıcak yolundadır: ajanı asla yavaşlatmamalı ve asla bozmamalıdır.

## Tasarım
- Kaynak: [[sdd#11. Olay köprüsü]] — ilkeler [[sdd#11.1 Tasarım ilkeleri]], çağrı [[sdd#11.2 Çağrı biçimi]], şema [[sdd#11.3 Mesaj şeması (JSON Lines, sürüm 1)]], sunucu [[sdd#11.4 Sunucu (EventBridge)]]
- Karar: [[0006-unix-socket-jsonl-ipc]]
- Çıkış kodları: [[sdd#Ek B]]
- İlgili alanlar: [[domain-agent-adapters]] · [[domain-approval]] · [[domain-security]] · [[domain-terminal-core]] · [[domain-session-state]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

Soket `~/Library/Application Support/Kovan/run/kovan.sock` yolundadır (0600). Normalize edilen olayların özeti `agent_event` tablosuna yazılır ([[domain-agent-adapters]]).

## İş kuralları
- **Ajanı asla yavaşlatma:** toplam bütçe 50 ms; soket 20 ms içinde bağlanmazsa olay düşürülür.
- **Ajanı asla bozma:** çıkış kodu her zaman 0; bilgilendirme olaylarında stdout'a hiçbir şey yazılmaz. Engelleme yalnızca açık karar JSON'u ile olur, çıkış koduyla değil.
- **Durumsuz:** yapılandırma yalnızca `KOVAN_SESSION_ID`, `KOVAN_TOKEN`, `KOVAN_SOCKET` ortam değişkenlerinden; yoksa (varsa `--chain` komutu çalıştırılır ve) `exit 0`.
- stdin en fazla 1 MiB okunur; `--chain` komutu aynı stdin ile çalıştırılır ve çıktısı aynen aktarılır.
- Mesajlar satır başına bir JSON nesnesidir, şema sürümü `v: 1`; istek `hook_event`, yanıt `decision`.
- Sunucu her satırda oturumu, belirteci (sabit zamanlı karşılaştırma) ve karşı uç PID'sinin o oturumun süreç ağacında olduğunu doğrular.
- Geri basınç: oturum başına 256 olaylık kuyruk; taşmada en eski `toolDidRun` olayları birleştirilir.
- Karar yalnızca `wantsDecision` olan isteklere ve yalnızca kullanıcı UI'da karar verdiyse yazılır; zaman aşımında `ask` döner.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | — (kararlar [[domain-approval]] üzerinden) | — |
| Core | — | — |
| Terminal | Her oturuma `KOVAN_SESSION_ID`, `KOVAN_TOKEN`, `KOVAN_SOCKET`, `KOVAN_HOOK` enjeksiyonu; PID doğrulaması için süreç ağacı | [[sdd#9.2 Ortam değişkenleri (her oturuma enjekte edilir)]] |
| Integration | `KovanIPC` mesaj şeması (`Codable`), `EventBridge` aktörü, `kovan-hook` ikilisi | [[sdd#11.3 Mesaj şeması (JSON Lines, sürüm 1)]], [[sdd#11.4 Sunucu (EventBridge)]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | yok | [[app-map]] |
| Core | yok | [[core-map]] |
| Terminal | yok | [[terminal-map]] |
| Integration | var — şema, `EventBridge`, `SessionRegistry`, `kovan-hook`; uygulamaya bağlanması eksik | [[integration-map#EventBridge]] |

## Açık sorular
- [ ] [REVIEW NEEDED] "Statik bağlı tek ikili" ve < 5 ms başlatma hedefi Swift ile ölçülmeli; Apple platformlarında Swift çalışma zamanı statik bağlanmaz — [[integration-map#Known Issues / Gotchas]].
- [ ] [REVIEW NEEDED] 50 ms toplam bütçe ile karar bekleme (`--decision-timeout`) arasındaki ilişki: karar beklenen çağrılarda üst sınır ne olacak — [[domain-approval]].
- [ ] [REVIEW NEEDED] Uygulama güncellendiğinde kullanıcı profillerinde kurulu eski hook girişleri ve mutlak `kovan-hook` yolu nasıl güncel tutulacak, tasarımda belirtilmemiş.

## Son değişiklikler
- 2026-12-10 [[2026-12-10-chore-repo-ilk-genel-yayin]] — köprü sayaç testlerindeki zamanlama yarışları giderildi (CI'da ortaya çıktı)
- 2026-12-09 [[2026-12-09-fix-session-state-agent-status-badge]] — köprüye ulaşan ve reddedilen hook olayları birleşik günlüğe yazılıyor (yük olmadan)
- 2026-12-09 [[2026-12-09-fix-repo-xcode-embed-kovan-hook]] — Xcode derlemesi `kovan-hook`'u `Contents/Helpers`'a gömüyor; önceden hiçbir hook köprüye ulaşmıyordu
- 2026-12-09 [[2026-12-09-feat-f2-ui-02-karttan-karar]] — karar yanıtlayıcısı uygulamada bağlandı; bekleme süreleri sıralandı
- 2026-12-09 [[2026-12-09-fix-uzun-soket-yolu]] — uzun veri klasörü yolunda soket için kısa yedek yol; uçtan uca doğrulama betiği
- 2026-12-09 [[2026-12-09-feat-ajan-oturumlarini-bagla]] — köprü uygulamada çalışıyor: oturum kaydı, eş süreç denetimi, olayların store'a iletimi
- 2026-12-08 [[2026-12-08-feat-f1-agt-02-ipc-ve-kovan-hook]] — mesaj şeması, `EventBridge`, `kovan-hook`
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
