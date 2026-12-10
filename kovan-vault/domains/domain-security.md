---
title: Güvenlik ve gizlilik
type: domain
project: shared
domains: [security]
status: active
updated: 2026-12-10
description: Gizli anahtarların saklanması, IPC doğrulaması, hook kurulum güvenliği, kaçış dizisi korumaları ve veri minimizasyonu.
aliases: [Keychain, Tehdit modeli, Gizlilik]
tags: [type/domain, domain/security]
related: ["[[sdd#18. Güvenlik ve gizlilik]]", "[[schema]]", "[[HOME]]"]
---
# Güvenlik ve gizlilik

Kovan kullanıcının API anahtarlarını taşır, ajan CLI'larının yapılandırmasına yazar ve keyfi süreç başlatır; App Sandbox dışında çalışır. Güveni varsayılan olarak hiçbir veriyi dışarı göndermeyerek, gizli anahtarları yalnızca Keychain'de tutarak ve her yerel kanalı doğrulayarak kazanır.

## Tasarım
- Kaynak: [[sdd#18. Güvenlik ve gizlilik]] — platform [[sdd#18.1 Platform]], tehdit modeli [[sdd#18.2 Tehdit modeli (özet)]], veri minimizasyonu [[sdd#18.3 Veri minimizasyonu]]
- Kararlar: [[0004-keychain-secrets]], [[0007-developer-id-distribution]]
- Gözlemlenebilirlik sınırları: [[sdd#23. Gözlemlenebilirlik]]
- Gereksinimler: NFR-09, NFR-10; H3 — [[sdd#4.2 Fonksiyonel olmayan gereksinimler]]
- İlgili alanlar: [[domain-accounts]] · [[domain-event-bridge]] · [[domain-agent-adapters]] · [[domain-approval]] · [[domain-terminal-core]] · [[domain-settings]]

## Veri modeli
| Table | Durum |
|---|---|
| (kendi tablosu yok) | — |

İlgili sütunlar: `account_profile.secret_refs_json` (yalnızca Keychain referansı), `agent_event.summary` (≤ 120 karakter, arındırılmış), `agent_event.payload_json` (yalnızca debug modunda).

## İş kuralları
- Gizli anahtarlar yalnızca macOS Keychain'dedir (servis `app.kovan.account`, hesap = profil UUID); veritabanında yalnızca referans tutulur.
- Gizli değerler yalnızca çocuk sürecin `execve` ortamına girer; Kovan'ın kendi ortamına, loglara, veritabanına, `config.toml`'a, çökme raporlarına ve teşhis paketine yazılmaz.
- Loglarda `sk-…` ve `AIza…` desenleri maskelenir.
- Soket 0600 izinlidir; her mesaj oturum belirteci (sabit zamanlı karşılaştırma) ve `LOCAL_PEERPID` süreç ağacı doğrulamasından geçer.
- Kararlar yalnızca UI'dan verilir; soket istemcisi karar veremez.
- Hook kurulumu atomik yazılır, yedeklenir, fark gösterilir, tek tıkla kaldırılır.
- OSC 52 pano yazma varsayılan olarak sorar; OSC 8 bağlantıları ⌘+tık ve şema beyaz listesiyle (`http`, `https`, `file`) açılır.
- Parola istemlerinde `EnableSecureEventInput` açılır; composer geçmişine yazılmaz.
- Kovan ağ çağrısı yapmaz (kapatılabilir güncelleme denetimi hariç); telemetri ve çökme raporları varsayılan kapalıdır. İkinci istisna (2026-12-10): sağ paneldeki uzak gezgin. Yalnızca oturum ve makine başına açık onaydan sonra, kullanıcının kendi `ssh`'ıyla çalışır: `BatchMode=yes` (parola ve host anahtarı sorulmaz, kimlik bilgisi görülmez), yönlendirme ve yerel / uzak komut kapalı, salt okunur listeleme; uzak çıktı güvenilmez girdi sayılır, hiçbir şey saklanmaz. Terminalde geçilen başka bir kullanıcı (`sudo -i`) olarak listeleme ikinci bir onay ister ve yalnızca parolasız `sudo -n` ya da o kullanıcının anahtarıyla yapılır — [[0016-remote-explorer-over-ssh]].
- İstek metinleri ve araç girdileri yalnızca sınıflandırma için bellekte işlenir.
- Debug modu (payload saklama) açıkça etkinleştirilir ve 24 saat sonra kendiliğinden kapanır.
- Teşhis paketi sürümleri, entegrasyon sağlığını, son 200 olay özetini ve sayaçları içerir; ortam değişkenleri ve istek metinleri dahil edilmez; kullanıcı paketi görüp elle paylaşır.
- Platform: Hardened Runtime açık, JIT yok, kitaplık doğrulaması açık; App Sandbox kapalı; Developer ID imzası + notarization.
- Geliştirme ve testler gerçek `~/.claude`, `~/.codex`, `~/.gemini`, `~/.kovan` dizinlerine ve giriş anahtarlığına dokunmaz (proje kuralı).

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | OSC 52 izin istemi, OSC 8 ⌘+tık ve şema denetimi, güvenli giriş, teşhis paketi komutu, hook farkı onayı | [[sdd#18.2 Tehdit modeli (özet)]], [[sdd#23. Gözlemlenebilirlik]] |
| Core | Keychain sarmalayıcı, log maskeleme, `agent_event` özet arındırma ve saklama politikası, debug modu zamanlayıcısı | [[sdd#18.3 Veri minimizasyonu]] |
| Terminal | Gizli değerlerin yalnızca `SpawnSpec.environment` ile çocuk sürece geçmesi; argümanların saklanmaması | [[sdd#9.2 Ortam değişkenleri (her oturuma enjekte edilir)]] |
| Integration | Soket izinleri, belirteç ve PID doğrulaması, atomik ve geri alınabilir hook kurulumu, fikstürlerin arındırılması | [[sdd#11.4 Sunucu (EventBridge)]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | — | [[schema]] |
| App | yok | [[app-map]] |
| Core | var — `KeychainSecretStore`, `LogMasker`, olay özeti arındırma ve saklama politikası | [[core-map#Security]] |
| Terminal | yok | [[terminal-map]] |
| Integration | yok | [[integration-map]] |

İmzalama, notarization ve güncelleme güvenliği: [[workspace-map#Signing & Distribution]].

## Açık sorular
- [x] Maskeleme desenleri `LogMasker` kural tablosunda tanımlandı (anahtar atamaları, `Authorization: Bearer`, `sk-…`, `AIza…`) — [[core-map#Security]].
- [ ] [REVIEW NEEDED] İsteğe bağlı çökme raporları için sağlayıcı ya da mekanizma seçilmemiş.
- [ ] [REVIEW NEEDED] `KOVAN_TOKEN` çocuk sürecin ortamında durduğu için aynı kullanıcıya ait başka süreçlerce okunabilir; `LOCAL_PEERPID` doğrulamasının bunu ne ölçüde kapattığı tehdit modelinde açıkça değerlendirilmeli.
- [ ] [REVIEW NEEDED] Çok hesap kullanımına ilişkin sağlayıcı koşulları bilgi notu yazılmadı — [[domain-accounts]].

## Son değişiklikler
- 2026-12-10 [[2026-12-10-chore-repo-surum-0-1-1]] — Kovan 0.1.1: sürümden sürüme Sparkle güncellemesi (EdDSA imzalı appcast) gerçek kurulumda doğrulandı
- 2026-12-10 [[2026-12-10-test-app-kosul-tabanli-bekleme]] — GitHub secret scanning uyarısı (#1, "Google API Key") sahte test değeri çıktı, "used in tests" ile kapatıldı; sahte anahtarlar artık çalışma anında birleştiriliyor
- 2026-12-10 [[2026-12-10-chore-repo-homebrew-tap]] — kendi Homebrew tap'i; `zap` ajan hesap dizinlerini (`~/.kovan`) ve Keychain'i bilerek tutar; tap trust
- 2026-12-10 [[2026-12-10-docs-docs-ilk-surum-v0-1-0]] — ilk sürüm: CI'da Developer ID imzası, notarization ve EdDSA imzalı appcast uçtan uca
- 2026-12-10 [[2026-12-10-chore-repo-ilk-genel-yayin]] — genel depo açıldı; gerçek Developer ID imzası ve notarization yerelde doğrulandı
- 2026-12-10 [[2026-12-10-chore-repo-f2-ops-05-depo-hazirligi]] — SECURITY.md (özel güvenlik açığı bildirimi), DCO denetimi; genel geçmiş tek başlangıç commit'iyle
- 2026-12-10 [[2026-12-10-feat-app-f2-ops-04-sparkle]] — güncelleme denetimi Sparkle ile: yalnızca yapılandırılmış paketli derlemede ve kullanıcının izniyle; EdDSA imzası zorunlu
- 2026-12-10 [[2026-12-10-feat-ci-f2-ops-03-imza-notarization]] — Developer ID imzası ve notarization zinciri (`scripts/release.sh`, ADR-0019); sırlar yalnızca Keychain ve CI sırlarında
- 2026-12-10 [[2026-12-10-chore-repo-f2-ops-02-gecmis-denetimi]] — geçmiş denetimi; genel depo filtrelenmiş dışa aktarım ve push öncesi denetim (ADR-0018); anahtar dosyaları .gitignore'da
- 2026-12-10 [[2026-12-10-docs-docs-f2-ops-01-lisans-adr]] — lisans kararı: Apache-2.0 + DCO; dağıtım kanallarının sırası ADR-0007'de
- 2026-12-10 [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]] — başka uzak kullanıcı olarak listeleme yalnızca ikinci onayla, parolasız sudo ya da o kullanıcının anahtarıyla; parola asla
- 2026-12-10 [[2026-12-10-feat-window-layout-sag-panel-sekmeleri-gezgin]] — uzak gezgin için ağ kuralına onaylı, salt okunur ssh istisnası (ADR-0016)
- 2026-12-09 [[2026-12-09-feat-f2-ui-03-mevcut-hesabi-bagla]] — bağlanan hesabın dizini silinmez; durum dosyasından yalnızca e-posta ve kuruluş okunur
- 2026-12-08 [[2026-12-08-feat-f1-core-04-05-kalicilik-guvenlik]] — kalıcılık ve güvenlik paketleri
- 2026-12-08 [[2026-12-08-docs-init-references]] — alan notu oluşturuldu
