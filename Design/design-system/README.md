Kovan, Apple Silicon Mac'ler için çok hesaplı, çok modelli bir ajan terminalidir. Adı arı kovanından gelir: her terminal bir petek gözü, her ajan o gözde çalışan bir işçi, kullanıcı ise kovanın bekçisidir. Sistem bu fikri iki yerde taşır: **bal rengi** (`honey`) ve **altıgen göz**. Geri kalan her şey sakin, koyu ve işlevseldir; dikkat çeken tek şey, kullanıcının o an bakması gereken şeydir.

## İlkeler

- **Önce terminal.** Arayüz çıktıyı çerçeveler, onunla yarışmaz. Krom (kenar çubuğu, başlık, inspector) `surface-chrome`, çıktı `surface-ground` üzerindedir; aralarında gölge değil, `line` çizgisi vardır.
- **Bal yalnızca iki şey içindir:** görünümün tek birincil eylemi ("Yeni ajan", "Evet, çalıştır") ve kullanıcıdan bir şey bekleyen ajan (onay bekliyor). Süs için bal kullanma.
- **Kim, ne, nasıl — her satırda.** Her oturum üç işaret taşır: hesap rozeti (kim), amaç ikonu (ne için), durum işareti (ne durumda). Üçü de yalnızca renge güvenmez: rozetin harfi, ikonun şekli, durumun biçimi anlamı taşır.
- **Koyu tema birincildir.** `dark` ilk temadır ve eksik bir değer oradan devralınır. `light` tam desteklenir; her metin çifti iki temada da 4.5:1'i geçer.

## İçerik ve dil

- Arayüz dili Türkçedir; İngilizce yerelleştirme aynı kurallarla yazılır.
- Cümle düzeni: "Yeni sekme grubu", "Hesaba göre süz". Başlık Düzeni (Her Kelime Büyük) kullanma.
- Düğmeler fiille başlar ve kısa tutulur: "Yeni ajan", "Evet, çalıştır", "Hayır, başka yol dene", "Hesapla yeniden başlat".
- Kullanıcıya "sen" diye hitap et, samimi ama kısa: "Gözden geçirmek ister misin?" Ünlem ve emoji yok.
- Yüzde işareti sayıdan önce gelir: "%34", "%85'e ulaşınca". Kesme işaretiyle ekler: "PR #482'yi", "staging'e".
- Sabit kelimeler (değiştirme, eş anlamlısını kullanma):

| Kavram | Kelime | Kullanma |
|---|---|---|
| Bir PTY + içindeki süreç | **terminal** / **oturum** | konsol, pencere |
| Kenar çubuğundaki klasör | **sekme grubu** | proje, klasör |
| Kimlik + yapılandırma dizini | **hesap** | profil (yalnızca ayarlar ekranında teknik ad olarak) |
| Yapay zekâ CLI'ı | **ajan** | bot, asistan |
| Oturumun ne için kullanıldığı | **amaç** | tür, kategori |
| Durumlar | **Çalışıyor, Onay bekliyor, Girdi bekliyor, Tamamlandı, Hata, Boşta** | Bekliyor, Bitti, Hazır |
| Amaçlar | **Kod, İnceleme, Test, Debug, Doküman, Deploy, Refactor, Araştırma, Kabuk** | |

- Sayılar ve ölçümler yalnızca ajan CLI'ı bildirdiyse gösterilir; yoksa "Veri yok" yaz. Uydurma değer, tahmini limit gösterme.
- Model adlarını sağlayıcının yazdığı gibi yaz ("Claude Opus 5.5", "GPT-5", "Gemini 2.5 Pro"); dar yerlerde sağlayıcı adını düşürüp kısa adı kullan ("Opus 5.5").

## Renk

- **Yüzeyler.** `surface-ground` terminal ve ana zemin; `surface-chrome` başlık, kenar çubuğu, sekme şeridi, inspector ve durum çubuğu; `surface-raised` giriş alanları ve seçici düğmeler; `surface-overlay` komut paleti; `surface-tile` ikon karoları ve kbd; `surface-hover` üzerine gelme; `surface-selected` seçili satır.
- **Çizgiler.** Bölgeler arası `line`, bölge içi `line-subtle`, düğme kenarı `line-strong`, seçili öğe kenarı `line-selected`. Metin girişi kenarı her zaman `line-control` (iki temada da 3:1).
- **Metin.** Başlıklar `ink-strong`, gövde `ink`, ikincil bilgi `ink-secondary`, etiket/sayı/kısayol `ink-muted`. `ink-disabled` yalnızca süs glifleri içindir, okunacak metin için değil.
- **Bal.** `honey` dolgu üzerinde metin her zaman `on-honey`; açık temada dolgunun kenarı `honey-edge`. Bal rengi metin veya ikon gerekiyorsa `honey-ink` kullan (açık temada koyulaşır). Arka plan tonu `honey-soft`, onay kartı `honey-wash` + `honey-line`.
- **Durum.** `status-running` (yeşil, çember, nabız), `status-waiting` (bal, altıgen), `status-done` (mavi, halka), `status-failed` (mercan, baklava), `status-idle` (gri, küçük nokta). Hap zemini aynı adın `-soft` sürümüdür. Durum rengini başka anlam için kullanma.
- **Amaç.** `purpose-*` yalnızca amaç ikonunun çizgisidir; metin ya da dolgu olmaz.
- **Hesap.** `account-*` (8 renk) yalnızca hesap rozetinin dolgusu, ajan ● işareti ve o hesabın ölçer çubuğudur. Rozet harfi her zaman `on-account`. İki hesap aynı harfi alamaz.
- **Diff.** Eklenen satır `diff-add-ink` / `diff-add-bg`, silinen `diff-del-ink` / `diff-del-bg`. Durum renklerini diff için kullanma.

## Tipografi

- İki aile: arayüz için **Inter** (`--font-sans`), terminal, kod, yol, sayı ve kısayollar için **JetBrains Mono** (`--font-mono`). İkisi de değişken yazı tipi olarak `fonts/` altındadır; Türkçe karakterler (ğ, ş, ı, İ) `latin-ext` dosyasındadır, ikisini de yükle.
- Yerel macOS uygulamasında arayüz metni sistem yazı tipine (SF Pro) düşebilir; ölçüler ve ağırlıklar aynı kalır. Terminal her zaman JetBrains Mono'dur.
- Stiller: `title` (bölme başlığı), `heading` (grup ve kart başlığı), `body` / `body-strong` (varsayılan / satır başlığı), `small` (çip, sekme, seçici), `caption` (yardım metni, durum çubuğu), `overline` (bölüm etiketi, büyük harfe çevrilir, `ink-muted`).
- Terminal stilleri: `terminal` (13/22), `terminal-strong` (araç adları), `mono-small` (yol, dal, token sayısı), `kbd`.
- Görünüm başlıkları ve marka için `display` / `display-xl` (JetBrains Mono, sıkı aralık). Arayüzün içinde display kullanma.
- `lang="tr"` ayarla: `text-transform: uppercase` ancak böyle "İ" üretir ("BAĞLAM PENCERESİ").

## Boşluk, ölçü ve yerleşim

- 4px tabanlı ölçek: `space-1` 4 · `space-2` 8 · `space-3` 12 · `space-4` 16 · `space-5` 20 · `space-6` 24 · `space-8` 32 · `space-12` 48.
- Pencere bölgeleri: başlık çubuğu `size-titlebar` (48), sekme şeridi `size-tabstrip` (40), bölme başlığı 64, durum çubuğu `size-statusbar` (28), kenar çubuğu `size-sidebar` (288; 220–420 arası ayarlanır), inspector `size-inspector` (300).
- Kontrol yükseklikleri: çip ve küçük ikon düğme `size-control-sm` (28), düğme / arama / sekme `size-control` (32), bölme başlığındaki seçiciler `size-control-lg` (36), composer ve palet arama satırı `size-field` (44).
- Oturum satırı: 30px amaç karosu (`size-tile`), 14px hesap rozeti (`size-badge`), 12px durum işareti.
- Kardeş öğeleri `gap` ile diz; kenar boşluğuyla değil.

## Köşeler, kenarlar, derinlik

- `radius-xs` 4 (14px rozet, kbd), `radius-sm` 6 (küçük ikon düğme), `radius-md` 8 (düğme, giriş, satır, karo, sekmenin üst köşeleri), `radius-lg` 10 (composer, onay kartı), `radius-xl` 14 (komut paleti, pencere), `radius-pill` (çip, durum hapı).
- Derinlik çizgiyle kurulur. Gölge yalnızca yüzen katmanlarda: `shadow-overlay` komut paleti ve açılır menüler için; arkasında `scrim`.
- Sol kenarı renkli kart, degrade arka plan, cam efekti kullanma.

## Hareket

- Çalışan ajan: durum işareti 1.6 sn'lik nabız (opaklık 1 → .3). `prefers-reduced-motion` açıkken durur.
- Amaç değişince ikon 180 ms'de çapraz geçer; kenar çubuğu, sekme ve başlık aynı anda.
- Grup açma oku 150 ms döner. Başka animasyon yok; sıçrayan, kayan, büyüyen öğe yok.

## Odak ve erişilebilirlik

- Klavye odağı: 2px düz `focus-ring`, 2px boşlukla (`outline-offset: 2px`). Koyu temada bal, açık temada koyu bal; her yüzeyde en az 3:1.
- Her kontrol gerçek `<button>`, `<input>` + `<label>` veya `role` taşıyan öğedir. Yalnızca ikonlu düğmenin `aria-label`'ı vardır (`IconButton` bunu zorunlu tutar).
- Durumlar renkten bağımsız okunur: şekil (çember, altıgen, halka, baklava, nokta) + ekran okuyucu etiketi. Hesaplar harfle, amaçlar ikon şekliyle ayrılır.
- Metin çiftleri iki temada da 4.5:1 (24px üstü 3:1); ikonlar ve kontrol kenarları 3:1.

## İkonlar

- Kendi 24px ızgaralı çizgi seti: 1.75 çizgi kalınlığı, yuvarlak uç ve birleşim, dolgu yok. 12px oklar 2.4 kalınlıkla çizilir.
- Arayüz ikonları `Assets › UI Icons` (29 adet), amaç ikonları `Assets › Purpose Icons` (9 adet), durum glifleri `Assets › Status`. Aynı çizimler bileşen paketinde `Kovan.Icon` olarak `currentColor` ile gelir.
- Yerel uygulamada SVG'leri **şablon görüntü** olarak ekle ve rengi token'la ver: krom ikonları `ink-secondary`, amaç ikonları `purpose-*`, bal üstünde `on-honey`.
- Emoji kullanma. Terminal çıktısındaki işaretler (❯ ● ⎿ + − $) karakterdir, ikon değil; `TerminalLine` bunları doğru renklerle çizer.
- SF Symbols eşlemesi yalnızca yedektir: Kod `chevron.left.forwardslash.chevron.right`, İnceleme `eye`, Test `flask`, Debug `ladybug`, Doküman `book.closed`, Deploy `square.and.arrow.up`, Refactor `arrow.left.arrow.right`, Araştırma `magnifyingglass`, Kabuk `terminal`.

## Logo

- **İşaret:** yuvarlatılmış, sivri tepeli bal altıgeni ve içinde `on-honey` renkli `>_` istemi (`kovan-mark.svg`). Altıgen kovanın gözü, istem terminaldir.
- **Yazı işareti:** küçük harfli, tek kalınlıkta geometrik "kovan" (`kovan-wordmark-on-dark.svg` / `-on-light.svg`). Metin olarak yazma; dosyayı kullan.
- **Yatay kilit:** işaret + yazı işareti (`kovan-lockup-on-dark.svg` / `-on-light.svg`). Ürün adı ilk kez geçtiğinde ve web'de bunu kullan.
- **Tek renk:** `kovan-mark-mono-dark.svg` (mürekkep #0E0F12, açık zeminde), `kovan-mark-mono-light.svg` (mürekkep #F3F1EC, koyu zeminde). Bal kullanılamayan yerler için.
- Boşluk: işaretin çevresinde en az genişliğinin ¼'ü kadar boş alan. En küçük boyut 16px (işaret), 80px (kilit).
- Döndürme, eğme, gölge, degrade, altıgeni başka şekle çevirme, istemi kaldırma — yapma. Bal dolguyu başka renge boyama.

## Uygulama ikonu

- macOS ızgarası: 1024 tuval, 824×824 gövde (100px kenar), 185px köşe yarıçapı. Gövde grafit (`#1B1D22` → `#0E0F12`), ortada bal işaret, çevresinde petek gözleri; üç gözde hesap renklerinde küçük altıgenler "birden çok hesap, birden çok ajan" der. Kenara taşan gözler gövdeyle kırpılır.
- Varyantlar: `kovan-app-icon.svg` (varsayılan, koyu), `-light.svg` (açık), `-tinted.svg` (gri tonlu, renklendirilmiş Dock modu). PNG dışa aktarımları 1024, 512, 256 ve 128 boyutlarında; 64, 32 ve 16 boyutları `kovan-app-icon-small.svg`'den (komşu gözler olmadan, yalnızca işaret) üretilir, çünkü küçük boyutta petek okunmaz.

## Bileşenler

React 18 bileşenleri `components/bundle.js` içinde `window.Kovan` olarak, stilleri `components/bundle.css` içindedir. Yerel (SwiftUI/AppKit) uygulama bunları birebir yeniden çizer; ölçüler, token'lar ve durumlar bu sayfadaki önizlemelerdir.

- **Eylemler:** `Button`, `IconButton`, `Kbd`
- **Kimlik:** `Icon`, `AccountBadge`, `StatusDot`, `StatusPill`, `PurposeIcon`
- **Gezinme:** `FilterChip`, `GroupHeader`, `SessionRow`, `Tab`, `PickerButton`, `SearchField`, `PaletteItem`, `SectionHeader`
- **Terminal:** `TerminalLine`, `ApprovalCard`, `Composer`
- **Inspector:** `Meter`, `PurposePicker`

Bir ekranı bunlarla kur: kenar çubuğu = `SectionHeader` + `FilterChip`'ler + `GroupHeader` altında `SessionRow`'lar; bölme = `Tab` şeridi + başlıkta `PurposeIcon`, `StatusPill`, iki `PickerButton` + `TerminalLine`'lar / `ApprovalCard` + `Composer`; inspector = `SectionHeader` + `Meter` + `PurposePicker`; ⌘K = `SearchField size="lg"` + `PaletteItem`'lar.
