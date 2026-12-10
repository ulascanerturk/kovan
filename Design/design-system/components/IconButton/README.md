# IconButton

Yalnızca ikon gösteren kare düğme; `label` zorunludur ve erişilebilir adı ile ipucu metni olur.

## Prop'lar
| prop | tür | varsayılan | not |
|---|---|---|---|
| `icon` | ikon adı | — | `Kovan.icons` içinden |
| `label` | string | — | **zorunlu** — `aria-label` ve `title` ("Bölmeyi dikey böl") |
| `variant` | `'ghost' \| 'secondary' \| 'primary'` | `'ghost'` | `primary` yalnızca composer'ın gönder düğmesi |
| `size` | `'sm' \| 'md'` | `'md'` | 28px / 32px |

## Kurallar
- Araç çubuklarında ve sekme şeridinde `ghost`; kenarlı seçicilerin yanında `secondary`.
- Herkesin tanıdığı bir ikonu olmayan eylem için IconButton kullanma; metinli `Button` kullan.
