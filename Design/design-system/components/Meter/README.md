# Meter

Bağlam penceresi doluluğu ve hesap kullanımı için etiketli 6px çubuk.

## Prop'lar
| prop | tür | not |
|---|---|---|
| `value` | 0–100 | `role="meter"` değeri |
| `label`, `valueLabel` | string | üst satırın solu ve sağı ("124K / 200K", "%34") |
| `color` | hesap rengi | `warnAt` altında dolgu; varsayılan `status-running` |
| `warnAt` | number | varsayılan 70 — buradan sonra dolgu `honey` olur |
| `note` | string | altta yardım satırı |

## Kurallar
- Yalnızca ajan CLI'ının gerçekten bildirdiği sayıları göster; veri yoksa boş çubuk yerine etiket ve "Veri yok" yaz.
- Türkçede yüzde işareti sayıdan önce gelir: "%34".
