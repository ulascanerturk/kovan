# StatusDot

Ajan durumunu küçük bir glif olarak gösterir; hem **şekli** hem rengi değişir: çember (çalışıyor, nabız atar), altıgen (onay veya girdi bekliyor), halka (tamamlandı, görülmedi), baklava (hata), küçük nokta (boşta).

## Prop'lar
| prop | tür | varsayılan | not |
|---|---|---|---|
| `status` | `'running' \| 'waiting' \| 'input' \| 'done' \| 'failed' \| 'idle'` | `'idle'` | |
| `size` | number | 12 | grup başlığında 11, satırda ve tek başına 12 |
| `label` | string | Türkçe durum kelimesi | erişilebilir ad ve ipucu |

## Kurallar
- Durumları renksiz ayırt ettiren şekildir; düz çemberle değiştirme.
- Bekleyen altıgen kovanın gözüdür — daraltılmış `GroupHeader`'a ve durum çubuğuna da bu çıkar.
- Çalışıyor 1.6 sn nabız atar; `prefers-reduced-motion` açıkken durur.
