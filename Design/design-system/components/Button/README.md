# Button

Bir komut için metinli düğme; üç türü vardır: `primary` (bal), `secondary` ve `ghost`.

## Ne zaman
- `primary` — görünümün var olma sebebi olan tek eylem: "Yeni ajan", "Evet, çalıştır". **Bir görünümde en fazla bir tane.**
- `secondary` — diğer tüm komutlar ("Hesapla yeniden başlat", onay kartındaki diğer cevaplar).
- `ghost` — yoğun kromda düşük vurgulu komutlar (kenar çubuğunun altındaki "Yeni sekme grubu").
- Yalnızca ikonlu komut `IconButton`'dır; etiketsiz Button kullanma.

## Prop'lar
| prop | tür | varsayılan | not |
|---|---|---|---|
| `variant` | `'primary' \| 'secondary' \| 'ghost'` | `'secondary'` | |
| `size` | `'sm' \| 'md'` | `'md'` | `sm` = 32px (kart ve satır içinde), `md` = 36px |
| `icon` | ikon adı | — | `Kovan.icons` içinden baştaki 14/16px ikon |
| `kbd` | string | — | etiketten sonra kısayol: `⌘T`, `⏎`, `esc` |
| `children` | node | — | etiket |
| …diğer | button öznitelikleri | | `onClick`, `disabled`, `aria-*` |

## Kurallar
- Etiketler Türkçe, cümle düzeninde, fiille başlar: "Yeni ajan", "Bu oturumda hep izin ver". Sonda noktalama ve emoji yok.
- Birincil düğme `honey` dolgu, `honey-edge` kenar, `on-honey` metindir; bal üstünde beyaz metin olmaz.
- Kısayol varsa `kbd` ile göster; etiket metnine yazma.
