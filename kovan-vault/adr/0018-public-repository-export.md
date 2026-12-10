---
title: "ADR-0018 — Genel depo, çalışma deposunun filtrelenmiş dışa aktarımıdır"
type: adr
project: workspace
domains: [security]
status: accepted
updated: 2026-12-10
description: "GitHub'daki genel depo, yerel çalışma deposundan belirlenimli bir filtreyle üretilir: her commit lead'in kimliği ve DCO Signed-off-by satırıyla çıkar, katkı satırları silinir, özel çalışma dosyaları ve çalışma günlükleri yayımlanmaz, yalnızca bunlara dokunan commit'ler atlanır. Push öncesi geçmiş denetimi zorunludur."
aliases: [Genel depo dışa aktarımı, Public export]
tags: [type/adr, project/workspace, domain/security]
related: ["[[ROADMAP#^f2-ops-02]]", "[[ROADMAP#^f2-ops-05]]", "[[0017-apache-license-dco]]", "[[public-export]]", "[[workspace-map#Signing & Distribution]]", "[[methodology#Git Conventions]]", "[[HOME]]"]
---
# ADR-0018 — Genel depo, çalışma deposunun filtrelenmiş dışa aktarımıdır

**Durum:** kabul edildi · **Karar veren:** lead (2026-12-10) · **Paket:** [[ROADMAP#^f2-ops-02]]

## Bağlam
Depo açılmadan önce bütün geçmiş denetlendi ([[ROADMAP#^f2-ops-02]]). Gizli bilgi ve kişisel veri içeren dosya bulunmadı; anahtar biçimli değerler testlerdeki uydurma değerler. İki konu ise lead kararı istedi:
- **Commit kimliği:** geçmişteki her commit'in yazar ve commit eden e-postası yayımlanmaması gereken bir adres.
- **Özel dosyalar:** depoda lead'in yerel geliştirme düzenine ait özel çalışma dosyaları ve kasadaki çalışma günlükleri (worklog) var. Lead bunları yayımlamamaya karar verdi. Commit mesajlarındaki katkı satırları da yayımlanmayacak.

Yerel geçmişi yerinde yeniden yazmak bu dosyaların sürüm geçmişini siler ve yerel iş akışını bozar. Ayrıca bir kez yapılır; sonraki commit'leri korumaz.

## Karar
- **Yerel depo olduğu gibi kalır.** Genel depo ondan üretilen bir dışa aktarımdır. Araç `scripts/export-public.py`: `git fast-export` → filtre → `git fast-import`, çıktısı `build/public.git`. Push etmez.
- **Her commit'te kimlik:** yazar ve commit eden "Ulaşcan Ertürk <ulascanerturk@gmail.com>" (lead'in kararı, herkese açık). Tarihler korunur.
- **Her commit'te mesaj:**
  - katkı ve "üreten araç" satırları silinir;
  - sona DCO `Signed-off-by` satırı eklenir; var olan trailer bloğuna ("Refs: …") katılır ([[0017-apache-license-dco]]);
  - Kovan'ın desteklediği ürünlerin adları (ör. desteklenen ajan CLI'ları) kalır.
- **Yayımlanmayan yollar:**
  - özel çalışma dosyaları;
  - `kovan-vault/worklog/`;
  - yerel bir geçici dizini gösteren bir ekran görüntüsü;
  - dışa aktarım ayar dosyasının kendisi.

  Liste ve mesaj kuralları, yerelde sürümlenen ama dışa aktarılmayan `scripts/public-export.private.json` içinde tutulur. Yalnızca bu yollara dokunan commit'ler genel geçmişte yer almaz.
- **Belirlenimlilik:** aynı yerel geçmiş her zaman aynı genel commit'leri üretir. Sonraki yayınlar yalnızca commit ekler ve ileri sarmalı push edilir. Yayımlanmış bir commit'i değiştiren bir yerel geçmiş yeniden yazımı, genel geçmişi de değiştirir. Bu yüzden `main` yeniden yazılmaz.
- **Push öncesi denetim zorunludur.** `scripts/audit-history.py --public`, dışa aktarılan geçmişte şunları arar: anahtar ve jeton desenleri, kişisel e-posta ve ev dizini yolları, yayımlanmayan yollar, farklı kimlikler, eksik imza, yasak mesaj metni. Çıktı maskelidir; bulgu varsa push yapılmaz. Adımlar: [[public-export]].
- **Genel ağaç kendi başına çalışır:**
  - Kasa yardımcısı `scripts/vault.py`'dedir.
  - Kalite kapısı, worklog'ların olmadığı kopyada onlara giden bağlantıları hata saymaz (`vault.py check --ignore-missing`).
  - `scripts/test-public-export.sh` iki aracı tohumlanmış bir depoyla sınar ve kapının parçasıdır.
- **Yeni anahtar dosyaları** (imza, notarization, Sparkle) `.gitignore` ile depodan uzak tutulur.

## Genel geçmişin başlangıcı (2026-12-10)
Lead kararı ([[ROADMAP#^f2-ops-05]]): genel geçmiş tek bir başlangıç commit'iyle başlar.
- **Başlangıç commit'i:** ayarlardaki `publicStart` commit'ine kadarki bütün yerel geçmiş, o anın filtrelenmiş ağacını taşıyan tek bir kök commit olur. Mesajı "Initial public release of Kovan"; kimlik ve imza lead'in; tarih o commit'in tarihi. Sonraki commit'ler tek tek eklenir.
- **İlk yayından önce:** `publicStart` boştur ve bütün dal tek commit olur; betik kaydedilecek kaynak commit'i yazar. İlk push'tan sonra bu commit `publicStart` olarak kaydedilir, böylece sonraki dışa aktarımlar aynı genel commit'leri üretir. `publicStart` dalda değilse (geçmiş yeniden yazılmışsa) dışa aktarım durur.
- **Gerekçe:** notların eski sürümleri ve erken geliştirme geçmişi yayımlanmaz. Yerel geliştirme düzenini anan içerik ayrıca özel bir nota taşındı; genel notlar nötr dildedir.
- **Dışlama kuralları** artık joker (`*`) de kabul eder; tasarım aracının ürettiği `Design/*/vendor/open-from-disk.js` bu yolla dışarıda kalır.

## Sonuçlar
- Genel depo lead'in kimliği ve imzasıyla çıkar. Yerel geçmiş eski kimliği ve satırları korur; bu yalnızca yereldedir.
- Kasanın genel kopyasında çalışma günlüklerine giden bağlantılar çözülmez; Obsidian'da boş bağlantı olarak görünür. Bulgular ve kararlar ADR'lerde, haritalarda ve yol haritasında durur.
- Genel kasadaki bazı notlar yerel geliştirme düzenini adıyla anar; bu notların düzenlenmesi depo açılırken ele alınır ([[ROADMAP#^f2-ops-05]]).
- Dışa aktarım, ayar dosyası olmadan çalışmaz; ayar dosyası yerel depoyla birlikte yedeklenmelidir.

## İlişkiler
- [[public-export]] · [[0017-apache-license-dco]] · [[ROADMAP#^f2-ops-02]] · [[ROADMAP#^f2-ops-05]]
- [[workspace-map#Signing & Distribution]] · [[methodology#Git Conventions]]
