# PurposeIcon

Oturumun amacı, karo üzerinde renkli glif olarak — Kovan bir terminalin ne için kullanıldığını algıladığında değişen ikon.

## Prop'lar
| prop | tür | varsayılan | not |
|---|---|---|---|
| `purpose` | `'code' \| 'review' \| 'test' \| 'debug' \| 'docs' \| 'deploy' \| 'refactor' \| 'research' \| 'shell'` | `'shell'` | etiketler: Kod, İnceleme, Test, Debug, Doküman, Deploy, Refactor, Araştırma, Kabuk |
| `size` | `'sm' \| 'md' \| 'lg'` | `'md'` | 24 / 30 / 38px karo (palet ve sekme / kenar çubuğu satırı / bölme başlığı) |
| `selected` | boolean | false | karo `surface-selected` üzerinde (aktif satır) |
| `decorative` | boolean | false | amaç hemen yanında yazıyorsa ekran okuyucudan gizle |

## Kurallar
- Glif rengi `purpose-*`, karo `surface-tile`. Amaç renkleri metin ya da dolgu olmaz.
- Amaç değişince glif 180 ms'de çapraz geçer; kenar çubuğu, sekme ve başlıkta birlikte.
- `shell` "yapay zekâ oturumu yok" demektir: kabuk karosunun yanında model adı gösterme.
