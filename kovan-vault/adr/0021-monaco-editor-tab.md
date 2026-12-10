---
title: "ADR-0021 — Dosya düzenleyici sekmesi: WKWebView içinde gömülü Monaco"
type: adr
project: app
domains: [window-layout, security]
status: accepted
updated: 2026-12-10
description: "Gezgin'den açılan dosyalar, sekme grubunda terminal yerine bir düzenleyici sekmesinde açılır. Editör, pakete gömülü Monaco 0.58.0'dır (VS Code'un editörü, MIT). Pencere başına tek bir WKWebView kullanılır, her dosya bir Monaco modelidir. Dosyalar yalnızca kovan-editor:// şemasından paket içinden yüklenir; sıkı CSP uygulanır, veri deposu kalıcı değildir, ağ kullanılmaz. Kaydetme güvenli yapılır (safe-save) ve çakışma denetlenir. Açık editörler yalnızca bellekte tutulur."
aliases: [Monaco kararı, Düzenleyici kararı, Editör sekmesi kararı]
tags: [type/adr, project/app, domain/window-layout, domain/security]
related: ["[[ROADMAP#^f3-ui-08]]", "[[sdd#15.9 Dosya düzenleyici sekmesi]]", "[[0016-remote-explorer-over-ssh]]", "[[0009-stores-in-kovanui]]", "[[0017-apache-license-dco]]", "[[domain-window-layout]]", "[[domain-security]]", "[[HOME]]"]
---
# ADR-0021 — Dosya düzenleyici sekmesi: WKWebView içinde gömülü Monaco

**Durum:** kabul edildi (lead, 2026-12-10) · **Paket:** [[ROADMAP#^f3-ui-08]] · **Tasarım:** [[sdd#15.9 Dosya düzenleyici sekmesi]]

## Bağlam
Lead, Gezgin'de tıklanan bir dosyanın etkin sekme grubunda terminal değil düzenleyici olarak açılmasını istedi. Düzenleyici uzantıya göre renklendirme yapmalı ve VS Code'un standart metin düzenleme özelliklerini sunmalı: çoklu imleç, katlama, minimap, bul / değiştir, parantez eşleme, otomatik girinti. [[0016-remote-explorer-over-ssh]] yerel dosyaları yalnızca varsayılan uygulamayla açıyordu. Yeni bir üçüncü taraf bağımlılık ADR gerektirir ([[0017-apache-license-dco]]).

Değerlendirilen seçenekler:
- **`NSTextView` ve kendi renklendiricimiz:** bağımlılık yok, tamamen yerel. Ama çoklu imleç, katlama, minimap ve dil başına doğru renklendirme yeniden yazılmak zorunda kalır; istenen özellik setinin büyük kısmı eksik kalır.
- **CodeEditSourceEditor (Swift, tree-sitter):** yerel ve VS Code'a yakın. Ama birkaç paket ve büyük bir ikili tree-sitter çerçevesi ekler, API'si 0.x'tir ve katlama eksiktir.
- **Monaco, WKWebView içinde (seçildi):** VS Code'un kendi editörüdür; istenen özellikler ve yaklaşık 80 dilin renklendirmesi hazır gelir. Bedeli: paket büyür ve WebKit süreci ilk açılışta zaman alır.

## Karar
- **Bağımlılık:**
  - `monaco-editor` **0.58.0** (npm, MIT, Microsoft), küçültülmüş AMD derlemesi (`min/vs`).
  - Arayüz çevirileri (`nls/lang`) alınmaz; Monaco'nun kendi menüleri İngilizce kalır.
  - Dosyalar depoya gömülür: `Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco/`. Derleme ve CI ağa çıkmaz.
  - Yükseltme yalnızca `scripts/update-monaco.sh` ile yapılır: betik sürümü ve paketin SHA-512 bütünlüğünü sabitler.
  - `LICENSE` ve `ThirdPartyNotices.txt` paketle gelir; `Acknowledgements.txt` ve `NOTICE` Monaco'yu anar.
- **Sekme modeli:**
  - Editör bir oturum değildir: `SessionMeta`, SQLite şeması, durum makinesi ve sidebar ağacı değişmez.
  - Editörler KovanUI'daki `EditorStore`'da (`@MainActor @Observable`) grup başına sırayla durur. Sekme şeridi önce grubun terminallerini, sonra editörlerini gösterir.
  - Editör öndeyken grubun etkin terminali arka plandadır (`isVisible = false`, çizim durur). Dikkat işaretleri ve bildirimler bu yüzden doğru kalır.
  - Sağ panel o terminale bağlı kalır.
  - Açık editörler yalnızca bellekte tutulur; kalıcılık [[ROADMAP#^f3-ui-01]] ile gelecek.
- **Web görünümü:**
  - Pencere başına tek bir `WKWebView` vardır ve ilk editör açılınca kurulur. Her dosya bir Monaco modelidir; sekme değişince model ve görünüm durumu (imleç, kaydırma, katlama) değişir.
  - Geri alma geçmişi sekme kapanana kadar korunur.
- **Ağ yok, iz yok:**
  - Sayfa ve kaynaklar yalnızca `kovan-editor://` şemasından (`WKURLSchemeHandler`) KovanUI paketinin içinden sunulur. `..` içeren ya da paket dışına çıkan yollar reddedilir.
  - CSP:
    ```
    default-src 'none'; script-src kovan-editor:; style-src kovan-editor: 'unsafe-inline';
    font-src kovan-editor:; img-src kovan-editor: data:; worker-src kovan-editor: blob:;
    connect-src 'none'
    ```
  - Gezinme politikası başka her adresi reddeder; bağlantılar açılmaz.
  - `WKWebsiteDataStore.nonPersistent()` kullanıldığı için önbellek, çerez ve depolama diske yazılmaz.
  - Web denetçisi yalnızca geliştirme derlemesinde açıktır.
- **Köprü:**
  - Swift'ten JS'e `callAsyncJavaScript` kullanılır; metin argüman olarak gider, betiğe gömülmez.
  - JS'ten Swift'e tek bir `WKScriptMessageHandler` vardır: `ready`, `dirty`, `cursor`, `save`.
  - Dosya içeriği bellekte kalır; günlüğe ve veritabanına yazılmaz.
- **Kısayollar:**
  - Editör şu tuşları kendisi işler (`EditorKeyPolicy`): ⌘Z, ⇧⌘Z, ⌘S, ⌘F, ⌥⌘F, ⌘G / ⇧⌘G, ⌘E, ⌘D, ⌘L / ⇧⌘L, ⌘/, ⌘C / ⌘X / ⌘V / ⌘A, ⌥⌘[ / ⌥⌘] (katlama), ⌘ ve ⇧⌘ ile oklar, ⌘⌫.
  - Diğer ⌘ tuşları önce uygulama menüsüne gider: ⌘K, ⌘T, ⌘W, ⌘1…9, ⌘[ / ⌘], ⌥⌘I, ⌘0, ⇧⌘T, ⌥⌘↑ / ⌥⌘↓ ve diğerleri. Menüde karşılığı olmayan tuş yine sayfaya gider.
  - Bedeli: Monaco'nun ⌘K akorları çalışmaz; yorum satırı için ⌘/ kullanılır. ⌘[ / ⌘] Kovan'da sekmeler arasında geçer; editörde girinti için ⇥ / ⇧⇥ kullanılır. ⌥⌘↑ / ⌥⌘↓ grup değiştirir; çoklu imleç ⌥ tıklama, ⌘D ve ⇧⌘L ile eklenir.
- **Dosya okuma ve yazma** (`TextFileStoring` portu `KovanCore`'da, `LocalTextFileStore` `KovanTerminal`'da; [[0009-stores-in-kovanui]]):
  - Desteklenen kodlama: UTF-8 (BOM korunur).
  - İlk 8 KB'ta NUL baytı varsa ya da UTF-8 çözülemiyorsa dosya "metin değil" sayılır. 10 MB'tan büyük dosyalar açılmaz.
  - Yazma macOS'un güvenli kaydetme yoluyla yapılır: sembolik bağ hedefine çözülür, geçici dosyaya yazılır, `FileManager.replaceItemAt` ile değiştirilir. İzinler ve genişletilmiş öznitelikler korunur.
  - Açılıştan sonra dosyanın değişiklik tarihi ya da boyutu değiştiyse yazma `changedOnDisk` ile durur ve kullanıcıya "Üzerine yaz / Diskten yükle" sorulur.
  - Kaydedilmemiş değişikliği olmayan bir sekme öne gelirken dosya diskte değişmişse sessizce yeniden yüklenir.
- **Gezgin** ([[0016-remote-explorer-over-ssh]] "Eylemler" maddesini değiştirir):
  - Yerel dosyaya tek tıklama, çift tıklama ve ⏎ / boşluk dosyayı düzenleyicide açar.
  - Bağlam menüsünde "Düzenleyicide aç" ve "Varsayılan uygulamayla aç" bulunur.
  - Uzak dosyalar açılmaz ve düzenlenmez.

## Güncelleme (2026-12-10) — Markdown önizlemesi
Lead isteği ([[ROADMAP#^f3-ui-09]]).
- **Kütüphaneler:**
  - `markdown-it` 15.0.3 (MIT) ve `DOMPurify` 3.5.1 (Apache-2.0 / MPL-2.0, Apache-2.0 altında kullanılır). İkisinin de UMD derlemesi `EditorWeb/vendor/`'a gömülür.
  - İkisi de Monaco'nun AMD yükleyicisinden önce yüklenir; sonra yüklenirlerse kendilerini anonim AMD modülü olarak kaydeder ve global olmazlar.
  - Sürüm ve SHA-512 `scripts/update-monaco.sh`'ta sabittir.
- **Modlar:**
  - Markdown dosyasında (`.md`, `.markdown`, `.mdx`, `.mdown`, `.mkd`) Düzenle / Bölünmüş / Önizleme. ⇧⌘V düzenle ile önizleme arasında geçer.
  - Son seçilen mod sonraki Markdown dosyalarına geçer; yalnızca bellekte tutulur.
- **Görüntüleme:**
  - Önizleme 150 ms gecikmeyle güncellenir. Blok öğeleri `data-line` taşır; bölünmüş modda önizleme editörün üst satırını izler.
  - Kod blokları Monaco'nun kendi renklendiricisiyle (`monaco.editor.colorize`) boyanır.
- **Güvenlik:**
  - Markdown içindeki HTML'e izin verilir, ama DOMPurify ile temizlenir. Sayfanın CSP'si satır içi betik ve olay işleyicisi çalıştırmaz.
  - **Görseller:**
    - Göreli ve mutlak yerel yollar `kovan-editor://local/<yol>` biçimine çevrilir.
    - Şema işleyici yalnızca açık Markdown dosyalarının klasörleri altındaki `png`, `jpg`, `jpeg`, `gif`, `svg`, `webp` dosyalarını sunar.
    - Uzak görseller CSP'ye takılır ve yalnızca alternatif metni görünür. Kovan ağa çıkmaz.
  - **Bağlantılar:**
    - `#başlık` önizlemede kaydırır.
    - Göreli bir dosya bağlantısı dosyayı Kovan'ın düzenleyici sekmesinde açar.
    - `http(s)` ve `mailto` yalnızca kullanıcı tıklayınca varsayılan uygulamada (tarayıcıda) açılır; isteği Kovan değil o uygulama yapar (lead onayı, 2026-12-10).
    - Başka şemalar açılmaz.

## Sonuçlar
- Uygulama paketi yaklaşık 14 MB büyür (Monaco, `nls` hariç). Bunun yaklaşık 7 MB'ı TypeScript dil servisidir. JS / TS dosyalarında yalnızca sözdizimi denetimi açıktır; tek dosyada içe aktarmalar çözülemediği için anlamsal denetim kapalıdır.
- İlk editör açılışı WebKit içerik sürecini başlatır (yaklaşık 100–200 ms). Sonraki sekmeler yalnızca model değiştirir. Terminal sıcak yoluna dokunulmaz.
- WKWebView'in ⌘ tuşlarını önce sayfaya vermesi, IME ve web işçilerinin özel şemadan yüklenmesi gözetimsiz geliştirmede denenemez; [[manual-verification]] listesindedir.
- Monaco güncellemesi tek bir betikle ve bu ADR'de sürüm değiştirerek yapılır.
