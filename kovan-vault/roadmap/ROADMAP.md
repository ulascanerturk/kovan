---
title: Yol haritası
type: roadmap
project: shared
domains: []
status: active
updated: 2026-12-11
description: Fazlar ve iş paketleri — Faz 0 spike'ları ve kararları, Faz 1 MVP, Faz 2 yayın kapısı ve açık beta, Faz 3 panel gizleme / bağımsız asistan / yan yana sekmeler / bölmeler / Değişiklikler / yerel modeller, Faz 4 tarayıcı / worktree / cihazlar, Faz 5 cila, Faz 6 uzaktan erişim ve iOS; ertelenenler, alınmayanlar ve ortak tamamlanma tanımı.
aliases: [Yol haritası, Roadmap, İş paketleri]
tags: [type/roadmap]
related: ["[[sdd#24. Yol haritası]]", "[[project-overview]]", "[[0007-developer-id-distribution]]", "[[HOME]]"]
---
# Yol haritası

> [!info] Yeniden düzenleme (lead, 2026-12-09)
> Dağıtım değerlendirmesi ve rakip analizinden sonra lead önerilerin tamamını kabul etti:
> - **Önce yayın:** MVP kabulü ve imzalı, notarize açık beta ([[ROADMAP#Faz 2 — Yayın kapısı ve açık beta (0.x)]]); yeni özellikler 0.x sürümleriyle gelir.
> - **Dağıtım:** GitHub'da açık kaynak (Apache-2.0 + DCO), ana kanal notarize DMG + Sparkle, önce kendi Homebrew tap'i; resmi `homebrew/cask` popülerlik eşiği aşılınca; Mac App Store yok.
> - **Konumlandırma:** resmi uygulamalar (ör. Claude Code Desktop) diff, tarayıcı ve iOS Simulator bölmelerini tek sağlayıcı için sunuyor; Kovan aynı yüzeyleri çok hesap, çok sağlayıcı ve CLI'ın kendisi üzerinde sunar. Yerel model profilleri bu farkın parçasıdır.
> - **Sıra:** bölmeler → yerel model profilleri → Değişiklikler bölmesi ve yorumdan ajana → `kovan` CLI → tarayıcı bölmesi ve ajan API'si → isteğe bağlı worktree → cihaz MCP yardımcısı. Gömülü simülatör / emülatör görüntüsü, `kovand`, SSH ve iOS uygulaması sonraya.
>
> [[sdd#24. Yol haritası]] ve [[0007-developer-id-distribution]] bu sıraya uyarlandı; lisans kararı [[0017-apache-license-dco]] (2026-12-10) — [[ROADMAP#^f2-ops-01]].

## İş paketi kimlikleri

`F{faz}-{ALAN}-{sıra}` · **UI** app (uygulama hedefi + KovanUI) · **CORE** core (KovanCore, KovanPersistence, KovanSecurity) · **TERM** terminal (KovanTerminal, kabuk entegrasyonu) · **AGT** integration (KovanAgents, KovanIPC, kovan-hook, kovan CLI) · **OPS** Xcode projesi, CI, imzalama ve dağıtım · **URUN** ürün / tasarım kararı (kod değil).

Her iş paketi blok kimliğiyle biten bir onay kutusu satırıdır:
`- [ ] **ID** başlık · alan ya da harita bağlantısı · durum ⬜/🟡/✅ · kaynak · worklog ^id`

Yeni paketlerde göreli efor: **S** küçük · **M** orta · **L** büyük (takvim tahmini değil). Blok kimlikleri kalıcı çapalardır; yeniden adlandırılmaz.

## Faz 0

Spike'lar ve kararlar — tahmini 2 hafta. Amaç: iskeletlemeyi ve MVP'yi engelleyen belirsizlikleri kapatmak.

> [!note] Öncelik (lead, 2026-12-09)
> Önce Claude Code ve Codex CLI'ın gerçek CLI ile kesin olarak çalıştığı doğrulanır ([[ROADMAP#^f0-agt-01]], [[ROADMAP#^f0-agt-02]], [[manual-verification]]). Gemini / Antigravity entegrasyonu ([[ROADMAP#^f0-agt-03]], [[ROADMAP#^f2-agt-02]]) sonraki fazlara ertelendi.

### Spike'lar
- [x] **F0-TERM-01** SwiftTerm ile PTY + Metal render prototipi; NFR-01 ve NFR-06 ölçümü (Q5) · [[terminal-map]] · ✅ · [[0002-terminal-engine-abstraction]] · [[2026-12-08-feat-f0-term-01-swiftterm-spike]] ^f0-term-01
- [ ] **F0-TERM-02** libghostty XCFramework derleme denemesi — **ertelendi:** SwiftTerm hedefleri karşıladı; yalnızca hedef donanımda ya da NFR-04 ölçeğinde yetersiz kalırsa yapılır · [[terminal-map]] · ⬜ · [[0002-terminal-engine-abstraction#Doğrulama sonucu (F0-TERM-01)]] ^f0-term-02
- [ ] **F0-AGT-01** Claude Code hook yükü kaydı ve sözleşme fikstürleri; `PermissionRequest` karar biçimi (Q1) · [[domain-agent-adapters]] — Q1 belge düzeyinde kapandı, fikstürler belgeden üretildi; gerçek CLI'da (2.1.340) hesap oluşturma, bağlama ve işlem lead tarafından doğrulandı (2026-12-09); gerçek CLI'dan kayıtlı hook yükü fikstürü hâlâ eksik; kayıt aracı hazır, kayıt lead'de ([[record-hook-fixtures]]) · 🟡 · [[sdd#10.3 Claude Code adaptörü]] · [[2026-12-08-feat-f1-agt-03-05-claude-adaptoru]] · [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] · [[2026-12-09-test-integration-f0-hook-fixture-recording]] ^f0-agt-01
- [ ] **F0-AGT-02** Codex CLI hook yükü kaydı ve fikstürler; çalışan oturumda ve `resume` ile model değiştirme (Q2) · [[domain-agent-adapters]] — gerçek CLI'da (codex-cli 0.175.0) hesap oluşturma, bağlama ve işlem lead tarafından doğrulandı (2026-12-09); kayıtlı hook yükü fikstürü ve model değiştirme (Q2) eksik; kayıt aracı hazır, kayıt lead'de ([[record-hook-fixtures]]) · 🟡 · [[sdd#10.4 Codex CLI adaptörü]] · [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] · [[2026-12-09-test-integration-f0-hook-fixture-recording]] ^f0-agt-02
- [ ] **F0-AGT-03** Gemini CLI hook yükü kaydı ve fikstürler; profil başına kullanıcı dizini (Q3) ve `Notification` türleri (Q4) · [[domain-agent-adapters]] — **sonraki faza ertelendi** (lead, 2026-12-09): hedef CLI (Gemini CLI → Antigravity CLI) o fazda seçilir · ⬜ · [[sdd#10.5 Gemini CLI adaptörü]] ^f0-agt-03

### Kararlar
- [x] **F0-UI-01** ADR: store'ların ve uygulama katmanı servislerinin paketi (`App/` ↔ `KovanUI`) · [[app-map]] · ✅ · [[0009-stores-in-kovanui]] · [[2026-12-08-docs-f0-adr-kayitlari]] ^f0-ui-01
- [x] **F0-OPS-01** ADR: birim testi çatısı (XCTest ↔ Swift Testing) · [[workspace-map]] · ✅ · [[0010-swift-testing-unit-tests]] · [[2026-12-08-docs-f0-adr-kayitlari]] ^f0-ops-01
- [x] **F0-OPS-02** ADR: doküman konumu — `Docs/` yerine `kovan-vault/` · [[workspace-map]] · ✅ · [[0011-docs-in-vault]] · [[2026-12-08-docs-f0-adr-kayitlari]] ^f0-ops-02
- [x] **F0-OPS-03** SDD'deki ADR-001…008'i `adr/` notlarına taşı (kabul edilmiş kararlar olarak) · [[methodology#Architecture Decisions]] · ✅ · [[sdd#6. Teknoloji seçimleri ve mimari kararlar (ADR)]] · [[2026-12-08-docs-f0-adr-kayitlari]] ^f0-ops-03
- [x] **F0-URUN-01** Karar: composer varsayılan açık mı kapalı mı (Q6, kullanıcı testi) · [[domain-window-layout]] — konusuz: composer kaldırıldı ([[0015-side-assistant-headless-cli]]) · ✅ · [[sdd#25.2 Açık sorular (Faz 0'da kapatılacak)]] ^f0-urun-01
- [x] **F0-URUN-02** Karar: ürün adı "Kovan" kesin mi (Q7, marka araştırması) · [[project-overview]] — **kesin:** ürün adı Kovan (lead kararı, 2026-12-09) · ✅ · [[sdd#25.2 Açık sorular (Faz 0'da kapatılacak)]] · [[2026-12-09-fix-window-layout-cursor-dock-icon-titlebar]] ^f0-urun-02

### Tamamlanma koşulları

> [!warning] Durum (2026-12-09)
> Faz 0 kodla kapatılabilecek her işi bitti; açık kalan yalnızca gerçek CLI ile kayıt (Q1'in "karar yazmayan hook" yarısı, Q2 ve fikstürler). Bu adım gerçek hesap ve etkileşimli terminal istediği için lead'e bırakıldı (sonraya, 2026-12-09). Aracı ve sırası: [[record-hook-fixtures]]. Faz 0 bu kayıtla kapanır; Faz 2 bu arada başlayabilir — [[2026-12-09-test-integration-f0-hook-fixture-recording]].

- [ ] Q1, Q2, Q5–Q7 kapatıldı; her yanıt [[sdd#25.2 Açık sorular (Faz 0'da kapatılacak)]] bölümüne ve ilgili alan notuna işlendi. Q3 / Q4 (Gemini) Gemini / Antigravity entegrasyonuyla birlikte sonraki faza ertelendi (lead, 2026-12-09). — Q5, Q6, Q7 kapandı (Q6: composer kaldırıldı, [[0015-side-assistant-headless-cli]]); Q1 ve Q2 belge düzeyinde kapalı, gerçek CLI kaydı bekliyor ([[record-hook-fixtures]]).
- [x] Motor kararı ölçümle doğrulandı (SwiftTerm ile devam) ve ADR olarak yazıldı — [[0002-terminal-engine-abstraction]], [[0012-engine-provides-surface]].
- [ ] Claude Code ve Codex CLI için gerçek sürümlerden kaydedilmiş, arındırılmış fikstürler `Tests/Fixtures/hooks/` altında (Gemini ertelendi). — SwiftPM gereği konum `Packages/KovanAgents/Tests/KovanAgentsTests/Fixtures/hooks/<ajan>/<sürüm>/`; kayıt aracı ve sözleşme testi (`RecordedFixtureTests`) hazır, kayıt lead'de.
- [x] Açık ADR adayları karara bağlandı; ADR-001…008 `adr/` altında. — [[project-overview#Açık kararlar (ADR adayları)]] listesinde açık madde kalmadı (Q6 2026-12-09'da kapandı); "tasarım boşlukları" Faz 0 engeli değil, alan notlarında açık soru olarak izleniyor.

## Faz 1

MVP — tahmini 8 hafta. Kapsam: [[sdd#24. Yol haritası]] (tek pencere; sidebar ağacı + gruplar; sekme şeridi; düz kabuk + Claude Code adaptörü; Claude hesap profilleri; durum makinesi; bildirimler; amaç sınıflandırıcı; inspector; ⌘K (terminaller + modeller); kalıcılık; shell entegrasyonu).

### İskelet
- [x] **F1-OPS-01** Depo iskeleti: `Kovan.xcodeproj`, paket grafiği, SwiftLint / swift-format yapılandırması, CI (derleme + birim testleri) · [[workspace-map]] · ✅ · [[2026-12-08-chore-f1-iskelet]] ^f1-ops-01
- [x] **F1-CORE-01** `KovanCore`, `KovanPersistence`, `KovanSecurity` paket iskeletleri ve kalite araçları · [[core-map]] · ✅ · [[2026-12-08-chore-f1-iskelet]] ^f1-core-01
- [x] **F1-TERM-01** `KovanTerminal` paket iskeleti ve kalite araçları · [[terminal-map]] · ✅ · [[2026-12-08-chore-f1-iskelet]] ^f1-term-01
- [x] **F1-AGT-01** `KovanAgents`, `KovanIPC` ve `Tools/kovan-hook` iskeletleri ve kalite araçları · [[integration-map]] · ✅ · [[2026-12-08-chore-f1-iskelet]] ^f1-agt-01
- [x] **F1-UI-01** Uygulama hedefi (`App/`) ve `KovanUI` paket iskeleti, kalite araçları · [[app-map]] · ✅ · [[2026-12-08-chore-f1-iskelet]] ^f1-ui-01

### MVP paketleri (taslak bölünme)
- [ ] [REVIEW NEEDED] Aşağıdaki bölünme ve sıralama öneridir; lead onayından sonra kesinleşir.
- [x] **F1-CORE-02** Alan modeli tipleri, `AgentEvent` ve `SessionStateMachine.reduce` (geçiş tablosu testleriyle) · [[domain-session-state]] · ✅ · [[sdd#12. Oturum durum makinesi]] · [[2026-12-08-feat-f1-core-02-03-alan-modeli]] ^f1-core-02
- [x] **F1-CORE-03** `PurposeClassifier`: sinyaller, ağırlıklar, histerezis, Türkçe normalizasyon · [[domain-purpose]] · ✅ · [[sdd#13. Amaç sınıflandırıcı ve sekme ikonu]] · [[2026-12-08-feat-f1-core-02-03-alan-modeli]] ^f1-core-03
- [x] **F1-CORE-04** Kalıcılık: şema v1 göçleri ve depolar, debounce'lu yazma, saklama politikası · [[schema]] · ✅ · [[sdd#8. Kalıcılık ve veri depolama]] · [[2026-12-08-feat-f1-core-04-05-kalicilik-guvenlik]] ^f1-core-04
- [x] **F1-CORE-05** Keychain sarmalayıcı ve log maskeleme · [[domain-security]] · ✅ · [[sdd#18. Güvenlik ve gizlilik]] · [[2026-12-08-feat-f1-core-04-05-kalicilik-guvenlik]] ^f1-core-05
- [x] **F1-TERM-02** `TerminalEngine` protokolü ve SwiftTerm uyarlayıcısı; OSC sinyallerinin ayrıştırılması · [[domain-terminal-core]] · ✅ · [[0002-terminal-engine-abstraction]] · [[2026-12-08-feat-f1-term-02-03-pty-ve-motor]] ^f1-term-02
- [x] **F1-TERM-03** `PTYHost`, `SpawnSpec` ve oturum ortam değişkenleri · [[domain-terminal-core]] · ✅ · [[sdd#9.1 PTY oluşturma]] · [[2026-12-08-feat-f1-term-02-03-pty-ve-motor]] ^f1-term-03
- [x] **F1-TERM-04** `ProcessInspector`: ön plan süreci ve süreç ağacı · [[domain-terminal-core]] · ✅ · [[sdd#9.3 Süreç denetleyici (ProcessInspector)]] · [[2026-12-08-feat-f1-term-04-05-surec-ve-kabuk]] ^f1-term-04
- [x] **F1-TERM-05** Shell entegrasyonu: zsh / bash / fish betikleri (OSC 7 / 133) · [[domain-terminal-core]] · ✅ · [[sdd#9.4 Shell entegrasyonu]] · [[2026-12-08-feat-f1-term-04-05-surec-ve-kabuk]] ^f1-term-05
- [x] **F1-AGT-02** IPC mesaj şeması, `EventBridge` ve `kovan-hook` · [[domain-event-bridge]] · ✅ · [[sdd#11. Olay köprüsü]] · [[2026-12-08-feat-f1-agt-02-ipc-ve-kovan-hook]] ^f1-agt-02
- [x] **F1-AGT-03** Claude Code adaptörü: hook kurulumu ve olay eşleme · [[domain-agent-adapters]] · ✅ · [[sdd#10.3 Claude Code adaptörü]] · [[2026-12-08-feat-f1-agt-03-05-claude-adaptoru]] ^f1-agt-03
- [x] **F1-AGT-04** Claude hesap profilleri: `CLAUDE_CONFIG_DIR` izolasyonu, başlatma, status line köprüsü · [[domain-accounts]] — başlatma planı, status line köprüsü, profil dizinleri, başlatıcı ve uygulama bileşimi (`openAgent`, olay köprüsü → store) var; arayüz [[ROADMAP#^f1-ui-09]] ile tamamlandı; gerçek CLI ile doğrulama [[ROADMAP#^f0-agt-01]] · ✅ · [[sdd#14.1 Hesap profili yaşam döngüsü]] · [[2026-12-08-feat-f1-agt-03-05-claude-adaptoru]] · [[2026-12-08-feat-f1-agt-04-profil-ve-baslatici]] · [[2026-12-09-feat-ajan-oturumlarini-bagla]] ^f1-agt-04
- [x] **F1-AGT-05** Model kataloğu (`models.json`) · [[domain-accounts]] · ✅ · [[sdd#14.2 Model kataloğu]] · [[2026-12-08-feat-f1-agt-03-05-claude-adaptoru]] ^f1-agt-05
- [x] **F1-UI-02** Tek pencere iskeleti ve store'lar · [[domain-window-layout]] · ✅ · [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]] · [[2026-12-08-feat-f1-ui-02-03-pencere-ve-terminal]] ^f1-ui-02
- [x] **F1-UI-03** `TerminalSurfaceView`: girdi (IME) ve çizim · [[domain-terminal-core]] · ✅ · [[sdd#15.3 Terminal yüzeyi]] · [[2026-12-08-feat-f1-ui-02-03-pencere-ve-terminal]] ^f1-ui-03
- [x] **F1-UI-04** Sidebar ağacı: `NSOutlineView`, gruplar, sürükle-bırak · [[domain-window-layout]] — sürükle-bırak, yeniden adlandırma ve menüler elle denenecek · ✅ · [[sdd#15.2 Sidebar uygulaması]] · [[2026-12-08-feat-f1-ui-02-03-pencere-ve-terminal]] · [[2026-12-09-feat-f1-ui-04-sidebar-outline]] ^f1-ui-04
- [x] **F1-UI-05** Sekme şeridi ve bölme başlığı (model / hesap göstergeleri) · [[domain-window-layout]] — sekme sürükleme elle denenecek · ✅ · [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]] · [[2026-12-08-feat-f1-ui-02-03-pencere-ve-terminal]] · [[2026-12-09-feat-model-ve-hesap-degistirme]] · [[2026-12-09-feat-f1-ui-04-sidebar-outline]] ^f1-ui-05
- [x] **F1-UI-06** Inspector (oturum + bağlam) ve durum çubuğu · [[domain-window-layout]] · ✅ · [[sdd#14.4 Kullanım göstergeleri]] · [[2026-12-08-feat-f1-ui-02-03-pencere-ve-terminal]] · [[2026-12-09-feat-f1-ui-06-kullanim-gostergeleri]] ^f1-ui-06
- [x] **F1-UI-07** ⌘K paleti: terminaller + modeller · [[domain-palette]] — gerçek CLI'de `/model` enjeksiyonu doğrulanacak · ✅ · [[sdd#16. Komut paleti (⌘K)]] · [[2026-12-08-feat-f1-ui-07-palet-ve-composer]] · [[2026-12-09-feat-model-ve-hesap-degistirme]] ^f1-ui-07
- [x] **F1-UI-08** Bildirimler ve Dock rozeti · [[domain-session-state]] — sistem bildiriminin gerçek teslimi paketli ve imzalı uygulamada doğrulanacak · ✅ · [[sdd#12.3 Bildirim politikası]] · [[2026-12-09-feat-f1-ui-08-bildirimler-ve-rozetler]] ^f1-ui-08
- [x] **F1-UI-09** Hesap profili ekranı ve ajan başlatıcı (⌘T) · [[domain-accounts]] — gerçek tuş girdisi ve gerçek CLI ile giriş akışı elle denenecek · ✅ · [[sdd#14.1 Hesap profili yaşam döngüsü]] · [[2026-12-09-feat-f1-ui-09-profil-ekrani-ve-baslatici]] ^f1-ui-09

### Tamamlanma koşulları

MVP kabul kriterleri — [[sdd#24.1 MVP kabul kriterleri]]:

- [ ] 3 grup × 3 oturum, en az 2 farklı Claude hesabıyla aynı anda çalışıyor; hesaplar arası sızıntı yok. — CLI yerine geçen betikle doğrulandı (`scripts/e2e-agent.sh`, 3. senaryo: her hesabın oturumları yalnızca kendi yapılandırma dizinini kullandı); gerçek iki hesapla elle denenecek — [[2026-12-09-test-kabul-senaryolari-ve-olcumler]]
- [ ] Onay bekleyen oturum, kapalı grupta bile grup başlığında ve durum çubuğunda görünüyor; macOS bildirimi tıklanınca doğru sekmeye gidiyor.
- [ ] "Testleri yaz" isteğiyle açılan oturumun ikonu ≤ 2 sn içinde Test'e dönüyor; elle seçilen amaç korunuyor.
- [ ] ⌘K → "opus" → ⏎ ile aktif sekmenin modeli değişiyor ve başlık / sidebar / inspector güncelleniyor.
- [x] Uygulama yeniden açıldığında gruplar, sekmeler, dizinler geri geliyor — [[2026-12-08-feat-kalicilik-bilesimi]].
- [ ] NFR-01, NFR-02, NFR-05 hedefleri M1 temel modelde karşılanıyor. — M4 Pro'da karşılanıyor (NFR-02 ≈ 239 ms ılık açılış, NFR-05 ≈ 12 MB / oturum; [[terminal-map#Performance]]); M1 temel modelde ölçülmedi

## Faz 2 — Yayın kapısı ve açık beta (0.x)

Amaç: MVP'yi gerçek CLI'larla kabul etmek ve Kovan'ı imzalı, notarize bir açık beta olarak yayımlamak. Girdiler: Faz 0'ın açık doğrulamaları ([[ROADMAP#^f0-agt-01]], [[ROADMAP#^f0-agt-02]]), [[ROADMAP#Faz 1]] kabul kriterleri ve [[manual-verification]] sırası. Bu fazdan sonra yeni özellikler 0.x sürümleriyle gelir.

### Sıra ve hazırlık (2026-12-09)

Faz 2'ye geçiş, Faz 0'ın kayıt adımını beklemez ([[ROADMAP#Faz 0]] uyarısı). Önerilen sıra: bağımlılık ve geri alınamazlık önce.

1. [[ROADMAP#^f2-ops-01]] lisans ADR'si — kod değil, karar; README ve depo açılışı buna bağlı.
2. [[ROADMAP#^f2-ops-02]] geçmiş denetimi — her `git push`'tan önce; açılan geçmiş geri alınamaz.
3. [[ROADMAP#^f2-ops-03]] imza ve notarization — **ön koşul (lead):** Apple Developer Program üyeliği, Developer ID Application sertifikası, notarytool kimlik bilgisi (CI sırları). `codesign` / `notarytool` lead onayıyla çalışır.
4. [[ROADMAP#^f2-ops-04]] Sparkle 2 — [[0007-developer-id-distribution]] Sparkle'ı kapsıyor; ilk üçüncü taraf ikili bağımlılık olarak sürüm sabitlenir. **Ön koşul:** appcast'in barınacağı yer (GitHub Releases / Pages) ve EdDSA anahtarının Keychain'de üretilmesi (lead).
5. [[ROADMAP#^f2-ops-05]] genel GitHub deposu — **ön koşul:** uzak depo oluşturma ve ilk `git push` lead onayıyla; `.github/workflows/build-test.yml` ilk kez uzakta koşar.
6. [[ROADMAP#^f2-ops-06]] Homebrew tap — ilk imzalı sürüm yayımlandıktan sonra.
- Paralel, lead elinde: [[ROADMAP#^f2-agt-03]] (iki gerçek hesapla Keychain izolasyonu), [[manual-verification]] sırası ve Faz 0 kaydı ([[record-hook-fixtures]]) — MVP kabulü bunlarla kapanır.

Her paket ayrı bir dalda ve ayrı onayla ilerler.

### Tamamlanan paketler (Faz 2 kapsamından öne alınanlar)
- [x] **F2-UI-01** Biten oturumu yerinde yeniden başlatma; ajan sekmesinde sohbeti sürdürme (FR-19) · [[domain-session-state]] — gerçek CLI ile `--resume` doğrulanacak · ✅ · [[sdd#10.3 Claude Code adaptörü]] · [[2026-12-09-feat-f2-ui-01-oturumu-yeniden-baslat]] ^f2-ui-01
- [x] **F2-UI-02** Onay kartından karar verme (profil başına, deneysel) · [[domain-approval]] — gerçek CLI ile çıktı biçimi ve bekleme davranışı doğrulanacak; "bu oturumda hep izin ver" yok · ✅ · [[sdd#15.5 Onay kartı]] · [[2026-12-09-feat-f2-ui-02-karttan-karar]] ^f2-ui-02
- [x] **F2-AGT-01** Codex CLI adaptörü (belge türevli) · [[domain-agent-adapters]] — gerçek CLI ile doğrulanacak ([[ROADMAP#^f0-agt-02]]) · ✅ · [[sdd#10.4 Codex CLI adaptörü]] · [[2026-12-09-feat-f2-agt-01-codex-adaptoru]] ^f2-agt-01
- [x] **F2-UI-03** Mevcut Claude hesabını kısa kodla bağlama · [[domain-accounts]] — gerçek hesapla elle denenecek · ✅ · [[sdd#10.3 Claude Code adaptörü]] · [[2026-12-09-feat-f2-ui-03-mevcut-hesabi-bagla]] ^f2-ui-03
- [x] **F2-UI-04** Yan asistan (sağ panel), terminal ayarları penceresi; composer'ın kaldırılması · [[domain-window-layout]] — gerçek CLI ile elle denenecek · ✅ · [[0015-side-assistant-headless-cli]] · [[2026-12-09-feat-f2-ui-04-asistan-paneli-ve-terminal-ayarlari]] ^f2-ui-04
- [x] **F2-UI-05** Tasarım sistemine uyum: token'lar, ikon seti, durum glifleri, logo ve uygulama ikonu · [[domain-window-layout]] — yalnızca koyu tema; görsel denetim elle yapılacak · ✅ · [[ui-design#Tasarım sistemi]] · [[2026-12-09-feat-app-design-system-alignment]] ^f2-ui-05

### Doğrulama
- [ ] **F2-AGT-03** Hesap izolasyonunun Keychain tarafı: macOS'ta Claude Code OAuth jetonunu `CLAUDE_CONFIG_DIR` içinde değil Keychain'de tutuyor. Üçüncü taraf bir hesap aracı, yeni sürümlerde yapılandırma dizinine bağlı Keychain kaydı için `CLAUDE_SECURESTORAGE_CONFIG_DIR`'in de aynı dizine ayarlandığını bildiriyor; resmi belgeyle ve gerçek iki hesapla doğrulanır (MVP koşulu 1) · [[domain-accounts]] · ⬜ · efor S · [[sdd#14.1 Hesap profili yaşam döngüsü]] ^f2-agt-03

### Yayın hazırlığı
- [x] **F2-OPS-01** ADR: lisans ve açık kaynak — Apache-2.0 + DCO (`KovanCore`'un ileride App Store'daki iOS uygulamasında kullanılmasına izin verir); [[0007-developer-id-distribution]] güncellenir (önce kendi Homebrew tap'i, resmi cask popülerlik eşiğinden sonra); [[sdd#22. Derleme, dağıtım ve güncelleme]] ve [[sdd#24. Yol haritası]] bu nota göre güncellenir · [[workspace-map]] · ✅ · efor S · [[0017-apache-license-dco]] · [[2026-12-10-docs-docs-f2-ops-01-lisans-adr]] ^f2-ops-01
- [x] **F2-OPS-02** Depo açılmadan önce geçmiş denetimi: gizli bilgiler, hesap e-postaları, `_attachments/` ekran görüntüleri, worklog içerikleri, yerel araç ayar dosyaları; açılan geçmiş geri alınamaz — gizli bilgi ve kişisel veri yok; genel depo filtrelenmiş dışa aktarım (lead kimliği + Signed-off-by, özel dosyalar ve worklog'lar dışarıda), push öncesi denetim aracı · [[workspace-map]] · ✅ · efor S · [[0018-public-repository-export]] · [[public-export]] · [[2026-12-10-chore-repo-f2-ops-02-gecmis-denetimi]] ^f2-ops-02
- [x] **F2-OPS-03** Developer ID imzası ve notarization (`kovan-hook` dahil); CI'da sürüm işi: imza, notarize, DMG; runner ve Xcode sürümü sabitlenir — `scripts/release.sh` (SwiftPM yolu, içten dışa imza, uygulama + DMG notarization, `--dry-run`), `release.yml`, teşekkür metni; gerçek Developer ID imzası ve notarization yerelde doğrulandı (2026-12-10: uygulama ve DMG "Accepted", Gatekeeper "Notarized Developer ID"); CI sürüm işi `v0.1.0` etiketiyle uçtan uca geçti (sırlar, imza, iki notarization, appcast) ([[release-signing]]) · [[workspace-map#Signing & Distribution]] · ✅ · efor M · [[0007-developer-id-distribution]] · [[0019-release-from-swiftpm-build]] · [[2026-12-10-feat-ci-f2-ops-03-imza-notarization]] · [[2026-12-10-docs-docs-ilk-surum-v0-1-0]] ^f2-ops-03
- [x] **F2-OPS-04** Sparkle 2: EdDSA imzalı appcast, kararlı / beta kanalı, kapatılabilir güncelleme denetimi — Sparkle 2.10.1 bağlandı, menü ve kanal tercihi, imza zincirine eklendi, `scripts/appcast.sh` (imzasız öğeyi reddeder), `release.yml`'de appcast; EdDSA anahtarı üretildi (genel anahtar `update-feed.json`'da, CI sırrı `KOVAN_SPARKLE_PRIVATE_KEY`), besleme `https://ulascanerturk.github.io/projeler/kovan/appcast.xml` (lead'in kişisel sitesi, 2026-12-10); `v0.1.0` appcast'i imzalı ve yayında; bir sürümden ötekine güncelleme `v0.1.1` ile doğrulandı (0.1.0 → 0.1.1, lead, 2026-12-10; [[2026-12-10-chore-repo-surum-0-1-1]]) ([[release-signing]]) · [[workspace-map#Updates]] · ✅ · efor M · [[domain-security#İş kuralları]] · [[0020-sparkle-updates]] · [[2026-12-10-feat-app-f2-ops-04-sparkle]] · [[2026-12-10-docs-docs-ilk-surum-v0-1-0]] ^f2-ops-04
- [x] **F2-OPS-05** Genel GitHub deposu: LICENSE, README (1.0 öncesi uyarısı, hook'ların neyi değiştirdiği ve nasıl kaldırıldığı), SECURITY.md, CONTRIBUTING (DCO), sorun şablonları; CI ilk kez uzak depoda koşar. Push `build/public.git` dışa aktarımından ve [[public-export]] denetiminden sonra yapılır; genel kasada yerel geliştirme düzenini anan notlar önce düzenlenir — hazırlık bitti (dosyalar, DCO denetimi, nötr notlar, tek başlangıç commit'i); depo açıldı (https://github.com/ulascanerturk/kovan, ilk push 2026-12-10, `publicStart` kaydedildi, özel güvenlik bildirimi açık); ilk CI koşusundaki iki hata düzeltildi (runner `xcode-27`, IPC test yarışları); CI yeşil (`xcode-27`), bütün sırlar girildi, ilk sürüm yayımlandı · [[workspace-map]] · ✅ · efor S · [[0018-public-repository-export]] · [[2026-12-10-chore-repo-f2-ops-05-depo-hazirligi]] · [[2026-12-10-chore-repo-ilk-genel-yayin]] · [[2026-12-10-docs-docs-ilk-surum-v0-1-0]] ^f2-ops-05
- [x] **F2-OPS-06** Kendi Homebrew tap'i: `brew install --cask <sahip>/kovan/kovan`, `auto_updates true` (Sparkle güncellediği için) — tap açıldı (https://github.com/ulascanerturk/homebrew-kovan, 2026-12-10): cask kaynağı `packaging/homebrew/kovan.rb`, `scripts/cask.sh` ile güncellenir; `brew style`, `audit --strict --online`, `livecheck`, `fetch` ve tap CI temiz; kısa ad için `brew trust --cask ulascanerturk/kovan/kovan` gerekir (Homebrew tap trust); lead `brew install --cask ulascanerturk/kovan/kovan` ile gerçek kurulumu doğruladı (2026-12-10) · [[workspace-map#Signing & Distribution]] · ✅ · efor S · [[2026-12-10-chore-repo-homebrew-tap]] ^f2-ops-06

### Tamamlanma koşulları
- [ ] [[ROADMAP#Faz 1]] MVP kabul kriterlerinin tamamı gerçek CLI'larla karşılandı (M1 / M2 temel model ölçümü dahil).
- [ ] Claude Code ve Codex için gerçek sürümlerden kaydedilmiş hook fikstürleri var — [[ROADMAP#^f0-agt-01]], [[ROADMAP#^f0-agt-02]].
- [x] İmzalı, notarize 0.x beta GitHub Releases'tan ve kendi tap'ten kurulabiliyor; Sparkle bir sürümden ötekine güncelledi. — GitHub Releases'tan kurulabiliyor: `v0.1.0` (2026-12-10, [[2026-12-10-docs-docs-ilk-surum-v0-1-0]]); kendi tap'ten de kurulabiliyor (lead doğruladı, 2026-12-10 — [[ROADMAP#^f2-ops-06]], [[2026-12-10-chore-repo-homebrew-tap]]); Sparkle 0.1.0'dan 0.1.1'e güncelledi (lead doğruladı, 2026-12-10 — [[2026-12-10-chore-repo-surum-0-1-1]]).

## Faz 3 — Çalışma alanı: bölmeler, değişiklikler, yerel modeller

Amaç: Kovan'ın çok hesaplı görünümünü ajanın yaptığı işi incelemeyle ve yerel modellerle genişletmek. Her paket ayrı bir 0.x sürümü olabilir. Sıra bağımlılığa göredir: bölmeler, Değişiklikler ve tarayıcı bölmelerinin altyapısıdır.

- [x] **F3-UI-08** Gezgin'den dosya düzenleyici sekmesi (lead isteği, 2026-12-10; fazın ilk paketi): Gezgin'de yerel bir dosyaya tıklamak onu etkin sekme grubunda terminal yerine bir düzenleyici sekmesinde açar; uzantıya göre VS Code tarzı renklendirme, kod ve Markdown düzenleme, ⌘S ile kaydetme · [[domain-window-layout]] — elle doğrulandı (lead, 2026-12-10; [[manual-verification]] adım 19) · ✅ · efor M · [[0021-monaco-editor-tab]] · [[sdd#15.9 Dosya düzenleyici sekmesi]] · [[2026-12-10-feat-window-layout-gezginden-dosya-editoru]] ^f3-ui-08
  - Tek tıklama, çift tıklama, ⏎ / boşluk ve bağlam menüsündeki "Düzenleyicide aç" dosyayı açar; aynı dosya grupta zaten açıksa o sekme öne gelir. "Varsayılan uygulamayla aç" bağlam menüsünde kalır. Uzak (SSH) dosyalar açılmaz.
  - Editör Monaco'dur (VS Code'un editörü, [[0021-monaco-editor-tab]]): satır numarası, renklendirme, çoklu imleç, katlama, minimap, bul / değiştir, parantez eşleme, otomatik girinti, geri al / yinele.
  - Sekme şeridinde terminallerden sonra durur; kaydedilmemiş değişiklik ● ile görünür. Kapatırken, gruptan silerken ve çıkarken kaydedilmemiş değişiklik sorulur.
  - Kaydetme güvenli: sembolik bağın hedefine, izinler korunarak; dosya diskte değiştiyse "Üzerine yaz / Diskten yükle" sorulur. Metin olmayan ve 10 MB'tan büyük dosyalar açılmaz.
  - Ağ yok: editör yalnızca paket içi dosyaları yükler, diske önbellek yazmaz. Açık editörler yalnızca bellekte; yeniden açılışta gelmez (kalıcılık [[ROADMAP#^f3-ui-01]] ile).
- [x] **F3-UI-09** Markdown önizlemesi (lead isteği, 2026-12-10): düzenleyici sekmesinde Markdown dosyaları için "Düzenle / Bölünmüş / Önizleme" ve ⇧⌘V; önizleme yazarken güncellenir, bölünmüşte editörün kaydırmasını izler · [[domain-window-layout]] — elle doğrulandı (lead, 2026-12-10; [[manual-verification]] adım 20) · ✅ · efor S · [[0021-monaco-editor-tab#Güncelleme (2026-12-10) — Markdown önizlemesi]] · [[sdd#15.9 Dosya düzenleyici sekmesi]] · [[2026-12-10-feat-window-layout-markdown-onizleme]] ^f3-ui-09
  - markdown-it (GFM tabloları, üstü çizili, görev listeleri, otomatik bağlantı); kod blokları Monaco ile renklenir; HTML DOMPurify ile temizlenir, betik çalışmaz.
  - Yalnızca açık Markdown dosyalarının klasörleri altındaki yerel görseller gösterilir; uzak görsel yüklenmez (ağ yok).
  - `#başlık` önizlemede kaydırır, göreli dosya bağlantısı Kovan'da düzenleyici sekmesinde açılır, `http(s)` / `mailto` yalnızca tıklanınca varsayılan tarayıcıda açılır.
  - Son seçilen mod sonraki Markdown dosyalarına geçer (yalnızca bellekte).
- [x] **F3-UI-10** ⌘K paletinde açık dosyalar (lead isteği, 2026-12-10): bütün gruplardaki açık düzenleyici sekmeleri paletin "Dosyaya geç" bölümünde ve yeni "Dosyalar" kapsamında; ⏎ sekmeyi öne getirir · [[domain-palette]] — elle doğrulandı (lead, 2026-12-10; [[manual-verification]] adım 21) · ✅ · efor S · [[sdd#16.2 İndeks ve eşleştirme]] · [[2026-12-10-feat-palette-acik-dosyalar]] ^f3-ui-10
  - Satır: dosya adı, klasörü, grup adı ve kaydedilmemiş işareti; dosya adı, klasör, grup ve dil adıyla bulunur (Türkçe katlama).
  - Başka gruptaki dosya sekme şeridini o gruba geçirir; sidebar'daki terminal seçimi değişmez, seçili terminale tıklamak terminali geri getirir.
- [x] **F3-UI-11** Sol ve sağ paneli gizle / göster (lead isteği, 2026-12-11; sıradaki ilk iş): sidebar ve sağ panel başlık çubuğundaki düğmelerle, ⌘0 / ⌥⌘I ile ve Görünüm menüsünden açılıp kapanır; görünürlük yeniden açılışta geri gelir · [[domain-window-layout]] — elle doğrulanacak ([[manual-verification]] adım 23) · ✅ · efor S · [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]] · [[2026-12-11-feat-window-layout-panel-gizle-goster]] ^f3-ui-11
  - Başlık çubuğunda trafik ışıklarının yanında sidebar düğmesi, sağ uçta sağ panel düğmesi; panel açıkken düğme seçili görünür, ipucu kısayolu söyler.
  - Menü öğesi duruma göre "Gizle" / "Göster" der; ayırıcıyı sürükleyerek kapatılan panel de kapalı sayılır.
  - Sidebar'ın görünürlüğü pencere tercihlerinde saklanır (şema değişmez); sağ panelinki çalışma alanı kaydında kalır.
- [x] **F3-AGT-03** Bağımsız yan asistan (lead isteği, 2026-12-11): asistan terminal oturumundan bağımsız, kayıtlı hesaplardan biri ve seçilen modelle çalışır; sekme ve grup geçişi asistanın hesabını, modelini ve konuşmasını etkilemez; etkin sekmenin içeriğini (ajan, düz kabuk, ssh terminali ya da açık belge) bağlam olarak okuyabilir · [[domain-agent-adapters]] — yerine geçen CLI ile uçtan uca doğrulandı; gerçek Claude Code ve Codex ile elle doğrulanacak ([[manual-verification]] adım 24); ilk kullanımda bulunan hatalar düzeltildi: eski Codex modelleri, uzun bekleme, büyümeyen girdi · ✅ · efor M · [[0015-side-assistant-headless-cli#Güncelleme (2026-12-11) — bağımsız asistan]] · [[2026-12-11-feat-agent-adapters-bagimsiz-asistan]] · [[2026-12-11-fix-agent-adapters-asistan-modeller-yanit-girdi]] ^f3-agt-03
  - Asistan "Oturum" sekmesinde kalır; oturum açık değilken de kullanılabilir. Hesap ve model asistanın kendi seçicisinden seçilir, pencere tercihlerinde saklanır; konuşma tek ve yalnızca bellekte.
  - "Bağlam" anahtarı (varsayılan açık): etkin sekmenin terminal metni (kaydırma geçmişi dahil, son satırlarla sınırlı) ya da düzenleyicideki belge mesaja eklenir; gönderilmeden önce anahtar / jeton biçimleri maskelenir.
  - Claude Code'a ek olarak Codex CLI hesapları da (`codex exec`, salt okunur sandbox, JSON çıktı, `resume`) — belge ve yardım metninden türetilmiş, gerçek CLI ile doğrulanacak.
  - Motor sözleşmesine kaydırma geçmişi dahil metin okuma eklenir ([[0012-engine-provides-surface]] sözleşmesi, önce tasarım notu).
- [x] **F3-UI-12** Sekme grubunda iki sekmeyi yan yana gösterme (split view, lead isteği, 2026-12-11): aynı gruptaki iki sekme — terminal ve terminal ya da terminal ve Gezgin'den açılmış düzenleyici — içerik alanını ikiye bölerek aynı anda görünür · [[domain-window-layout]] — elle doğrulanacak ([[manual-verification]] adım 25) · ✅ · efor M · [[sdd#15.4 Bölme (split) modeli]] · [[2026-12-11-feat-window-layout-yan-yana-sekmeler]] ^f3-ui-12
  - Başlık çubuğundaki böl düğmesi, ⌘D (yan yana) / ⌘⇧D (alt alta) ve sekmenin bağlam menüsü; ayırıcı sürüklenerek oran değişir; odaktaki bölme işaretlidir, tıklanan bölme odağı alır.
  - Gruptaki başka bir sekmeyi seçmek odaktaki bölmenin yerini alır (seçilen düzenleyici, varsa düzenleyici bölmesinin); bölmedeki sekme kapanınca ya da başka gruba taşınınca bölme biter. Her grubun bölmesi kendinedir; yalnızca bellekte.
  - İki düzenleyici yan yana yok (pencerede tek Monaco yüzeyi, [[0021-monaco-editor-tab]]); bölme ağacı, yakınlaştırma ve kalıcılık [[ROADMAP#^f3-ui-01]]'de kalır.
- [ ] **F3-UI-01** Bölmeler (iki sekmelik tek düzeyli bölme [[ROADMAP#^f3-ui-12]] ile geldi; ⌘D / ⌘⇧D onun): bölme ağacı, bir bölmeyi yakınlaştırma, bölme ağacının kalıcılığı; bölme içeriği terminal dışı türleri de taşıyacak biçimde (Değişiklikler, tarayıcı) · [[domain-window-layout]] · ⬜ · efor M · [[sdd#15.4 Bölme (split) modeli]] ^f3-ui-01
- [ ] **F3-AGT-01** Yerel model profilleri (deneysel): Claude Code, Ollama (≥ 0.14) ya da LM Studio (≥ 0.4.1) Anthropic uyumlu uç noktasıyla (`ANTHROPIC_BASE_URL` + yer tutucu jeton); Codex `--oss` ile; model listesi yerel sunucudan; kullanım göstergesinde "yerel"; küçük modellerde araç çağrısının güvenilmez olduğu uyarısı. Önce ADR: yerel profil türü ve localhost isteklerinin "tek ağ çağrısı" kuralına istisnası · [[domain-accounts]] · ⬜ · efor S–M · [[sdd#7.2 Swift tipleri]] (`ProviderKind.local`) ^f3-agt-01
- [ ] **F3-UI-02** Değişiklikler bölmesi (salt okunur): oturum dizininin `git diff`'i; dosyalar hook olaylarından oturuma atfedilir; birleşik / yan yana görünüm · [[domain-window-layout]] · ⬜ · efor M ^f3-ui-02
- [ ] **F3-UI-03** Diff satırlarına yorum; yorumların ajana tek istem olarak gönderilmesi (model değiştirmedeki kuralla: yalnızca boşta ve boş istemde, aksi hâlde kuyruk) · [[domain-window-layout]] · ⬜ · efor S–M · [[sdd#25.1 Riskler]] ^f3-ui-03
- [ ] **F3-UI-04** Sidebar satırında bağlam: diff boyutu, dinlenen portlar, açık PR (`gh` kuruluysa) · [[domain-window-layout]] · ⬜ · efor S ^f3-ui-04
- [ ] **F3-UI-05** Hesaba göre süzme: sidebar ve ⌘K'da tek hesabın oturumları (SDD Faz 2 kapsamından) · [[domain-palette]] · ⬜ · efor S · [[sdd#24. Yol haritası]] ^f3-ui-05
- [x] **F3-UI-06** Sağ panel iki sekme: "Oturum" (oturum, bağlam penceresi, yan asistan) ve "Gezgin" — terminalin çalışma dizini VS Code Explorer gibi açılıp kapanan ağaç; önce klasörler, tembel listeleme, yenile, bağlam menüsü (yolu kopyala, terminale ekle, Finder'da göster, aç); seçili sekme saklanır (lead isteği, 2026-12-10; sıra dışı öne alındı) · [[domain-window-layout]] — elle doğrulandı (lead, 2026-12-10) · ✅ · efor M · [[0016-remote-explorer-over-ssh]] · [[2026-12-10-feat-window-layout-sag-panel-sekmeleri-gezgin]] ^f3-ui-06
- [x] **F3-TERM-01** SSH uzak gezgini: ön plandaki `ssh`'ın hedefi ayrıştırılır; kullanıcı onayıyla Kovan kendi kısa `ssh -o BatchMode=yes` bağlantısıyla, bağlanılan kullanıcının yetkisinde salt okunur listeler (parola sorulmaz); uzak OSC 7 yerel dizinin üzerine yazmaz. ADR: ağ kuralına istisna. Düzeltme (2026-12-10): `su` / `sudo -i` sonrası gezgin ilk kullanıcıda kalıyordu — uzak kullanıcı ve `cd` istem başlığından okunuyor, o kullanıcı olarak listeleme onayla (parolasız `sudo -n`, sonra doğrudan bağlantı) · [[domain-terminal-core]] — gerçek sunucuda elle doğrulandı (lead, 2026-12-10) · ✅ · efor M · [[0016-remote-explorer-over-ssh]] · [[2026-12-10-feat-window-layout-sag-panel-sekmeleri-gezgin]] · [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]] ^f3-term-01
- [x] **F3-UI-07** Gezgin ağacında klavye ile gezinme: ↑ ↓, → aç / içine gir, ← kapat / üst klasör, ⏎ / boşluk aç, Home / End, Page Up / Down; esc klavyeyi terminale verir; satıra tıklamak gezgine odak verir; seçim görünür alanda tutulur (lead isteği, 2026-12-10) · [[domain-window-layout]] — gerçek klavyeyle elle doğrulandı (lead, 2026-12-10) · ✅ · efor S · [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]] ^f3-ui-07
- [ ] **F3-AGT-02** `kovan` CLI ve yerel kontrol API'si (eski Faz 3'ten öne alındı): sekme / bölme açma, bildirim, amaç; ajanların ve betiklerin kullanacağı soket uçları — tarayıcı ve cihaz paketlerinin tabanı. Yetki modeli [[sdd#18.2 Tehdit modeli (özet)]]'e eklenir; karar verme yine yalnızca UI'dan · [[integration-map]] · ⬜ · efor M · [[sdd#5.2 Süreç modeli]] ^f3-agt-02

### Tamamlanma koşulları
- [ ] Bir sekme terminal + Değişiklikler bölmesiyle açılıyor ve uygulama yeniden açılınca düzen geri geliyor.
- [ ] Bir Ollama ya da LM Studio profili iki bulut hesabıyla aynı anda çalışıyor; profiller arası ortam sızıntısı yok.
- [ ] Diff'e bırakılan yorumlar ajana tek istem olarak gidiyor ve düzeltme yeni diff olarak görünüyor.
- [x] Sağ paneldeki "Gezgin" terminalin dizinini izliyor; `ssh` ile bağlanılan sunucuda onaydan sonra uzak dizini, bağlanılan kullanıcının yetkisiyle listeliyor; kullanıcı geçişinde onayla o kullanıcı olarak — gerçek sunucuda doğrulandı (lead, 2026-12-10).

## Faz 4 — Ajanın gördüğü yüzeyler: tarayıcı, worktree, cihazlar

Amaç: ajanın çalışan uygulamayı görmesi ve paralel işlerin ayrışması. Resmi uygulamalar bunları tek sağlayıcı için sunuyor; Kovan'ın farkı aynı yüzeyleri her hesap ve sağlayıcıyla, CLI'ın kendisi üzerinde sunmak.

- [ ] **F4-UI-01** Tarayıcı bölmesi (WKWebView): terminaldeki localhost bağlantıları ve tespit edilen portlar burada açılır. Önce ADR: gömülü tarayıcı WKWebView'dur, Chromium gömülmez; Chrome'a özgü ihtiyaçlar (CDP, DevTools) için ajan harici Chrome'u MCP ile kullanır · [[domain-window-layout]] · ⬜ · efor S · [[ROADMAP#^f3-ui-01]] ^f4-ui-01
- [ ] **F4-AGT-01** Tarayıcı ajan API'si: `kovan browser` ile erişilebilirlik ağacı anlık görüntüsü, tıklama, doldurma, bekleme; ajanlara skill / MCP olarak sunulur; WKWebView sınırları (ağ yakalama, görünüm alanı emülasyonu yok) belgelenir · [[integration-map]] · ⬜ · efor M · [[ROADMAP#^f3-agt-02]] ^f4-agt-01
- [ ] **F4-UI-02** İsteğe bağlı worktree: "worktree'de aç", proje başına kurulum / temizlik betikleri, birleşen dalın temizliğini önerme; Git iş akışını kullanıcıdan devralmaz · [[domain-window-layout]] · ⬜ · efor M ^f4-ui-02
- [ ] **F4-AGT-02** Cihaz yardımcısı: profile XcodeBuildMCP ve mobile-mcp kurulumu (hook kurulumundaki fark ve onay deseniyle); iOS Simulator ve Android emülatörünü Kovan'dan başlatma (harici pencere) · [[domain-agent-adapters]] · ⬜ · efor S ^f4-agt-02

### Tamamlanma koşulları
- [ ] Ajan bir dev sunucusunu başlatıp Kovan'ın tarayıcı bölmesinde açıyor ve `kovan browser` ile bir formu doldurup sonucu doğruluyor.
- [ ] İki ajan aynı depoda ayrı worktree'lerde çalışıyor; Değişiklikler bölmeleri birbirine karışmıyor.
- [ ] Bir React Native projesinde ajan uygulamayı simülatörde çalıştırıyor ve MCP üzerinden ekran görüntüsüyle doğruluyor.

## Faz 5 — Cila ve ölçek

- [ ] **F5-UI-01** Açık tema · [[ui-design]] · ⬜ · efor M ^f5-ui-01
- [ ] **F5-UI-02** Erişilebilirlik denetimi · [[app-map]] · ⬜ · efor M ^f5-ui-02
- [ ] **F5-OPS-01** Performans hedefleri ve CI gerileme kapısı · [[terminal-map#Performance]] · ⬜ · efor M · [[sdd#21.5 Performans testleri]] ^f5-ops-01
- [ ] **F5-OPS-02** Teşhis paketi · [[domain-security]] · ⬜ · efor S · [[sdd#23. Gözlemlenebilirlik]] ^f5-ops-02
- [ ] **F5-OPS-03** Resmi `homebrew/cask` başvurusu (popülerlik eşiği ve Gatekeeper denetimi) · [[workspace-map#Signing & Distribution]] · ⬜ · efor S · [[ROADMAP#^f2-ops-06]] ^f5-ops-03
- [ ] **F5-CORE-01** ADR (yalnızca tasarım): `kovand` arka plan servisi ve uzaktan erişim mimarisi — eşleştirme, uçtan uca şifreli aktarıcı, kullanıcı açmadıkça kapalı, "kararlar yalnızca UI'dan" kuralının eşleşmiş cihazı kapsayacak biçimde genişletilmesi, NFR-09'a etkisi · [[domain-security]] · ⬜ · efor S · [[sdd#5.2 Süreç modeli]] ^f5-core-01
- [ ] libghostty değerlendirmesi — yalnızca performans hedefleri tutmazsa: [[ROADMAP#^f0-term-02]].

## Faz 6 — Uzaktan erişim ve iOS (v2)

- [ ] **F6-CORE-01** `kovand` (launchd ajanı): oturumlar uygulama kapanınca da yaşar · [[domain-session-state]] · ⬜ · efor L · [[ROADMAP#^f5-core-01]] ^f6-core-01
- [ ] **F6-UI-01** iOS uygulaması: çok hesaplı onay kutusu ve durum panosu; QR ile eşleştirme; TestFlight, ardından App Store · [[domain-approval]] · ⬜ · efor L · [[ROADMAP#^f5-core-01]] ^f6-ui-01
- [ ] **F6-OPS-01** Uçtan uca şifreli aktarıcı servis · [[workspace-map]] · ⬜ · efor M ^f6-ops-01
- [ ] [REVIEW NEEDED] Gelir modeli: Mac uygulaması açık kaynak; iOS uygulaması ve aktarıcı ücretli olabilir (open-core) — lead kararı.

### Sonraki fazlara ertelenenler

- [ ] **F2-AGT-02** Gemini CLI adaptörü · [[domain-agent-adapters]] — **ertelendi** (lead, 2026-12-09): önce Claude Code ve Codex doğrulanır; hedef CLI (Gemini CLI → Antigravity CLI) bu paket ele alındığında seçilir · ⬜ · [[sdd#10.5 Gemini CLI adaptörü]] ^f2-agt-02
- [ ] **F0-AGT-03** Gemini CLI fikstürleri ve Q3 / Q4 — Faz 0'daki satırı ([[ROADMAP#^f0-agt-03]]) bu paketle birlikte ele alınır.
- [ ] Android emülatör görüntüsünü bölmeye gömme (gRPC, pencere olmadan) — [[ROADMAP#^f4-agt-02]] sonrası, talebe göre · efor M
- [ ] iOS Simulator görüntüsünü bölmeye gömme (özel SimulatorKit / CoreSimulator API'si, deneysel bayrak; her Xcode sürümünde kırılma riski) · efor L
- [ ] SSH ile uzak makine profilleri; oturum paylaşımı; ekip ayarları; grafik protokolleri — [[sdd#24. Yol haritası]] v2 adayları.

### Alınmayanlar
- Mac App Store dağıtımı — App Sandbox ile bağdaşmaz ([[0007-developer-id-distribution]]).
- Chromium gömme (CEF) — paket boyutu; WKWebView ve harici Chrome + MCP yeterli ([[ROADMAP#^f4-ui-01]]).
- Ghostty yapılandırma uyumu — motor SwiftTerm ([[0002-terminal-engine-abstraction]]).
- Checkpoint / geri sarma — Git ve CLI'ların kendi oturum geçmişi kullanılır; talep olursa yeniden değerlendirilir.

Aday kapsamlar: her alan notunun "Planlanan kapsam" bölümü ([[HOME#Alanlar]]).

## Ortak tamamlanma tanımı (DoD)

- Kalite kapısı geçti (`scripts/gate.sh`).
- Kasa güncel ve `scripts/vault.py check` temiz: haritalar, alan notları, bu nottaki satır, worklog.
- Tasarım notu ya da ADR ile fark varsa aynı değişiklikte kaydedildi.
- Commit ve `main`'e birleştirme lead onayıyla yapıldı.

Ayrıntı: [[methodology#Definition of Done]].
