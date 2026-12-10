---
title: "ADR-0015 — Yan asistan: composer yerine sağ panelde, CLI'nin başsız kipiyle"
type: adr
project: app
domains: [window-layout, agent-adapters]
status: accepted
updated: 2026-12-09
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
