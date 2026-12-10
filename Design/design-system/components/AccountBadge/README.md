# AccountBadge

Bir oturumun hangi hesapla (dolayısıyla hangi abonelik ve yapılandırma dizini ile) çalıştığını gösteren tek harfli kare.

## Prop'lar
| prop | tür | varsayılan | not |
|---|---|---|---|
| `letter` | string | — | tek karakter, hesaba özgü ("Ş", "K", "O") |
| `color` | `'teal' \| 'pink' \| 'violet' \| 'lime' \| 'sky' \| 'apricot' \| 'sand' \| 'sage'` | `'teal'` | `account-*` token'ına bağlanır |
| `name` | string | — | hesap adı; ekran okuyucuya "Şirket hesabı" olarak okunur |
| `size` | `14 \| 16 \| 18 \| 28` | 14 | satır/sekme 14, palet sağ bilgisi 16, çip/seçici 18, palet baş işareti 28 |
| `decorative` | boolean | false | hesap adı hemen yanında yazıyorsa ver |

## Kurallar
- Anlamı harf taşır, renk yalnızca destekler: iki hesap aynı harfi alamaz.
- Harf her zaman `on-account`. Hesap renkleri rozet, ajan ● işareti ve o hesabın ölçeri içindir; metin ya da büyük dolgu için değil.
