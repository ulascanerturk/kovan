---
title: Amaç sınıflandırma
type: domain
project: shared
domains: [purpose]
status: active
updated: 2026-12-09
description: Dokuz amaç sınıfı, sinyaller ve ağırlıklar, histerezisli karar, elle geçersiz kılma ve sekme ikonu.
aliases: [Amaç, Sekme ikonu, Sınıflandırıcı]
tags: [type/domain, domain/purpose]
related: ["[[sdd#13. Amaç sınıflandırıcı ve sekme ikonu]]", "[[schema]]", "[[HOME]]"]
---
# Amaç sınıflandırma

Kovan her oturumun ne için kullanıldığını (kod, inceleme, test, debug, doküman, deploy, refactor, araştırma, kabuk) otomatik algılar ve sekme ikonunu buna göre değiştirir. Kullanıcı onlarca sekme arasında aradığını ikonundan tanır; yanlış tahmini elle düzeltebilir.

## Tasarım
- Kaynak: [[sdd#13. Amaç sınıflandırıcı ve sekme ikonu]] — sınıflar ve ikonlar [[sdd#13.1 Sınıflar ve ikonlar]], sinyaller [[sdd#13.2 Sinyaller ve ağırlıklar]], algoritma [[sdd#13.3 Karar algoritması (histerezisli)]]
- Gereksinimler: FR-11, H4, US-06 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- Görsel kaynak: [[ui-design]] (ikon ve durum dili maketi)
- İlgili alanlar: [[domain-agent-adapters]] · [[domain-session-state]] · [[domain-window-layout]] · [[domain-settings]] · [[domain-security]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

Sonuç `session.purpose` ve `session.purpose_source` sütunlarında tutulur ([[domain-session-state]]). Puanlar kalıcı değildir.

## İş kuralları
- Sınıflar: `code`, `review`, `test`, `debug`, `docs`, `deploy`, `refactor`, `research`, `shell`; her birinin ikonu ve renk token'ı vardır.
- Sınıflandırıcı kural tabanlı, yerel ve deterministiktir; ağ çağrısı ve model çağrısı yoktur.
- Sinyaller: ilk istek anahtar kelimeleri (TR + EN, +3.0), dosya yazma araçları (code +1.0), Bash komut desenleri (+2.0), yazılan dosya uzantısı (+1.5), yalnızca okuma araçları (research +1.0), git dalı öneki (+1.0); ajan yoksa `shell` kesindir.
- Kelime eşleşmesi küçük harfe çevrilmiş ve Türkçe karakterleri katlanmış metinde yapılır.
- Histerezis: her yeni istekte puanlar 0.85 ile sönümlenir; değişim için fark ≥ 1.5 ve en az 2 olay gerekir — ikon titremez.
- Elle seçim (`inspector` ızgarası veya `kovan purpose <ad>`) otomatik değişimi durdurur; "Otomatik"e dönüş puanları korur.
- İlk ikon: ajan varsa `code`, yoksa `shell`; ilk anlamlı olaydan sonra ≤ 2 sn içinde güncellenir (H4).
- İkon değişimi 180 ms çapraz geçişle sidebar, sekme şeridi ve başlıkta eşzamanlıdır.
- İstek metni yalnızca bellekte işlenir, saklanmaz.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Amaç ikonları (şablon görüntüler, renk koddan), inspector amaç ızgarası, "Otomatik" düğmesi, geçiş animasyonu | [[sdd#13.1 Sınıflar ve ikonlar]] |
| Core | `Purpose`, `PurposeSource`, `PurposeClassifier`, sinyal ağırlık tablosu, Türkçe normalizasyon | [[sdd#13.3 Karar algoritması (histerezisli)]] |
| Terminal | — | — |
| Integration | `promptSubmitted` ve `ToolInputSummary` ile sinyal sağlama; `kovan purpose` komutu | [[sdd#10.2 Normalize edilmiş olay modeli]], [[sdd#5.2 Süreç modeli]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | yok | [[app-map]] |
| Core | var — `PurposeClassifier`, `PurposeSignals`, `TextNormalizer` | [[core-map#Purpose Classifier]] |
| Terminal | — | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [x] TR + EN anahtar kelime kökleri ve Türkçe katlama `PurposeSignals` / `TextNormalizer` içinde tanımlandı; liste tasarımdaki örneklerden geniştir — [[core-map#Purpose Classifier]].
- [ ] [REVIEW NEEDED] Uygulama yeniden açıldığında puanlar sıfırdan başlar (kalıcı değil); otomatik amaç ilk olaylarla yeniden değişebilir — istenen davranış mı?
- [ ] [REVIEW NEEDED] Git dalı öneki sinyali için dal bilgisinin kaynağı belirtilmemiş — [[domain-terminal-core]].
- [x] İlk otomatik karar `minEvents` koşulundan muaf; "≤ 2 sn" hedefi ilk açık istekte karşılanır — [[sdd#13.3 Karar algoritması (histerezisli)]].
- [ ] [REVIEW NEEDED] İki amaç uzun süre dönüşümlü istenirse ikon her istekte değişebilir (fark ≈ 1,6, eşik 1,5) — [[core-map#Known Issues / Gotchas]].

## Son değişiklikler
- 2026-12-09 [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] — branch öneki sınıflandırıcıya bağlandı (`ingest(gitBranch:)`)
- 2026-12-09 [[2026-12-09-feat-f2-ui-04-asistan-paneli-ve-terminal-ayarlari]] — ikon seçimi inspector'dan terminal ayarları penceresine taşındı
- 2026-12-08 [[2026-12-08-feat-f1-core-02-03-alan-modeli]] — sınıflandırıcı `KovanCore`'da
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
