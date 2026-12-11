---
title: "ADR-0015 — Yan asistan: composer yerine sağ panelde, CLI'nin başsız kipiyle"
type: adr
project: app
domains: [window-layout, agent-adapters]
status: accepted
updated: 2026-12-11
description: "Terminalin altındaki hızlı giriş alanı (composer) kaldırıldı; yerine sağ panelde, oturumun hesabı ve modeliyle ayrı bir sohbet yürüten yan asistan geldi. Asistan her mesajda hesabın CLI'sini başsız (print) kipte, salt okunur çalıştırır; Kovan yine model çağırmaz."
aliases: [Yan asistan kararı, Composer'ın kaldırılması]
tags: [type/adr, project/app, domain/window-layout, domain/agent-adapters]
related: ["[[sdd]]", "[[app-map]]", "[[integration-map]]", "[[ui-design]]", "[[0005-hook-first-agent-integration]]", "[[HOME]]"]
---
# ADR-0015 — Yan asistan: composer yerine sağ panelde, CLI'nin başsız kipiyle

## Bağlam
[[sdd#15.6 Hızlı giriş (composer)]] terminalin altına, yazılanı terminale yapıştıran bir giriş alanı koyuyordu. Lead'in kullanımı iki şey gösterdi (2026-12-09): alan gereksiz — komut zaten terminale yazılıyor — ve tıklandıktan sonra klavye terminale dönmüyordu. Lead'in isteği: bu mesajlaşma alanı sağ panele, "Bağlam penceresi"nin altına taşınsın; bir model bağlıyken etkin olsun ve oturum başlatarak **ayrı bir asistan** gibi çalışsın.

## Karar
- **Composer kaldırıldı** (görünüm, model, ⌥⌘C komutu, pencere tercihi). Terminale yazı terminalde yazılır.
- **Yan asistan** sağ panelin üçüncü bölümüdür. Etkin oturumun hesap profili ve modeliyle, terminaldeki ajandan **ayrı bir sohbet** yürütür: terminaldeki oturumu görmez, ona yazmaz, durumunu etkilemez.
- **Çalışma biçimi:** her mesaj, hesabın ajan CLI'sini terminalsiz bir kez çalıştırır. Claude Code için: `claude --print --output-format json --permission-mode plan [--model <id>] (--session-id <uuid> | --resume <id>)`; mesaj **standart girdiden** verilir, yanıt CLI'nin yazdığı tek JSON sonucundan okunur. İlk mesaj asistanın kendi CLI oturumunu açar, sonrakiler CLI'nin döndürdüğü kimlikle sürdürür. Kovan'ın kendisi model çağırmaz ve ağ isteği yapmaz; yaptığı, terminal sekmesinde yaptığının aynısıdır: CLI'yi başlatmak.
- **Salt okunur:** `--permission-mode plan`. Asistan, terminaldeki ajanla aynı dizinde çalışır ve eylemlerini onaylayacak kimse yoktur; dosya değiştirmez, komut çalıştırmaz.
- **Hook köprüsüne bağlı değil:** asistan koşusu `KOVAN_*` bağlantı değişkenleri olmadan başlar; kurulu hook'lar etkisiz kalır, böylece asistanın turları terminal sekmesinin durumu gibi görünmez.
- **Hesap:** ortam, ajan sekmesininkiyle aynı kurallarla hazırlanır (hesabın dizini, gizli değerler, hesabı değiştiren değişkenlerin kaldırılması — [[sdd#10.3 Claude Code adaptörü]]).
- **Kullanılabilirlik:** yalnızca hesap profiliyle açılmış ve CLI'si başsız kipi destekleyen ajan sekmelerinde. Düz kabukta, elle başlatılmış ajanda (hesabı bilinmiyor) ve başsız kipi tanımlanmamış CLI'lerde (bugün Codex) panel nedenini söyler.
- **Gizlilik:** konuşma yalnızca bellekte tutulur, veritabanına ya da loga yazılmaz; mesaj komut satırına konmaz.
- **Sözleşme:** `AgentAdapter`'a `hasAssistantMode`, `assistantPlan(profile:model:turn:)`, `assistantReply(from:)` eklendi (varsayılanları "yok"); arayüz `AssistantServicing` portunu görür, `App/AssistantRunner` uygular ([[0009-stores-in-kovanui]]).
- **Sağ panelin kalanı:** "Amaç ve sekme ikonu" ızgarası ile "Hesaplar" bölümü panelden çıkarıldı. İkon seçimi terminal ayarları penceresine taşındı (bölme başlığındaki dişli); hesap kullanımı durum çubuğunda kalır.
- **Odak:** terminale tıklamak klavyeyi her zaman terminale verir (asistan girdisinden dönüş).

## Sonuçlar
- Asistanın yanıtı akış halinde gelmez; tek sonuç beklenir (ileride `stream-json` ile iyileştirilebilir).
- Her mesaj CLI'yi yeniden başlatır (giriş kabuğu + CLI açılışı kadar gecikme).
- Asistan hesabın kullanım limitlerinden tüketir; terminaldeki ajanla aynı hesabı paylaşır.
- [[ROADMAP#^f0-urun-01]] (composer varsayılanı) konusuz kaldı.
- Kullanıcının kendi CLI ayarları asistan koşusunda da geçerlidir (aynı yapılandırma dizini).

## Doğrulanmayanlar
- Gerçek CLI ile: `--permission-mode plan` altında yanıtların üslubu, `--output-format json` çıktısının alanları (kurulu 2.1.340 sürümünün yardım metni bayrakları doğruluyor; çıktı biçimi belgeden), uzun yanıtlarda bekleme süresi.

## Güncelleme (2026-12-11) — bağımsız asistan
Lead isteği ([[ROADMAP#^f3-agt-03]]): asistan terminal oturumundan bağımsız, gerçek bir asistan servisi gibi çalışsın; sekme ve grup geçişi onu etkilemesin; etkin sekmeyi okuyabilsin.

- **Hesap ve model asistanındır.** Asistan, kayıtlı hesaplardan kullanıcının seçtiğiyle ve o sağlayıcının katalog modellerinden seçilenle (ya da CLI'nin varsayılanıyla) çalışır; seçim pencere tercihlerinde (`window.json`) saklanır. Etkin oturumun hesabı ve modeli artık kullanılmaz. Hesap seçilmemişse panel hesap seçmeyi önerir.
- **Tek konuşma.** Konuşma oturum başına değil penceredir: sekme, grup ya da oturum değişince sürer; yine yalnızca bellekte. Hesap değişince yeni bir CLI konuşması açılır (önceki mesajlar ekranda kalır, araya bir not düşer); model değişince aynı konuşma yeni modelle sürer. Konuşmanın çalışma dizini ilk mesajda sabitlenir (o anki sekmenin dizini, yoksa ev dizini): CLI'ler oturumlarını dizine göre sakladığından devam (`--resume`, `exec resume`) başka dizinde kopardı.
- **Bağlam: etkin sekmeyi okuma.** Girdinin üstündeki "Bağlam" anahtarı (varsayılan açık, tercihlerde saklanır) açıkken her mesaja öndeki sekmenin içeriği eklenir: terminalde etkin tamponun son 2000 satırı (kaydırma geçmişi dahil — ajan, düz kabuk, ssh ayrımı yok), düzenleyicide belgenin güncel metni (kaydedilmemiş değişiklikler dahil); en çok 100 000 karakter, fazlası baştan kesilir. Metin standart girdide mesajın önüne, sekmenin adı ve türüyle bir blok olarak konur. Göndermeden önce `LogMasker` ile anahtar ve jeton biçimleri maskelenir (güvenlik ağı; terminaldeki her gizli bilgiyi yakalamaz — panel bunu söyler). Bağlam ekranda gösterilmez, saklanmaz; mesajın altında yalnızca hangi sekmenin okunduğu yazar.
- **Codex:** `CodexAdapter` da asistan kipini destekler (`codex exec`, salt okunur sandbox, JSON Lines) — [[sdd#10.4 Codex CLI adaptörü]]. Claude Code yine `--permission-mode plan`.
- **Motor sözleşmesi:** `TerminalEngine.bufferText(lastLines:)` eklendi ([[sdd#6. Teknoloji seçimleri ve mimari kararlar (ADR)]]); düzenleyici yüzeyi `EditorDisplaying.text(of:)` ile güncel metni verir.

### Sonuçlar (ek)
- Terminal içeriği hesabın sağlayıcısına gider: kullanıcı bağlamı kapatabilir; maskeleme kusursuz değildir.
- Codex asistan kipinin olay biçimi gerçek CLI ile doğrulanmadı ([[manual-verification]]).

## Düzeltme (2026-12-11) — güncel modeller, hız, ilerleme
Lead'in ilk kullanımı ([[ROADMAP#^f3-agt-03]]): Codex'te modeller eskiydi (GPT-5 "desteklenmiyor"), Claude ve Codex yanıtları çok uzun sürüyor ve beklerken hiçbir şey görünmüyordu. Tanılama (lead izniyle, gerçek hesaplarla, bağlamsız kısa mesaj): iki CLI de 5 sn'de yanıt veriyor; Claude her çağrıda 81 araç ve kullanıcının 9 MCP sunucusuyla açılıyordu.

- **Claude Code:** `claude --print --output-format stream-json --verbose --tools Read,Glob,Grep --strict-mcp-config [--model …] (--session-id | --resume)`. `--permission-mode plan` kalktı: plan kipi modeli uzun bir araştırmaya ve sonunda onaylanamayan `ExitPlanMode`'a yönlendiriyordu. Salt okunurluk artık araç kümesinden gelir: yalnızca okuma ve arama araçları var, yazma ya da komut aracı yok; kullanıcının MCP sunucuları yüklenmez.
- **Codex:** komut aynı (`codex exec --json --sandbox read-only …`).
- **İlerleme:** iki CLI de olayları satır satır yazar; Kovan çıktıyı akarken okur ve bekleme satırında geçen süreyle CLI'nin o an ne yaptığını gösterir ("Düşünüyor", "Okuyor: dosya", "Arıyor: desen", "Komut: …", "Yanıtı yazıyor"). Olaylardan yalnızca aracın adı ve hedefi okunur; içerik saklanmaz.
- **Modeller:** adaptör CLI'nin kendi model listesini verebilir (`modelListPlan(profile:)`, `models(fromListing:)`). Codex: `codex debug models` — görünür (`visibility: list`) modeller, CLI'nin sırasıyla. Asistanın model menüsü hesap başına bu listeyi (bellekte) kullanır; alınamazsa katalog. Paketlenmiş katalogdaki OpenAI listesi de güncellendi.
- **Bağlam:** son 1000 satır, en çok 50 000 karakter (önceden 2000 / 100 000).
