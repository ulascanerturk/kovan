---
title: Pencere ve sekme grupları
type: domain
project: shared
domains: [window-layout]
status: active
updated: 2026-12-11
description: Çalışma alanı, sekme grupları ağacı (sidebar), sekme şeridi, bölmeler, inspector, durum çubuğu, composer ve düzenin geri yüklenmesi.
aliases: [Sidebar, Sekme grubu, Çalışma alanı, Bölme, Inspector]
tags: [type/domain, domain/window-layout]
related: ["[[sdd#15. Kullanıcı arayüzü mimarisi]]", "[[schema]]", "[[HOME]]"]
---
# Pencere ve sekme grupları

Kovan'ın ayırt edici arayüzü: terminaller solda klasör mantığında dikey bir ağaçta (sekme grupları) durur, aktif grubun oturumları üstte sekme şeridinde görünür. Çok projeli geliştirici aynı anda 3–4 depoda 2–3 ajanı bu ağaçtan yönetir; her satırda oturumun amacı, hesabı, modeli ve durumu her zaman görünürdür.

## Tasarım
- Kaynak: [[sdd#15. Kullanıcı arayüzü mimarisi]] — bölgeler [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]], sidebar [[sdd#15.2 Sidebar uygulaması]], bölmeler [[sdd#15.4 Bölme (split) modeli]], composer [[sdd#15.6 Hızlı giriş (composer)]]
- Gereksinimler: FR-02, FR-03, FR-04, FR-05, FR-12, FR-14, FR-15, FR-18, FR-19, FR-23 — [[sdd#4.1 Fonksiyonel gereksinimler]]
- Görsel kaynak: [[ui-design]] (ana pencere maketi)
- İlgili alanlar: [[domain-session-state]] · [[domain-purpose]] · [[domain-accounts]] · [[domain-palette]] · [[domain-approval]] · [[domain-terminal-core]] · [[domain-settings]]

## Veri modeli
| Table | Durum |
|---|---|
| `workspace` | planned |
| `tab_group` | planned |
| `pane_layout` | planned |

Oturum satırları `session` tablosundan gelir ([[domain-session-state]]). Ayrıntı: [[schema]].

## İş kuralları
- Sekme grubu oturumları klasör gibi gruplar; genelde bir proje/depodur. Oluşturulur, yeniden adlandırılır, sürükle-bırakla sıralanır, daraltılır, renk/ikon alır, silinir (FR-02).
- Sidebar satırı: amaç ikonu, başlık, hesap rozeti, model kısa adı, durum noktası, `⌘n` kısayolu (FR-03).
- Daraltılmış grup başlığı içerideki "çalışıyor" ve "onay bekliyor" göstergelerini ve görünen oturum sayısını göstermeye devam eder (US-02).
- Sekme şeridi aktif grubun oturumlarını gösterir; bir sekme tek bir oturum ya da bir bölme ağacıdır (v1: bölmeler tek sekme içinde).
- Sidebar hesaba göre süzülebilir (çipler); süzgeç `WorkspaceStore.accountFilter` üzerindedir (FR-12).
- Düz kabuk sekmeleri ajan sekmeleriyle aynı ağaçta yönetilir (US-09).
- Composer ajanın kendi giriş alanının yerine geçmez; metni bracketed paste ile gönderir ve ön planda tam ekran bir uygulama varken devre dışıdır.
- Geri yükleme: gruplar, sekmeler, dizinler ve komut geri gelir; destekleyen ajanlarda `resume` ile devam edilir (FR-19). Kabuklar görünür olunca başlatılır; ajan sekmeleri "geri yüklemek için tıkla" yer tutucusuyla açılır.
- Sağ panel (inspector) iki sekmedir: "Oturum" (oturum, bağlam penceresi, yan asistan) ve "Gezgin". Gezgin terminalin çalışma dizinini açılıp kapanan bir ağaç olarak gösterir. Ön planda `ssh` varken uzak dizini gösterir; bunun için oturum ve makine başına kullanıcı onayı gerekir ve listeleme yalnızca salt okunurdur. Seçili sekme saklanır — [[0016-remote-explorer-over-ssh]], [[ROADMAP#^f3-ui-06]].
- v1'de arka plan servisi yoktur: uygulama kapanırken oturumlar sonlandırılır ve kullanıcı uyarılır — [[sdd#5.2 Süreç modeli]].

## Planlanan kapsam
| Katman | Ne yapılacak | Kaynak |
|---|---|---|
| App | Pencere iskeleti (`NSSplitViewController`), `NSOutlineView` tabanlı sidebar, sekme şeridi, bölme başlığı, bölmeler, inspector, durum çubuğu, composer; `WorkspaceStore` | [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]], [[sdd#20.3 Store'lar (özet API)]] |
| Core | `TabGroup`, `PaneNode`; `workspace` / `tab_group` / `pane_layout` depoları; 250 ms debounce ile düzen kalıcılığı | [[sdd#7.2 Swift tipleri]], [[sdd#8.2 Veritabanı şeması (v1)]] |
| Terminal | Yeni sekmeyi aynı dizinde açmak için OSC 7 dizin sinyali | [[sdd#9.4 Shell entegrasyonu]] |
| Integration | Geri yüklemede `launchSpec(resume:)` ile ajan oturumuna devam | [[sdd#10.1 Adaptör sözleşmesi]] |

## Uygulama durumu
| Katman | Durum | Bağlantılar |
|---|---|---|
| Şema | 0/3 | [[schema]] |
| App | kısmen — pencere, bölgeler, store'lar; Gezgin'den açılan düzenleyici sekmeleri (Monaco, bellekte) | [[app-map#Window Regions]] · [[app-map#Stores & Services]] · `Editor/`, `Views/EditorPaneView.swift` |
| Core | yok | [[core-map]] |
| Terminal | Gezgin okuyucuları ve düzenleyicinin dosya deposu (`LocalTextFileStore`) | [[terminal-map#Explorer Readers]] |
| Integration | yok | [[integration-map]] |

## Açık sorular
- [ ] [REVIEW NEEDED] Q6 — composer varsayılan açık mı kapalı mı (kullanıcı testi): [[ROADMAP#^f0-urun-01]].
- [ ] [REVIEW NEEDED] ER diyagramı `PANE_LAYOUT`'u oturuma bağlarken tablo çalışma alanına bağlı; bölme ağacının sekme başına mı çalışma alanı başına mı tutulacağı netleşmeli — [[schema#Known Issues / Gotchas]].
- [ ] [REVIEW NEEDED] Çalışma alanı tekil mi (v1'de tek pencere) yoksa birden çok çalışma alanı mı destekleniyor, tasarımda açık değil.

## Son değişiklikler
- 2026-12-11 [[2026-12-11-fix-agent-adapters-asistan-modeller-yanit-girdi]] — asistan girdisi 10 satıra kadar büyüyor ve imleci görünür tutuyor; bekleme satırında süre ve CLI'nin o anki adımı
- 2026-12-11 [[2026-12-11-feat-window-layout-yan-yana-sekmeler]] — gruptaki iki sekme (terminal + terminal ya da terminal + düzenleyici) yan yana ya da alt alta; ⌘D / ⌘⇧D, başlık çubuğu düğmesi, sekme menüsü; ayırıcı sürüklenir
- 2026-12-11 [[2026-12-11-feat-agent-adapters-bagimsiz-asistan]] — sağ paneldeki asistan oturum olmadan da çalışıyor; hesap / model seçicileri ve "Bağlam" çipi
- 2026-12-11 [[2026-12-11-feat-window-layout-panel-gizle-goster]] — sol ve sağ panel başlık çubuğundaki düğmelerle, ⌘0 / ⌥⌘I ve menüden gizlenip gösteriliyor; görünürlük yeniden açılışta geri geliyor
- 2026-12-10 [[2026-12-10-feat-palette-acik-dosyalar]] — ⌘K ile açık dosyaya geçiş (başka gruptaki dosya şeridi o gruba geçirir); editör öndeyken sidebar'da seçili terminale tıklamak terminali geri getiriyor
- 2026-12-10 [[2026-12-10-feat-window-layout-markdown-onizleme]] — Markdown dosyalarında Düzenle / Bölünmüş / Önizleme ve ⇧⌘V; önizleme yazarken güncelleniyor ve editörün kaydırmasını izliyor
- 2026-12-10 [[2026-12-10-feat-window-layout-gezginden-dosya-editoru]] — Gezgin'de tıklanan dosya sekme grubunda düzenleyici sekmesi olarak açılıyor (Monaco, VS Code tarzı; ⌘S ile kaydetme, çakışma denetimi)
- 2026-12-10 [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]] — gezgin `su` / `sudo -i` sonrası uzak kullanıcıyı izliyor (onayla root olarak listeleme); ağaçta klavye ile gezinme
- 2026-12-10 [[2026-12-10-feat-window-layout-sag-panel-sekmeleri-gezgin]] — sağ panel iki sekme: "Oturum" ve "Gezgin" (VS Code Explorer gibi ağaç; ssh'ta onayla uzak dizin)
- 2026-12-09 [[2026-12-09-fix-terminal-option-key-scrollbar]] — terminal yüzeyinin sağında standart kaydırma çubuğu
