---
title: Hesap ve model yönetimi
type: domain
project: shared
domains: [accounts]
status: active
updated: 2026-12-09
description: Hesap profili yaşam döngüsü ve izolasyonu, model kataloğu, model/hesap değiştirme semantiği ve kullanım göstergeleri.
aliases: [Hesap, Profil, Model kataloğu]
tags: [type/domain, domain/accounts]
related: ["[[sdd#14. Hesap ve model yönetimi]]", "[[schema]]", "[[HOME]]"]
---
# Hesap ve model yönetimi

Kovan'ın çıkış noktası birden çok hesabı ve modeli aynı anda kullanabilmektir: iş hesabı ile kişisel hesap ayrı tutulur, bazı işlerde API anahtarlı başka sağlayıcılar kullanılır. Her hesap kendi yapılandırma dizini ve gizli anahtarıyla izole bir profildir; her oturumun hangi sağlayıcı, model ve hesapla çalıştığı her zaman görünür.

## Tasarım
- Kaynak: [[sdd#14. Hesap ve model yönetimi]] — yaşam döngüsü [[sdd#14.1 Hesap profili yaşam döngüsü]], katalog [[sdd#14.2 Model kataloğu]], değiştirme [[sdd#14.3 Değiştirme semantiği]], kullanım [[sdd#14.4 Kullanım göstergeleri]]
- Rozet kuralları: [[sdd#Ek D — Hesap rozeti ve renk kuralları]]
- Gereksinimler: FR-06, FR-07, FR-12, FR-14; H2, H3; US-01, US-03, US-05, US-07 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- İlgili alanlar: [[domain-agent-adapters]] · [[domain-security]] · [[domain-palette]] · [[domain-settings]] · [[domain-window-layout]]

## Veri modeli
| Table | Durum |
|---|---|
| `account_profile` | planned |

`session.account_id`, `model_id`, `model_display` ve bağlam sütunları (`ctx_*`, `cost_usd`) bu alanla ilişkilidir. Model kataloğu tablo değil, paketle gelen `models.json` dosyasıdır. Ayrıntı: [[schema]].

## İş kuralları
- Profil: ad, rozet harfi, renk, sağlayıcı, ajan türü, plan etiketi, yapılandırma dizini, gizli olmayan ortam değişkenleri, Keychain referansları, varsayılan model.
- İzolasyon: her profil kendi dizininde yaşar (`~/.kovan/profiles/<profil>/…`) ve oturum o dizini gösteren değişkenle başlatılır; hesaplar arası sızıntı olmaz (H3).
- OAuth tabanlı CLI'larda giriş CLI'ın kendi akışıyla, bir "giriş oturumu" sekmesinde yapılır; Kovan token'lara dokunmaz. API anahtarı Keychain'e yazılır, profilde yalnızca referans kalır.
- Hook kurulumu fark gösterilip onay alınarak yapılır; "Bağlantıyı test et" CLI'ı `--version` ile çalıştırır.
- Profil silinince hook'lar kaldırılır ve Keychain girdisi silinir; profil dizinini silmek isteğe bağlı ve açık onaylıdır.
- Hesaplar yalnızca renkle değil harfle de ayrılır; aynı harf iki profile verilemez.
- Model kataloğu yalnızca görüntüleme ve seçim içindir; doğruluk kaynağı CLI'dır ve `modelChanged` olayı her zaman kazanır. Katalog uzaktan güncellenmez.
- Model değiştirme (⌘⇧M) adaptörün stratejisine göre: canlı enjeksiyon, `resume` ile yeniden başlatma ya da yeni sekme; palet uygulanacak stratejiyi açıkça yazar.
- Hesap değiştirme (⌘⇧A) her zaman yeni süreç gerektirir; varsayılan olarak aynı dizinde yeni hesapla yeni sekme açılır, eski sekme korunur.
- Kullanım göstergeleri yalnızca CLI'ın sağladığı verilerden beslenir; veri yoksa "Veri yok" gösterilir. Kovan sağlayıcı web panellerini kazımaz.

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Profil oluşturma sihirbazı, hesap rozeti, bölme başlığındaki model/hesap düğmeleri, inspector'da bağlam ve kullanım, `AccountStore` | [[sdd#14.1 Hesap profili yaşam döngüsü]], [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]] |
| Core | `AccountProfile`, `ProviderKind`, `ContextUsage`, `account_profile` deposu, Keychain sarmalayıcı | [[sdd#7.2 Swift tipleri]], [[0004-keychain-secrets]] |
| Terminal | Profilin izolasyon değişkenini ve Keychain'den gelen anahtarı çocuk sürece enjekte etme | [[sdd#9.2 Ortam değişkenleri (her oturuma enjekte edilir)]] |
| Integration | `launchSpec(profile:model:…)`, hook kurulumu, model kataloğu (`models.json`), status line köprüsünden `contextUpdated` | [[sdd#10.3 Claude Code adaptörü]], [[sdd#14.2 Model kataloğu]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | 0/1 | [[schema]] |
| App | yok | [[app-map]] |
| Core | var — `AccountProfile`, `AccountRepository`, `SecretStore` | [[core-map#Repositories]] |
| Terminal | yok | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [ ] [REVIEW NEEDED] Profiller hem `account_profile` tablosunda hem `config.toml` içindeki `[[profiles]]` bloklarında tanımlı; hangisi doğruluk kaynağı ve çift yönlü senkronun çakışma kuralı ne, tasarımda belirtilmemiş — [[domain-settings]].
- [ ] [REVIEW NEEDED] `config.toml` örneğinde profil kimliği `id = "sirket"` (kısa ad) iken tabloda ve Keychain hesabında kimlik UUID; iki kimliğin ilişkisi netleşmeli.
- [ ] [REVIEW NEEDED] `account_profile.sort_index` sütununun Swift karşılığı yok — [[schema#Known Issues / Gotchas]].
- [ ] [REVIEW NEEDED] Q3 — Gemini'de OAuth profillerini ayırmanın resmi yolu: [[ROADMAP#^f0-agt-03]].
- [ ] [REVIEW NEEDED] Katalogdaki model kimlikleri ve bağlam boyutları örnek; yayın öncesinde sağlayıcı belgeleriyle güncellenecek.
- [ ] [REVIEW NEEDED] Çok hesap kullanımının sağlayıcı koşullarını hatırlatan bilgi notunun metni ve yeri belirlenmemiş (risk tablosu, [[sdd#25.1 Riskler]]).

## Son değişiklikler
- 2026-12-09 [[2026-12-09-feat-f2-ui-03-mevcut-hesabi-bagla]] — mevcut Claude hesabını kısa kodla bağlama
- 2026-12-09 [[2026-12-09-feat-f2-agt-01-codex-adaptoru]] — Codex hesapları oluşturulup başlatılabiliyor
- 2026-12-09 [[2026-12-09-feat-hooklari-yeniden-kur]] — mevcut profilde hook'ları yeniden kurma
- 2026-12-09 [[2026-12-09-fix-inceleme-bulgulari]] — inceleme bulgularının düzeltilmesi
- 2026-12-09 [[2026-12-09-feat-f1-ui-06-kullanim-gostergeleri]] — hesap kullanım çubukları; başlatıcıda desteklenmeyen hesaplar kapalı
- 2026-12-09 [[2026-12-09-test-kabul-senaryolari-ve-olcumler]] — 3×3 iki hesaplı sızıntı denetimi (`scripts/e2e-agent.sh`)
- 2026-12-09 [[2026-12-09-feat-f1-ui-09-profil-ekrani-ve-baslatici]] — hesaplar ekranı, profil formu, hook farkı onayı, ajan başlatıcı (⌘T)
- 2026-12-09 [[2026-12-09-feat-model-ve-hesap-degistirme]] — model ve hesap değiştirme (`switchModel`, `switchAccount`), başlık menüleri
- 2026-12-09 [[2026-12-09-feat-ajan-oturumlarini-bagla]] — `AccountStore` kaydetme / silme / kullanım; ajan sekmesi hesap profiliyle açılıyor
- 2026-12-08 [[2026-12-08-feat-f1-agt-04-profil-ve-baslatici]] — profil dizinleri, başlatıcı, rozet harfi doğrulaması
- 2026-12-08 [[2026-12-08-feat-f1-core-04-05-kalicilik-guvenlik]] — kalıcılık ve güvenlik paketleri
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
