# GroupHeader

Kenar çubuğu ağacındaki klasör satırı: ok, klasör ikonu, grup adı, çalışıyor/bekliyor işaretleri, görünen oturum sayısı.

## Prop'lar
| prop | tür | not |
|---|---|---|
| `name` | string | genelde depo klasörünün diskteki adı, küçük harf |
| `count` | number | mevcut süzgeçle görünen oturum sayısı |
| `open` | boolean | `aria-expanded` ayarlar; ok 90° döner |
| `running` / `waiting` | boolean | içeride çalışan / onay bekleyen oturum var — **daraltılmışken de** gösterilir |
| `onToggle` | () => void | |

Tüketici, grubun `SessionRow`'larını altına 22px girintiyle ve solda 1px `line` çizgisiyle yerleştirir.
