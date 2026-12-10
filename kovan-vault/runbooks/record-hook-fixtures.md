---
title: Hook fikstürlerini gerçek CLI'dan kaydetme
type: runbook
project: integration
domains: [agent-adapters, approval]
status: active
updated: 2026-12-09
description: Claude Code ve Codex hook yüklerini gerçek CLI'dan kaydedip arındırılmış sözleşme fikstürüne çevirme (F0-AGT-01/02) — KOVAN_HOOK kaydediciye yöneltilir, profil yapılandırması değişmez; Q1 ve Q2 gözlemleri bu oturumda yapılır.
aliases: [Fikstür kaydı, Hook kaydı]
tags: [type/runbook, status/active]
related: ["[[ROADMAP#^f0-agt-01]]", "[[ROADMAP#^f0-agt-02]]", "[[integration-map#Contract Fixtures]]", "[[domain-agent-adapters]]", "[[manual-verification]]"]
---
# Hook fikstürlerini gerçek CLI'dan kaydetme

## Ne zaman kullanılır
- Faz 0 kapanışı: [[ROADMAP#^f0-agt-01]] (Claude Code) ve [[ROADMAP#^f0-agt-02]] (Codex) kayıtlı fikstür istiyor.
- Bir CLI'ın yeni sürümü çıktığında, sözleşmenin değişip değişmediğini görmek için (yeni sürüm klasörü yanına eklenir).

Kayıt gerçek hesabı ve kotasını kullanır, CLI kendi oturum dökümünü profil dizinine yazar. Bu yüzden gözetimsiz geliştirmede çalıştırılmaz, yalnızca lead çalıştırır.

## Ön koşullar
- `claude` ve / veya `codex` PATH'te; profilde giriş yapılmış.
- Profilde Kovan'ın hook'ları kurulu (Kovan'ın hesap ekranı); Codex'te hook'lar bir kez güvenilmiş (`/hooks`). Betik kurulu değilse durur.
- Profil dizini: Kovan profili için `~/.kovan/profiles/<ad>/claude` ya da `…/codex`; bağlanmış varsayılan Claude hesabı için `~/.claude` (betik o durumda `CLAUDE_CONFIG_DIR` vermez).
- Etkileşimli bir terminal (Terminal.app ya da Kovan'da düz kabuk sekmesi); depo kökünde.

## Adımlar
1. `scripts/record-hook-fixtures.sh claude <profil-dizini>` — CLI geçici bir git projesinde açılır, status line'da "● Kovan hook kaydı" görünür.
2. Ekrandaki senaryoyu izleyin: "hesap.py için testleri yaz ve çalıştır" istemi → bir onaya izin, birini ret → boşta bekleme → `/model` ile model değiştirip bir istem daha → çıkış.
3. **Q1:** hook karar yazmıyor; Claude Code'un kendi onay istemini gösterip göstermediğini not edin.
4. Betik devam ettirmeyi sorar: `e` deyip farklı bir model verin (`--continue --model …` / `resume --last --model …`), bir istem gönderip çıkın.
5. Aynısını Codex için: `scripts/record-hook-fixtures.sh codex <CODEX_HOME>`. **Q2:** `/model` oturum içinde modeli değiştirdi mi, `resume` verilen modelle mi açıldı?
6. Çıktı: `Packages/KovanAgents/Tests/KovanAgentsTests/Fixtures/hooks/<ajan>/<sürüm>/` — olay ve varyant başına bir dosya (`PreToolUse.json`, `PreToolUse.Write.json`, `StatusLine.early.json` …) ve `SOURCE.txt` (gelen olaylar, kurulu olup hiç gelmeyenler).

## Doğrulama
- Fikstürleri gözle okuyun: ev dizini, kullanıcı adı, e-posta, istem ve dosya içeriği kalmamalı (arındırıcı bunları bulursa yazmayı reddeder).
- `swift test --package-path Packages/KovanAgents --filter RecordedFixture` — her kayıtlı yükün normalizer'ın okuduğu alanları taşıdığını ve doğru `AgentEvent` türüne eşlendiğini denetler.
- `SOURCE.txt`'teki "never received" listesi [[integration-map#Known Issues / Gotchas]] maddeleriyle karşılaştırılır (ör. Claude `SessionStart`).
- Gözlemler (Q1, Q2) [[sdd#25.2 Açık sorular (Faz 0'da kapatılacak)]] ve ilgili ROADMAP satırına işlenir.

## Geri alma
- Ham kayıtlar arındırılmamış metin içerir; betiğin sonunda yazdığı geçici dizini silin (`rm -r <dizin>`).
- Beğenilmeyen bir kayıt: sürüm klasörünü silip yeniden kaydedin; betik var olan klasörün üzerine yazmaz.
- Profil yapılandırmasında değişiklik yoktur; geri alınacak bir şey yok.

## İlişkiler
- Araçlar: `scripts/hook-recorder.sh` (KOVAN_HOOK yerine geçer, karar basmaz), `scripts/record-hook-fixtures.sh`, `scripts/scrub-hook-fixtures.py`; e2e senaryo 8 zinciri yedek CLI ile sınar — [[2026-12-09-test-integration-f0-hook-fixture-recording]].
- [[manual-verification]] · [[domain-agent-adapters]] · [[workspace-map#Repository Layout]]
