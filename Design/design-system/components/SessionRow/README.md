# SessionRow

Kenar çubuğundaki bir terminal: amaç karosu, başlık, hesap rozeti + model, durum glifi ve ⌘-numara kısayolu.

## Prop'lar
| prop | tür | not |
|---|---|---|
| `title` | string | oturum adı; kesilir (…), alt satıra geçmez |
| `model` | string | kısa model adı ("Opus 5.5"); düz kabukta "Yapay zekâ yok" |
| `account` | `{letter, color, name}` | düz kabukta verme |
| `purpose` | amaç anahtarı | karodaki glifi belirler |
| `status` | durum anahtarı | sağdaki glifi belirler |
| `shortcut` | string | kenar çubuğu sırasına göre "⌘1"…"⌘9" |
| `active` | boolean | odaktaki oturum: `surface-selected` + `line-selected`, `aria-current` |

## Kurallar
- Satırlar `surface-chrome` üzerindedir. Genişlik kenar çubuğununkidir (220–420px); metin sütunu esner.
- Tek tık odaklar, çift tık yeniden adlandırır; ikisini de tüketici yönetir.
- Durum ve kısayol sağda üst üste durur, böylece başlık genişliğini korur.
