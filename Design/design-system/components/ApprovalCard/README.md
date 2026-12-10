# ApprovalCard

Bir ajan bir aracı çalıştırmak için izin istediğinde terminal çıktısının altında görünen yerel kart.

## Prop'lar
| prop | tür | not |
|---|---|---|
| `tool` | string | başlıkta "Bash", "Edit"… |
| `command` | string | tam komut, tek satır, yatay kayar |
| `description` | string | ne yapacağı, bir iki cümle |
| `onAllow`, `onAllowSession`, `onDeny` | () => void | ⏎ / — / esc |
| `allowLabel`, `sessionLabel`, `denyLabel` | string | üç cevabın metnini değiştirir |

## Kurallar
- Yalnızca ajan adaptörü karar döndürebiliyorsa göster; yoksa durumu göster ve odağı terminale ver.
- `honey-wash` zemin, `honey-line` kenar, `honey-ink` başlık: bekleyen altıgenle aynı renk ailesi.
- "Bu oturumda hep izin ver" asla önceden seçili olmaz; ⏎ bir kez izin verir.
