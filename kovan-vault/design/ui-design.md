---
title: Kovan — Görsel Tasarım Referansları
type: design
project: app
domains: [window-layout, palette, purpose, accounts, session-state, settings]
status: active
updated: 2026-12-11
description: Görsel doğruluk kaynakları — birincil kaynak Design/design-system/ (Claude Design System dışa aktarımı - token'lar, bileşenler, ikonlar, logo, uygulama ikonu); Design/ altındaki üç eski tasarım tuvali yerleşim referansı olarak kalır.
aliases: [Görsel tasarım, Tasarım tuvali, Maketler, Tasarım sistemi]
tags: [type/design, project/app]
---
# Kovan — Görsel Tasarım Referansları

Kovan'ın görsel kaynakları depoda `Design/` altında durur. Bu not onların dizinidir; dosyaların kendisi kasaya alınmaz.

**Öncelik:** `Design/design-system/` (tasarım sistemi) birincil kaynaktır. Aşağıdaki üç maket yerleşim ve akış için referans olarak kalır; bir değer (renk, ölçü, yarıçap, ikon, logo) maketle tasarım sistemi arasında farklıysa tasarım sistemi geçerlidir.

## Tasarım sistemi

`Design/design-system/` — Claude Design System'den dışa aktarılan Kovan tasarım sistemi (2026-12-09, lead'in `Companies/kovan-terminal/Kovan/` klasöründen birebir kopya; ajanlar için salt okunur).

| Dosya | İçerik | Uygulamadaki karşılığı |
|---|---|---|
| `README.md` | İlkeler, içerik dili ve sabit kelimeler, renk rolleri, tipografi, boşluk, köşe, hareket, odak, ikon ve logo kuralları | bütün görünümler |
| `tokens.json`, `tokens.css`, `api/tokens.md` | Renk (koyu + açık), yazı stilleri, boşluk, yarıçap, gölge ve boyut token'ları | `Theme/DesignTokens.swift` (`KovanColor.Hex`, `KovanSpace`, `KovanRadius`, `KovanSize`), `Theme/KovanFont.swift` (`KovanTextStyle`) |
| `components/bundle.css`, `components/*/README.md` | 21 bileşenin kesin ölçüleri ve kuralları (Button, IconButton, Kbd, AccountBadge, StatusDot, StatusPill, PurposeIcon, FilterChip, GroupHeader, SessionRow, Tab, PickerButton, SearchField, PaletteItem, SectionHeader, TerminalLine, ApprovalCard, Composer, Meter, PurposePicker) | `Views/Components.swift` ve bölge görünümleri |
| `assets/UI Icons`, `assets/Purpose Icons` | 29 arayüz + 9 amaç ikonu (24 ızgara, 1.75 çizgi) | `Theme/KovanIcon.swift` (path verisi birebir) |
| `assets/Status` | Beş durum glifi (çember, altıgen, halka, baklava, nokta) | `Theme/StatusGlyph.swift` |
| `assets/Logos` | İşaret, yazı işareti, yatay kilit, tek renk işaretler | `Theme/KovanLogo.swift` (`LogoMark`, `KovanWordmark`, `KovanLockup`) |
| `assets/App Icons` | macOS uygulama ikonu (1024…16 PNG, SVG kaynakları, light / tinted varyantlar) | `App/Assets.xcassets/AppIcon.appiconset`, `scripts/make-app.sh` → `AppIcon.icns` |
| `fonts/` | Inter ve JetBrains Mono değişken woff2 | uygulama aynı ailelerin paketli TTF'lerini kullanır (`Resources/Fonts/`) |

Uyum çalışması: [[2026-12-09-feat-app-design-system-alignment]].

> [!info] Kullanım kuralı
> Maketler **referans makettir, üretim kodu değildir.** İşaretleme ve satır içi stiller tasarımın kesin değerlerini (renk, yazı boyutu, boşluk, yarıçap, gölge, yerleşim) taşır; uygulama bu değerleri kendi bileşenlerinde ve `DesignTokens` üzerinden birebir yeniden üretir, HTML/CSS kopyalanmaz. `Design/` klasörü ajanlar için salt okunurdur; maket değişikliği lead'den gelir.

## Maketler

| Maket | Klasör | Tuval dosyası | Önizleme (PNG) | Karşıladığı tasarım bölümü |
|---|---|---|---|---|
| Ana pencere (etkileşimli) | `Design/main-window/` | `Main.dc.html` | `Ana pencere (etkileşimli)@1x.png` | [[sdd#15. Kullanıcı arayüzü mimarisi]] |
| ⌘K — model, hesap ve terminal değiştirici | `Design/command-palette/` | `Switcher.dc.html` | `⌘K — Model, hesap ve terminal değiştirici@1x.png` | [[sdd#16. Komut paleti (⌘K)]] |
| Amaç ikonları, hesap rozetleri, durumlar | `Design/icons-status/` | `Icons.dc.html` | `Amaç ikonları, hesap rozetleri, durumlar@1x.png` | [[sdd#13.1 Sınıflar ve ikonlar]], [[sdd#12.2 Kurallar]], [[sdd#Ek D — Hesap rozeti ve renk kuralları]] |

Her klasörde ayrıca `README.md` (dışa aktarım açıklaması), `support.js` ve `vendor/` (sayfanın tarayıcıda çalışması için gerekenler; tasarımın parçası değil) bulunur.

## Değerlerin okunması

- Kopyalanacak değerler `*.dc.html` dosyasındaki satır içi `style="…"` özniteliklerinde ve `<helmet><style>` bloğundadır.
- Hızlı bakış için önce PNG önizlemesi okunur; kesin değer gerektiğinde ilgili `*.dc.html` içinde aranır (dosyanın tamamı okunmaz).
- Token adları ve koyu tema değerleri: `Design/design-system/api/tokens.md`, özeti [[sdd#Ek C — Tasarım token'ları (koyu tema)]]. Maket ile tasarım sistemi çelişirse tasarım sistemi geçerlidir; tasarım sisteminden bilinçli sapma lead'e sorulur ve buraya yazılır.
- Yazı tipleri: arayüz Inter, terminal JetBrains Mono; lisansları her maketin `vendor/google-fonts/LICENSES.txt` dosyasındadır.

## Görüntüleme

```bash
cd Design/main-window && python3 -I -m http.server --bind localhost   # http://localhost:8000 → Main.dc.html
```

Dosyaya çift tıklamak da çoğu durumda yeterlidir; sayfanın bir bölümü boş kalırsa yerel sunucu kullanılır. Genel depoda çift tıklamayı sağlayan yükleyici (`vendor/open-from-disk.js`, tasarım aracının ürettiği) yer almaz; orada maketler yalnızca yerel sunucuyla açılır — [[0018-public-repository-export]] (2026-12-10).

## Sapmalar ve kararlar

Uygulamanın bir maketten bilinçli olarak ayrıldığı yerler buraya, tarih ve gerekçeyle yazılır.

- **2026-12-08 — Composer.** Hızlı giriş alanı ve kısayol satırı uygulandı (![[2026-12-08-composer-demo.png]]). Yer tutucu "Opus 5.5 ile konuş"; maketteki "· / komutlar · @ dosya ekle" kısmı o özellikler gelene kadar yok.
- **2026-12-08 — ⌘K paleti.** Terminaller ve komutlar uygulandı (![[2026-12-08-palet-demo.png]]). Maketten farklar: model ve hesap satırları yok (veri henüz yok), eşleşen harfler bal rengiyle vurgulanıyor, satırlarda 7 pt durum noktası var, alt bilgi "⏎ çalıştır" ve sonuç sayısını gösteriyor.
- **2026-12-08 — "Hesap kullanımı" yerine "Hesaplar".** Inspector'ın son bölümü kullanım yüzdesi ve çubuk göstermiyor; kullanım verisi henüz toplanmadığı için yalnızca rozet, ad ve plan listeleniyor ([[sdd#14.4 Kullanım göstergeleri]]).
- **2026-12-08 — Trafik ışıkları yerel.** Makette 12 pt çizilen pencere düğmeleri macOS'un kendi düğmeleridir (14 pt, 20 pt aralık); 48 pt'lik çubukta dikey ortalanır.
- **2026-12-08 — Terminal içeriği gerçek terminaldir.** Maketteki araç satırları ve fark blokları ajan CLI'ının kendi çıktısıdır; Kovan bunları çizmez, yalnızca renk paletini ve yazı tipini sağlar.

Karşılaştırma görüntüsü (demo çalışma alanı, yazılım çizimi): ![[2026-12-08-ana-pencere-demo.png]]

- **Onay kartı (2026-12-09):** kartta karar düğmeleri yok, "Onay terminalde bekleniyor" yazar; karttan karar verme Faz 2. Grup başlığında onay sayısı yalnızca birden fazla onay beklerken gösterilir (makette sayı yok). Görünen oturumun satırında ve sekmesinde işaret olmaz. — [[2026-12-09-feat-f1-ui-08-bildirimler-ve-rozetler]]

- **Kullanım göstergeleri (2026-12-09):** hesap başına bildirilen her pencere için bir çubuk (makette hesap başına tek çubuk); eşikler %70 / %90; inspector 260–420 pt arasında yeniden boyutlanır (varsayılan 300). — [[2026-12-09-feat-f1-ui-06-kullanim-gostergeleri]]

- **Onay kartı — karar düğmeleri (2026-12-09):** hook yanıt beklerken iki düğme ("Evet, çalıştır", "Hayır, başka yol dene"); "Bu oturumda hep izin ver" ve ⏎ / esc kısayolları yok. — [[2026-12-09-feat-f2-ui-02-karttan-karar]]

- **2026-12-09 — Sağ panel ve composer ([[0015-side-assistant-headless-cli|ADR-0015]]).** Lead isteğiyle: terminalin altındaki composer kaldırıldı; sağ panelden "Amaç ve sekme ikonu" ile "Hesaplar" bölümleri çıkarıldı, yerine "Asistan" bölümü geldi (![[2026-12-09-asistan-paneli-demo.png]]); bölme başlığındaki "…" düğmesi dişli oldu ve terminal ayarları penceresini açıyor (![[2026-12-09-terminal-ayarlari-demo.png]]). Maketler bu üç noktada artık uygulamadan farklı.

- **2026-12-11 — Yan yana sekmeler ([[ROADMAP#^f3-ui-12]]).** Başlık çubuğundaki böl düğmesi etkin; bölme açıkken "açık" durumda, alt alta düzende `split-horizontal` ikonu. İçerik alanı 1 pt `line` ayırıcıyla iki bölmeye ayrılır; odaktaki bölmenin üst kenarında 2 pt bal çizgisi; dar bölmede bölme başlığının seçicileri adsız (< 640 pt) ya da gizli (< 400 pt). Bölmedeki öteki sekme şeritte çerçevesiz, yarı yoğun zeminle. Makette yok. ![[2026-12-11-yan-yana-sekmeler-demo.png]] ![[2026-12-11-alt-alta-sekmeler-demo.png]]

- **2026-12-11 — Bağımsız asistan ([[ROADMAP#^f3-agt-03]]).** Asistan bölümünün başlığının altında iki 28 pt seçici (hesap: rozet + ad; model: kısa ad), girdinin üstünde "Bağlam: <sekme>" çipi (açıkken `surface-selected` zemin), kullanıcı mesajının altında "Okundu: <sekme>" ve konuşma içinde ortalanmış soluk notlar. Makette yok. ![[2026-12-11-bagimsiz-asistan-demo.png]]

- **2026-12-11 — Panel düğmeleri ([[ROADMAP#^f3-ui-11]]).** Başlık çubuğuna iki ghost ikon düğmesi eklendi: trafik ışıklarının yanında sidebar (`sidebar` ikonu), "Yeni ajan"ın sağında sağ panel (`inspector` ikonu). Açık paneli gösteren düğme `surface-selected` zemin ve `ink` rengindedir (makette yok; DS'nin ghost IconButton'ına "açık" durumu eklendi). ![[2026-12-11-panel-dugmeleri-demo.png]]

- **2026-12-09 — Tasarım sistemine uyum.** Bütün arayüz `Design/design-system/` değerlerine çekildi (![[2026-12-09-tasarim-sistemi-demo.png]]). Bilinçli kararlar: yalnızca koyu tema (açık tema Faz 3); asistan panelinin gönder düğmesi bal `IconButton primary` (DS'nin composer gönder istisnası); palette eşleşen harfler bal yerine `ink-strong` + alt çizgi; overlay başlık ve boş durum ikonlarındaki süs balı kaldırıldı; onay kartı düğmelerinde ⏎ / esc kısayol işareti yok (kart bu tuşları dinlemiyor); eski 26 / 28 / 38 pt düğme yükseklikleri 32 / 36'ya çekildi; terminal ANSI paleti Kovan'ın kendi paleti (DS tanımlamıyor); light / tinted uygulama ikonu varyantları macOS varlık kataloğunda desteklenmediği için kullanılmadı. Kayıtlı `account.peach` ve `account.lilac` renkleri `apricot` ve `sage` olarak çizilir. — [[2026-12-09-feat-app-design-system-alignment]]

## İlişkiler

- [[sdd]] — yazılım tasarım dokümanı
