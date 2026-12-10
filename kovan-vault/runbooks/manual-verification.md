---
title: Elle doğrulama — Faz 1 kabulü
type: runbook
project: workspace
domains: [accounts, agent-adapters, session-state, window-layout, palette, terminal-core]
status: active
updated: 2026-12-10
description: Gözetimsiz geliştirmede denenemeyen her şeyin (gerçek Claude Code, gerçek klavye / fare, macOS bildirimi, Xcode) sıralı denetim listesi; her adım bir kabul koşuluna ya da bir REVIEW NEEDED maddesine bağlanır.
aliases: [Elle doğrulama listesi, Manuel test]
tags: [type/runbook, status/active]
related: ["[[ROADMAP]]", "[[app-map]]", "[[integration-map]]", "[[terminal-map]]", "[[workspace-map]]", "[[HOME]]"]
---
# Elle doğrulama — Faz 1 kabulü

## Ne zaman kullanılır
Faz 1 kodu tamam; otomatik denetimler (`scripts/gate.sh --e2e`) geçiyor. Bu liste, ekran kilitliyken ve gerçek ajan CLI'si olmadan **denenemeyen** kısımları kapatır. Bir adım başarısız olursa ilgili haritadaki maddeye not düşülür.

## Ön koşullar
- `scripts/gate.sh --e2e` → `GATE PASSED`.
- `scripts/make-app.sh release` → `build/Kovan.app` (ad-hoc imzalı, yerel kullanım için).
- Giriş yapılabilecek en az bir, tercihen iki Claude hesabı; `claude` CLI kurulu.
- Paketli uygulama gerçek konumları kullanır: `~/Library/Application Support/Kovan`, `~/.kovan/profiles`, Keychain (`app.kovan.account`). Denemeyi yalıtmak için: `KOVAN_DATA_DIR=<dizin> KOVAN_PROFILES_DIR=<dizin> build/Kovan.app/Contents/MacOS/Kovan`.

## Adımlar
1. **Xcode** — `Kovan.xcodeproj`'u aç, SwiftTerm derleme eklentisi için "Trust & Enable" de, `Kovan` şemasıyla derle. Paketin içinde `Contents/Helpers/kovan-hook` olmalı (yoksa hiçbir hook Kovan'a ulaşmaz — [[2026-12-09-fix-repo-xcode-embed-kovan-hook]]); derlemeden önce açılmış ajan sekmeleri hook'lara bağlanamaz, yeniden açılmalı. (`xcodebuild` o zamana dek çalışmaz — [[0014-swiftpm-app-build]].)
2. **Kabuk** — uygulamayı aç: istem gelir, yazı yazılır, `vim` / `less` açılınca başlıkta komut adı görünür; ⌘F ile arama çubuğu açılır ve bulur. — [[terminal-map#Known Issues / Gotchas]]
3. **Mevcut hesabı bağlama** — ⌘, → yeni hesap → "Mevcut hesabı bağla": ev dizinindeki `~/.claude-*` hesapları kısa kod ve e-postayla listelenir; birini seç ya da kısa kodunu yaz (örn. `claude-is`). Hook farkı o hesabın kendi `settings.json` dosyası için gösterilir; onayla ya da "Hook olmadan kaydet". ⌘T ile aç: oturum o hesapla, aynı geçmişle başlar; aynı kısa kod normal terminalde eskisi gibi çalışır; hesap silinince dizin yerinde kalır. — [[ROADMAP#^f2-ui-03]] — **Doğrulandı (lead, 2026-12-09):** Claude Code ve Codex ile bağlantı.
4. **Hesap oluşturma** — ⌘, → yeni hesap: ad, harf, renk; hook farkı okunur, "Onayla ve kur"; ardından "Giriş oturumu aç" ile CLI'nin kendi giriş akışı. `<profil>/claude/settings.json` içinde hook'lar ve varsa önceki status line zinciri kontrol edilir. İkinci hesap için tekrarla. — [[ROADMAP#^f1-ui-09]], [[integration-map#Hook Installation]] — **Doğrulandı (lead, 2026-12-09):** Claude Code ve Codex ile hesap oluşturma.
5. **Ajan oturumu** — ⌘T → hesap, model, dizin → ⏎. "Testleri yaz" gibi bir istem: durum "Çalışıyor", ikon ≤ 2 sn içinde Test; inspector'da model, branch, bağlam ve kullanım çubukları dolar. — MVP koşulları 3 ve 6, [[ROADMAP#^f0-agt-01]] — **Kısmen doğrulandı (lead, 2026-12-09):** oturum açılıyor ve işlem yapılıyor; inspector'da Provider, Account, Directory doğruydu, Model / Branch "—" ve Bağlam "Veri yok" kalıyordu → [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] sonrası yeniden denendi (lead): Branch doğru, Model ve Bağlam hâlâ boş — asıl neden Xcode derlemesinde `kovan-hook`'un olmaması, [[2026-12-09-fix-repo-xcode-embed-kovan-hook]] ile düzeltildi. **Doğrulandı (lead, 2026-12-09):** Xcode derlemesinde yeni sekmelerde Model, Branch ve Bağlam penceresi görünüyor. Durum, ≤ 2 sn içinde Test ikonu ve Claude'da kullanım çubukları ayrıca bildirilmedi.
6. **Onay** — ajan izin istediğinde: etkin sekmede kart, başka sekmedeyken satırda / grup başlığında işaret ve durum çubuğunda sayı; uygulama arka plandayken macOS bildirimi ve Dock rozeti; bildirime tıklayınca doğru sekme. Onay terminalde verilir. `PermissionRequest` hook'u karar yazmadığında CLI'nin kendi istemini gösterdiği doğrulanır (Q1). Ardından "Onayları Kovan'daki karttan ver" işaretli ikinci bir profille: kartta düğmeler görünür, "Evet" aracı çalıştırır, "Hayır" reddeder, 50 sn beklenirse CLI kendi istemini gösterir. — [[ROADMAP#^f2-ui-02]] — MVP koşulu 2, [[ROADMAP#^f1-ui-08]]
7. **Model / hesap** — ⌘K → "opus" → ⏎: `/model …` yazılır, başlık / sidebar / inspector güncellenir; tur sürerken seçilirse tur bitince yazılır; ⌥⏎ yeni sekme açar; ⌘⇧A ile başka hesap yeni sekmede açılır. — MVP koşulu 4
8. **İki hesap, 3 × 3** — üç grup, her birinde üç ajan sekmesi, iki hesapla: her sekme kendi hesabının rozetini taşır; bir hesabın `~/.kovan/profiles/<ad>/claude` dizininde diğerinin oturumu görünmez. — MVP koşulu 1
9. **Sidebar ve sekmeler** — sürükleyerek sıralama, başka gruba taşıma, grup sıralama; çift tıklamayla yeniden adlandırma; bağlam menüleri (amaç, hesapla aç, kapat); sekme şeridinde sürükleme; ⌘[ / ⌘], ⌥⌘↑↓, ⌘⇧U, ⌘0, ⌘1…9. — [[ROADMAP#^f1-ui-04]], [[app-map#Commands & Shortcuts]]
10. **Kapatma ve yeniden açma** — çalışan ajan sekmesinde ⌘W sorar, boş kabukta sormaz; uygulamayı kapat-aç: gruplar, sekmeler, sıra, dizinler, inspector / composer durumu geri gelir; ajan sekmesinde "Devam ettir" CLI sohbetini sürdürür (`--resume`). — MVP koşulu 5, [[ROADMAP#^f2-ui-01]]
11. **Elle başlatma** — kabuk sekmesinde `CLAUDE_CONFIG_DIR=<profil dizini> claude`: sekme ajan sekmesine döner, çıkınca yeniden kabuk olur.
12. **Hesap silme** — açık sekmesi olan hesabı sil: sekmeler çalışmaya devam eder; hook'lar kaldırılır, dizin yalnızca işaretlenirse silinir.
13. **Codex** — Codex hesabı oluştur (hook farkı `hooks.json` için gösterilir), ⌘T ile aç: Codex ilk çalıştırmada hook'ları gözden geçirip güvenmeni ister (`/hooks`); güvenince durum, model ve amaç güncellenir; ⌘K ile `/model` değişimi; onay isteği kartta görünür. — [[ROADMAP#^f2-agt-01]], [[ROADMAP#^f0-agt-02]] — **Kısmen doğrulandı (lead, 2026-12-09):** hesap oluşturma, bağlantı ve işlem çalışıyor; inspector'da model ve bağlam görünüyor (lead, 2026-12-09, adım 5 ile birlikte); `/model` değişimi ve kart ayrıca bildirilmedi.
14. **Yan asistan ve terminal ayarları** — bir Claude hesabıyla açılmış sekmede sağ paneldeki "Asistan"a bir soru yaz: yanıt panelde görünür, terminaldeki oturumun durumu değişmez; ikinci soru aynı sohbeti sürdürür; "Yeni sohbet" sıfırlar; asistan dosya değiştirmeyi denerse reddedilir (salt okunur). Asistan girdisine yazdıktan sonra terminale tıkla: klavye terminale döner. Başlıktaki dişliyle ad, ikon ve grubu değiştir. — [[ROADMAP#^f2-ui-04]], [[0015-side-assistant-headless-cli]]
15. **Pencere kromu** — Xcode'dan derleyip aç: Dock'ta Kovan ikonu görünür (beyaz kare değil; görünmüyorsa [[workspace-map#Known Issues / Gotchas]] — [[2026-12-09-fix-repo-dock-icon-bundle-date]]). Butonların, çiplerin, sekmelerin, sidebar satırlarının ve palet öğelerinin üzerinde işaret eden el çıkar; ⌘T / hesaplar / palet açıkken terminalin üstündeki butonlarda da metin imleci (I-beam) değil el görünür; terminal metninin üzerinde I-beam sürer. Başlık çubuğunun boş yerine çift tıkla: pencere ekranı doldurur, ikinci çift tıklama eski boyutuna döndürür (Sistem Ayarları ▸ Masaüstü ve Dock tercihine uyar); boş yerden sürükleyince pencere taşınır. — [[2026-12-09-fix-window-layout-cursor-dock-icon-titlebar]] — **Doğrulandı (lead, 2026-12-09):** el imleci, çift tıklamayla büyütme / geri alma, Xcode derlemesi ve Dock ikonu; başlık çubuğundan sürükleme ayrıca bildirilmedi.
16. **Klavye ve kaydırma çubuğu** — Türkçe Q düzeninde kabukta ⌥4 → `$`, ⌥Q → `@`, ⌥7 → `{` yazılır (`ESC` dizisi değil); ⌥← / ⌥→ kelime atlar, ⌥⌫ kelime siler; Claude Code'da ⌥⏎ yeni satır açar. Uzun bir çıktıdan sonra (`seq 1 5000`) terminalin sağında kaydırma çubuğu sürekli görünür; tutup sürükleyince scrollback'te gezilir, boşluğa tıklamak sayfa atlar, en alta sürükleyince istem görünür; `vim` / `less` içinde çubuk pasiftir. — [[2026-12-09-fix-terminal-option-key-scrollbar]] — **Doğrulandı (lead, 2026-12-09):** Option ile karakter girişi ve kaydırma çubuğu çalışıyor.
17. **Durum rozeti** — Claude Code ve Codex sekmesi aç: açılış ekranından sonra rozet "Starting"den "Idle"a geçer; bir istem gönder: ajan çalışırken "Running", yanıt bitip ~3 sn sessiz kalınca "Completed" (başka sekmedeyken okunmadı işareti). Kendi yazdığın tuşlar "Running" yapmaz. Ardından `/usr/bin/log show --last 10m --info --predicate 'subsystem == "app.kovan" AND category == "bridge"'` ile hangi hook olaylarının geldiği okunur (zsh'ın kendi `log` komutu olduğu için tam yol gerekir): yalnızca `StatusLine` geliyorsa CLI hook'ları atlıyordur (Claude Code: klasör güveni, `allowManagedHooksOnly`, `disableAllHooks`; Codex: `/hooks` güveni). — [[2026-12-09-fix-session-state-agent-status-badge]] — **Doğrulandı (lead, 2026-12-09):** Claude Code ve Codex'te rozet Running / onay / Completed sırasıyla değişiyor; günlükte iki CLI'ın hook olayları geliyor, reddedilen yok. Açılıştan sonra ilk isteme kadar "Idle"a geçiş ayrıca bildirilmedi. — [[2026-12-09-docs-hook-log-findings]]
18. **Ölçümler** — `scripts/measure-nfr.sh` hedef makinede (M1 / M2 temel model) ve yeniden başlatma sonrası soğuk açılışta. — MVP koşulu 6, [[terminal-map#Performance]]
19. **Düzenleyici sekmesi** — Gezgin'de bir `.swift`, bir `.md` ve bir `.json` dosyasına tıkla: her biri grubun terminallerinden sonra bir sekmede açılır, renklendirme dile uyar, başlıkta dil ve `Sat / Süt` görünür; terminal sekmesine dönünce terminal çizilmeye devam eder. Editörde yaz (Türkçe Q ile `ğüşıöç İ`, ölü tuşlar), ⌘Z / ⇧⌘Z, ⌘F / ⌥⌘F, ⌘D, ⌘/, ⌥ tıklamayla çoklu imleç, katlama, minimap; ⌘S kaydeder (sekmedeki nokta kaybolur). Editör açıkken ⌘K paleti, ⌘T, ⌘W, ⌘[ / ⌘], ⌘1…9, ⌥⌘I uygulamanın kendi kısayolu olarak çalışır. Kaydetmeden ⌘W: "Kaydet / Kaydetme / Vazgeç" sorulur; Kovan'dan çıkış da sorar. Dosyayı başka bir editörde değiştirip Kovan'da kaydet: "Üzerine yaz / Diskten yükle" şeridi çıkar. Çalıştırılabilir bir betiği kaydet: `ls -l` izinleri korur. Bir PNG'ye tıkla: "metin değil" ve "Varsayılan uygulamayla aç". `log stream` ya da Ağ izleyicide editörden giden ağ isteği yok. — [[ROADMAP#^f3-ui-08]], [[0021-monaco-editor-tab]]

## Doğrulama
Adım 5–8 ve 10 geçtiyse [[ROADMAP#Faz 1]] "Tamamlanma koşulları" işaretlenir; F0-AGT-01 için bu oturumlardan hook yükleri kaydedilip fikstürlere eklenir.

## Geri alma
Deneme yalıtılmış dizinlerle yapıldıysa o dizinler silinir. Gerçek konumlarla yapıldıysa: hesaplar ekranından hesapları sil (hook'lar ve Keychain girdisi kalkar), ardından `~/Library/Application Support/Kovan` ve `~/.kovan` elle kaldırılır.

## Lead kararını bekleyenler
- "Hook olmadan kaydet" seçeneği kalsın mı — [[sdd#14.1 Hesap profili yaşam döngüsü]].
- Bölmeler ve sonraki paketler — [[ROADMAP#^f3-ui-01]]; yayın kapısı — [[ROADMAP#Faz 2 — Yayın kapısı ve açık beta (0.x)]]. Gemini / Antigravity sonraki fazlara ertelendi (2026-12-09); hedef CLI seçimi o zaman yapılır — [[ROADMAP#^f2-agt-02]], [[sdd#10.5 Gemini CLI adaptörü]].
- CI'da eklenti doğrulamasının atlanması — [[0014-swiftpm-app-build]].

## İlişkiler
- [[workspace-map]] · [[app-map]] · [[ROADMAP]]
- Faz 0 kapanışı için hook fikstürü kaydı (Q1, Q2) ayrı oturumda: [[record-hook-fixtures]].
