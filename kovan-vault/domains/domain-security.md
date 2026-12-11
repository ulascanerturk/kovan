---
title: Güvenlik ve gizlilik
type: domain
project: shared
domains: [security]
status: active
updated: 2026-12-11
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
| App | düzenleyici sayfası ağsız: yalnızca `kovan-editor://`, CSP, kalıcı olmayan veri deposu ([[0021-monaco-editor-tab]]) | [[app-map#Stores & Services]] |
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
- 2026-12-11 [[2026-12-11-chore-repo-surum-0-1-4]] — Kovan 0.1.4 hazırlığı; asistanın Claude çağrısı yalnızca okuma araçlarıyla ve MCP sunucusu olmadan ([[2026-12-11-fix-agent-adapters-asistan-modeller-yanit-girdi]])
- 2026-12-11 [[2026-12-11-chore-repo-surum-0-1-3]] — Kovan 0.1.3 yayımlandı (imza, notarization, EdDSA imzalı appcast doğrulandı); asistan bağlamı göndermeden önce `LogMasker` ile maskeleniyor ([[2026-12-11-feat-agent-adapters-bagimsiz-asistan]])
- 2026-12-10 [[2026-12-10-feat-repo-appcast-surum-notlari]] — appcast'te gömülü sürüm notları (ek ağ isteği yok); notsuz sürüm çıkmaz
- 2026-12-10 [[2026-12-10-feat-window-layout-markdown-onizleme]] — Markdown önizlemesi: HTML DOMPurify ile temizleniyor, uzak görsel yüklenmiyor, yerel görseller yalnızca açık dosyaların klasörlerinden; web bağlantısı yalnızca tıklanınca tarayıcıda
- 2026-12-10 [[2026-12-10-feat-window-layout-gezginden-dosya-editoru]] — düzenleyici sekmesi (Monaco) ağa çıkmaz ve diske önbellek yazmaz; kullanıcı dosyasına güvenli kaydetme ve çakışma denetimi
- 2026-12-10 [[2026-12-10-chore-repo-surum-0-1-2]] — Kovan 0.1.2 yayımlandı: düzenleyici ve Markdown önizlemesiyle ilk özellik sürümü; Sparkle ile 0.1.1 → 0.1.2 doğrulandı
- 2026-12-10 [[2026-12-10-chore-repo-surum-0-1-1]] — Kovan 0.1.1: sürümden sürüme Sparkle güncellemesi (EdDSA imzalı appcast) gerçek kurulumda doğrulandı
- 2026-12-10 [[2026-12-10-test-app-kosul-tabanli-bekleme]] — GitHub secret scanning uyarısı (#1, "Google API Key") sahte test değeri çıktı, "used in tests" ile kapatıldı; sahte anahtarlar artık çalışma anında birleştiriliyor
- 2026-12-10 [[2026-12-10-chore-repo-homebrew-tap]] — kendi Homebrew tap'i; `zap` ajan hesap dizinlerini (`~/.kovan`) ve Keychain'i bilerek tutar; tap trust
- 2026-12-10 [[2026-12-10-docs-docs-ilk-surum-v0-1-0]] — ilk sürüm: CI'da Developer ID imzası, notarization ve EdDSA imzalı appcast uçtan uca
