---
title: Sürüm imzası, notarization ve DMG
type: runbook
project: workspace
domains: [security]
status: active
updated: 2026-12-10
description: Developer ID sertifikası, notarytool profili ve Sparkle EdDSA anahtarının bir kerelik kurulumu, scripts/release.sh ile imzalı ve notarize DMG, scripts/appcast.sh ile imzalı appcast, doğrulama ve CI sırları (ADR-0019, ADR-0020).
aliases: [Sürüm imzası, Notarization, Release signing]
tags: [type/runbook, project/workspace]
related: ["[[0019-release-from-swiftpm-build]]", "[[0020-sparkle-updates]]", "[[0007-developer-id-distribution]]", "[[ROADMAP#^f2-ops-03]]", "[[workspace-map#Signing & Distribution]]", "[[public-export]]", "[[HOME]]"]
---
# Sürüm imzası, notarization ve DMG

Karar: [[0019-release-from-swiftpm-build]]. `codesign` ve `notarytool` adımları lead'in onayıyla çalışır. Sırlar (parola, `.p12`, `.p8`) Keychain'de ya da CI sırlarında durur; sohbete, depoya ya da kasaya yazılmaz.

## 1. Bir kerelik kurulum (Apple Developer hesabı)
| Ne | Nereden |
|---|---|
| **Team ID** (10 karakter) | developer.apple.com/account → *Membership details* |
| **Developer ID Application sertifikası** | **Kolay yol:** Xcode → Settings → *Accounts* → Apple Account → *Manage Certificates…* → **+** → *Developer ID Application*. Özel anahtar login Keychain'ine yazılır.<br>**Alternatif:** Keychain Access → Certificate Assistant → *Request a Certificate From a Certificate Authority* (diske), sonra developer.apple.com/account/resources/certificates → **+** → *Developer ID Application* → CSR'ı yükle → `.cer`'i indirip aç |
| **Sertifika yedeği** | Keychain Access → *My Certificates* → sertifika → *Export…* → `.p12`, güçlü parola. Güvenli yerde saklanır; CI sırrı olur |
| **Notarization anahtarı** (önerilen) | appstoreconnect.apple.com → *Users and Access → Integrations → App Store Connect API*. Bireysel hesapta önce *Request Access* gerekebilir. *Team Keys* → **+**, rol *Developer*. `AuthKey_<KEY_ID>.p8` yalnızca bir kez indirilir; *Key ID* ve *Issuer ID* not alınır |
| Notarization, alternatif | account.apple.com → *Sign-In and Security → App-Specific Passwords* |
| **Sözleşmeler** | developer.apple.com/account → güncel Program License Agreement kabul edilmiş olmalı |

Doğrulama ve profil, lead'in kendi Terminal'inde (sır bu oturumlardan geçmez):
```bash
security find-identity -v -p codesigning      # "Developer ID Application: <Ad> (<TEAM_ID>)" görünmeli
xcrun notarytool store-credentials kovan-notary \
  --key <yol>/AuthKey_<KEY_ID>.p8 --key-id <KEY_ID> --issuer <ISSUER_ID>
# ya da: xcrun notarytool store-credentials kovan-notary --apple-id <Apple Account e-postası> --team-id <TEAM_ID>
```

### Güncelleme anahtarı ve besleme ([[0020-sparkle-updates]])
1. Sparkle araçları: `scripts/appcast.sh --fetch-tools`. Sabitlenmiş sürümü indirir, SHA-256'yı doğrular ve `bin` dizinini yazar.
2. Lead'in kendi Terminal'inde `<bin>/generate_keys`. Özel anahtar login Keychain'ine yazılır; çıktıdaki **genel anahtar** `scripts/update-feed.json` → `publicEDKey`'e girer (gizli değil).
3. Yedek ve CI için `<bin>/generate_keys -x <dosya>`: base64 özel tohum. Güvenli yerde saklanır; CI sırrı `KOVAN_SPARKLE_PRIVATE_KEY`.
4. `feedURL`: GitHub Pages'teki appcast, ör. `https://<kullanıcı>.github.io/kovan/appcast.xml` (depo açılınca, [[ROADMAP#^f2-ops-05]]).

Özel anahtar kaybolursa var olan kullanıcılar yeni sürümleri doğrulayamaz; yedek zorunludur.

## 2. Sürüm
1. Sürüm numarası: `Kovan.xcodeproj`'da `MARKETING_VERSION` (SemVer) ve `CURRENT_PROJECT_VERSION` (her sürümde artar); iki yapılandırmada aynı değer. Aynı commit'te sürüm notu: `packaging/release-notes/<sürüm>.md` — İngilizce, kısa, `**New**` / `**Fixed**` ve `- ` maddeleri (başlık ve iç içe liste yok). Not yoksa `release.sh` (kuru çalıştırma da, yani CI) ve `appcast.sh` durur; not appcast'e gömülür ve Sparkle'ın güncelleme penceresinde görünür — [[0020-sparkle-updates#Güncelleme (2026-12-10) — sürüm notları]].
2. `main` temiz ve kapı geçmiş olmalı (`scripts/gate.sh`).
3. Kimlik bilgisi olmadan zincir: `scripts/release.sh --dry-run`.
4. Gerçek sürüm (lead onayıyla):
   ```bash
   KOVAN_SIGN_IDENTITY="Developer ID Application: <Ad> (<TEAM_ID>)" KOVAN_TEAM_ID=<TEAM_ID> scripts/release.sh
   ```
   Çıktı: `build/release/Kovan-<sürüm>.dmg` ve `.sha256`. Notarization reddedilirse betik Apple'ın günlüğünü yazdırır ve durur. `update-feed.json` boşsa betik durur; güncelleyicisiz bir sürüm ancak `--no-updates` ile, bilinçli olarak çıkar.
5. Appcast (önce yayımlanmış appcast `build/appcast/appcast.xml`'e indirilir ki eski öğeler kalsın):
   ```bash
   scripts/appcast.sh --archives build/release --url-prefix https://github.com/<kullanıcı>/kovan/releases/download/v<sürüm> [--channel beta]
   ```
   Özel anahtar Keychain'den okunur. Betik, her güncellemenin EdDSA imzası yoksa durur.
6. **Yayımlama** (ilk sürüm `v0.1.0`, 2026-12-10 bu yolla çıktı):
   1. Etiket, dışa aktarılmış genel commit'e konur. Kimlik açıkça verilir; dışa aktarım deposunun git kimliği yoktur:
      `git --git-dir build/public.git -c user.name=… -c user.email=… tag -a vX.Y.Z -m "Kovan X.Y.Z" <commit>`
   2. Etiket genel depoya push edilir; `release.yml` imzalar, notarize eder, appcast'i üretir. Yayımlanan appcast önce indirilir, eski öğeler kalır.
   3. Artefaktlar `gh run download <koşu> -D build/release-X.Y.Z` ile indirilir ve yerelde doğrulanır (`build/release/` altındaki yerel derlemeler yayımlanan DMG değildir; appcast ve cask denetimi yalnızca CI artefaktıyla yapılır): `stapler`, `spctl`, imza kimliği, Info.plist'teki besleme ve anahtar, appcast imzasının genel anahtarla `openssl` doğrulaması.
   4. `gh release create vX.Y.Z` ile DMG ve `.sha256` yayımlanır. Metin sürüm notu dosyasıdır, altına sabit kurulum bölümü eklenir ("If you have the previous version: Kovan menu → **Check for Updates…**", "### Install" adımları, macOS 14 / Apple Silicon, `shasum -a 256 -c` satırı — 0.1.2'nin metni örnektir). Appcast'teki notun da yerinde olduğuna bakılır (`<description sparkle:format="markdown">`).
   5. `appcast.xml`, lead'in sitesindeki `public/projeler/kovan/appcast.xml`'in yerine konur (ayrı depo, kendi kapısı ve iş akışı); site `main`'e push edilince yayımlanır.
   6. Homebrew tap'i güncellenir (yalnızca kararlı sürümde; betayı betik reddeder): `scripts/cask.sh build/…/Kovan-X.Y.Z.dmg --tap ../homebrew-kovan`. Değişen `packaging/homebrew/kovan.rb` Kovan'da commit'lenir. Tap'te `Casks/kovan.rb` lead kimliğiyle ve `Signed-off-by` ile commit'lenip push edilir; tap CI'ı (`brew style`, `brew audit`) yeşil olmalı. Yerelde `brew update && brew livecheck --cask ulascanerturk/kovan/kovan` yeni sürümü göstermeli (geliştirici komutudur; ardından `brew developer off`) — [[2026-12-10-chore-repo-homebrew-tap]].

## 3. Doğrulama (betik de yapar)
```bash
codesign --verify --strict --deep --verbose=2 /Volumes/Kovan*/Kovan.app
spctl --assess --type execute --verbose=2 /Volumes/Kovan*/Kovan.app      # "source=Notarized Developer ID"
spctl --assess --type open --context context:primary-signature --verbose=2 build/release/Kovan-<sürüm>.dmg
xcrun stapler validate build/release/Kovan-<sürüm>.dmg
```
Son kontrol elle yapılır: DMG'yi başka bir kullanıcı hesabında ya da başka bir Mac'te indirip aç; Gatekeeper uyarısız açılmalı.

## 4. CI (depo açıldıktan sonra)
`.github/workflows/release.yml`, `v*` etiketinde ya da elle çalışır. Sırlar (*Settings → Secrets and variables → Actions*):

| Sır | İçerik |
|---|---|
| `KOVAN_DEVELOPER_ID_P12_BASE64` | `base64 -i developer-id.p12` |
| `KOVAN_DEVELOPER_ID_P12_PASSWORD` | `.p12` parolası |
| `KOVAN_NOTARY_KEY_P8_BASE64` | `base64 -i AuthKey_<KEY_ID>.p8` |
| `KOVAN_NOTARY_KEY_ID` | Key ID |
| `KOVAN_NOTARY_ISSUER_ID` | Issuer ID |
| `KOVAN_TEAM_ID` | Team ID |
| `KOVAN_SPARKLE_PRIVATE_KEY` | `generate_keys -x` dosyasının içeriği (base64 tohum) |

Runner ve Xcode sürümü iş akışında sabittir: GitHub'ın `xcode-27` görüntüsü, `Xcode_27.2.app` (yereldekiyle aynı derleme, 27B52). `macos-26` görüntüsünde Xcode 27 yoktur.

## Sorunlar
- **"The binary is not signed with a valid Developer ID certificate":** kimlik adı yanlış ya da sertifika süresi dolmuş; `security find-identity -v -p codesigning` ile kontrol et.
- **"The signature does not include a secure timestamp":** imza sırasında Apple'ın zaman damgası sunucusuna ulaşılamadı; tekrar dene.
- **Notarization "Invalid":** betiğin yazdırdığı günlükteki ilk sorun, çoğunlukla imzasız bir ikili ya da Hardened Runtime'sız bir yardımcıdır. Sparkle'ın XPC servisleri ve `Autoupdate` da listededir.
- **"different Team IDs" ile açılmayan uygulama:** uygulama ile gömülü framework farklı kimliklerle imzalanmış. Developer ID sürümünde ikisi de aynı kimlikle imzalanır; ad-hoc paketler `scripts/adhoc.entitlements` kullanır.
- **"0 of N updates are signed":** DMG'deki uygulamada `SUPublicEDKey` yok; `update-feed.json` dolu olarak yeniden derle.
