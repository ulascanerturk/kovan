---
title: Yapılandırma ve tema
type: domain
project: shared
domains: [settings]
status: active
updated: 2026-12-10
description: config.toml ve ayarlar ekranı, temalar ve tasarım token'ları, yeniden atanabilir klavye kısayolları.
aliases: [Ayarlar, config.toml, Kısayollar, Tema]
tags: [type/domain, domain/settings]
related: ["[[sdd#19. Yapılandırma]]", "[[schema]]", "[[HOME]]"]
---
# Yapılandırma ve tema

Kullanıcı tercihleri elle düzenlenebilir bir `config.toml` dosyasında durur ve uygulamanın ayarlar ekranıyla çift yönlü senkrondur: görünüm, terminal davranışı, ajan seçenekleri, amaç sınıflandırma eşiği, klavye kısayolları ve profillerin gizli olmayan alanları.

## Tasarım
- Kaynak: [[sdd#19. Yapılandırma]]
- Tema ve token'lar: [[sdd#15.7 Tema ve tasarım token'ları]], [[sdd#Ek C — Tasarım token'ları (koyu tema)]]
- Kısayollar: [[sdd#15.8 Klavye kısayolları (varsayılan)]]
- Gereksinimler: FR-22, FR-23; NFR-11, NFR-12 — [[sdd#4. Gereksinimler]]
- İlgili alanlar: [[domain-accounts]] · [[domain-purpose]] · [[domain-approval]] · [[domain-palette]] · [[domain-security]] · [[domain-window-layout]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

Tercihler veritabanında değil dosyalardadır: `~/.config/kovan/config.toml` ve model geçersiz kılmaları için `~/.config/kovan/models.toml` — [[sdd#8.1 Dosya yerleşimi]].

## İş kuralları
- `config.toml` bölümleri: `[appearance]` (tema, yazı tipi, boyut, satır yüksekliği, ligatür), `[terminal]` (scrollback, kabuk, shell entegrasyonu, kapatma onayı), `[agents]` (`approvals_from_kovan`, `decision_timeout_ms`, `notify_on_completion_after_s`), `[agents.generic]` (desenler), `[purpose]` (`auto`, `margin`), `[keys]`, `[[profiles]]`.
- Dosya ayarlar ekranıyla çift yönlü senkrondur.
- Profillerin gizli alanları bu dosyaya yazılmaz; Keychain'de tutulur.
- Tüm kısayollar yeniden atanabilir; çakışmalar ayarlar ekranında uyarılır.
- Temalar: `dark`, `light`, `system`; açık tema koyu temayla aynı token adlarını kullanan ikinci bir settir.
- Kontrast testleri birim testlerinde otomatiktir (WCAG 4.5:1).
- Arayüz Türkçe ve İngilizce'dir (String Catalog).
- Varsayılanlar: yazı tipi JetBrains Mono 13 pt, satır yüksekliği 1.69, scrollback 10.000 satır, shell entegrasyonu açık.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Ayarlar ekranı, `KeymapService`, tema uygulaması ve `DesignTokens`, kısayol çakışma uyarısı | [[sdd#15.8 Klavye kısayolları (varsayılan)]], [[sdd#15.7 Tema ve tasarım token'ları]] |
| Core | Yapılandırma modeli ve `config.toml` okuma/yazma (paketi belirtilmemiş); sınıflandırıcı ve bildirim eşiklerinin parametreleri | [[sdd#19. Yapılandırma]] |
| Terminal | `[terminal]` ayarlarının uygulanması (scrollback, kabuk, shell entegrasyonu) | [[sdd#9.4 Shell entegrasyonu]] |
| Integration | `[agents]` ve `[agents.generic]` ayarlarının adaptörlerce kullanılması | [[sdd#10.6 Generic adaptör]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | yok | [[app-map]] |
| Core | yok | [[core-map]] |
| Terminal | yok | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [ ] [REVIEW NEEDED] Profiller hem `config.toml` hem `account_profile` tablosunda; doğruluk kaynağı ve çift yönlü senkronun çakışma kuralı belirtilmemiş — [[domain-accounts]].
- [ ] [REVIEW NEEDED] TOML okuma/yazma için kitaplık tasarımda adlandırılmamış; üçüncü taraf bağımlılık ADR gerektirir.
- [ ] [REVIEW NEEDED] Yapılandırma modelinin hangi pakette duracağı [[sdd#20.1 Depo düzeni]] içinde yok.
- [ ] [REVIEW NEEDED] Elle düzenlenen dosyada geçersiz değer bulunduğunda davranış (yok say, uyar, varsayılana dön) tanımlı değil.
- [ ] [REVIEW NEEDED] Açık tema token değerleri henüz yok (Faz 3).

## Son değişiklikler
- 2026-12-10 [[2026-12-10-feat-app-f2-ops-04-sparkle]] — Kovan menüsünde güncelleme ayarları: otomatik denetim ve beta sürümleri
- 2026-12-09 [[2026-12-09-feat-app-design-system-alignment]] — tasarım token'ları tasarım sisteminin adlarıyla (`KovanColor.Hex`), kontrast testleri; açık tema Faz 3
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
