---
title: Genel depo dışa aktarımı ve geçmiş denetimi
type: runbook
project: workspace
domains: [security]
status: active
updated: 2026-12-10
description: Genel depoyu çalışma deposundan üretme, push öncesi geçmiş denetimi ve kontrol listesi — scripts/export-public.py, scripts/audit-history.py, scripts/test-public-export.sh (ADR-0018).
aliases: [Public export, Geçmiş denetimi]
tags: [type/runbook, project/workspace]
related: ["[[0018-public-repository-export]]", "[[0017-apache-license-dco]]", "[[ROADMAP#^f2-ops-02]]", "[[ROADMAP#^f2-ops-05]]", "[[workspace-map#Signing & Distribution]]", "[[HOME]]"]
---
# Genel depo dışa aktarımı ve geçmiş denetimi

Karar: [[0018-public-repository-export]]. Genel depo hiçbir zaman çalışma deposundan doğrudan push edilmez; her zaman `build/public.git` dışa aktarımından gider.

## Ön koşullar
- `scripts/public-export.private.json` yerel depoda var. Dışa aktarılmaz; yedeklenmesi gerekir.
- Yayımlanacak her şey `main`'e birleştirilmiş ve kalite kapısı geçmiş (`scripts/gate.sh`).

## Adımlar
1. Araçların kendi testi (kapının da parçası):
   ```bash
   bash scripts/test-public-export.sh
   ```
2. Çalışma deposunun denetimi; yalnızca bilgi verir, kimlikler maskeli yazılır:
   ```bash
   python3 scripts/audit-history.py
   ```
3. Dışa aktarım:
   ```bash
   python3 scripts/export-public.py            # → build/public.git
   ```
   Çıktı aktarılan, atlanan ve dışarıda bırakılan değişiklik sayısını ve genel `main`'in hash'ini verir.
4. Dışa aktarımın denetimi. **Bulgu varsa push yok:**
   ```bash
   python3 scripts/audit-history.py --repo build/public.git --public scripts/public-export.private.json
   ```
5. Genel ağacı bir kez kendi başına sına:
   ```bash
   git clone build/public.git /tmp/kovan-public && cd /tmp/kovan-public && scripts/gate.sh
   ```
6. **İlk yayında:** `publicStart` boşsa dışa aktarım bütün geçmişi tek bir "Initial public release" commit'ine indirir ve kaynak commit'i yazar. Push başarılı olunca o commit'i `scripts/public-export.private.json` → `publicStart`'a yaz ve commit'le. Bundan sonraki dışa aktarımlar aynı başlangıç commit'ini üretir ve yalnızca yeni commit ekler.
7. Push yalnızca lead onayıyla ve dışa aktarımdan (genel depo açıldıktan sonra, [[ROADMAP#^f2-ops-05]]):
   ```bash
   git --git-dir build/public.git push <genel-uzak-depo> main
   ```
   Push ileri sarmalı olmalıdır. Reddedilirse yerel geçmiş yayımlanmış bir commit'i değiştirmiştir; zorla push yapılmaz, nedeni bulunur.

## Bulgular nasıl okunur
- `secret …` — anahtar ya da jeton deseni. Gerçekse anahtar iptal edilir ve geçmişten çıkarılır. Testlerdeki uydurma bir değerse dosya `scripts/audit-history.allow`'a `secret-path` ile eklenir.
- `personal email` / `personal home path` — gerçek bir adres ya da kullanıcı adı. Uydurmaysa alan adı ya da ad izin listesine eklenir; gerçekse içerik değiştirilir.
- `private path in history` — yayımlanmayan bir yol dışa aktarıma sızmış; ayar dosyasının `exclude` listesi düzeltilir.
- `identity` / `signoff` / `message` — dışa aktarım kimliği, imzayı ya da mesaj kuralını uygulamamış.

Değerler hiçbir zaman açık yazılmaz; yalnızca dosya yolu ve maskeli bir önek görünür.

## Yeni bir dosyayı yayımlamamak
Yolu `scripts/public-export.private.json` içindeki `exclude` listesine ekle (dizinse sonu `/`), sonra adım 1–4'ü tekrarla. Daha önce yayımlanmış bir dosya bu yolla geri alınamaz: genel geçmiş değişir ve push reddedilir.
