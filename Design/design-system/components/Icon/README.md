# Icon

Kovan'ın 24px'lik setinden, `currentColor` ile çizilen satır içi çizgi ikon.

## Prop'lar
| prop | tür | varsayılan | not |
|---|---|---|---|
| `name` | string | — | bir arayüz ikonu (`Kovan.icons`) veya amaç anahtarı (`code`, `test`…) |
| `size` | number | 16 | sekme ve çiplerde 14, varsayılan 16, karolarda 18–20 |
| `strokeWidth` | number | 1.75 | 2–2.4 yalnızca 12px oklar için |
| `label` | string | — | ikon tek başına anlam taşıyorsa ver; yoksa `aria-hidden` olur |
| `color` | CSS rengi | miras | tercihen rengi üst öğeye token ile ver |

## Kurallar
- Rengi üst öğeden gelir: kromda `ink-secondary`, amaç gliflerinde `purpose-*`, bal üstünde `on-honey`.
- Aynı çizimler yerel uygulama için Assets › UI Icons ve Purpose Icons altında SVG dosyası olarak (şablon görüntü) bulunur.
