# TerminalLine

Kenar glifiyle bir satır ajan ya da kabuk çıktısı: `prompt` ❯, `agent` ●, `tool` ⎿, `add` +, `del` −, `cmd` $, `out`.

## Prop'lar
| prop | tür | not |
|---|---|---|
| `kind` | `'prompt' \| 'agent' \| 'tool' \| 'add' \| 'del' \| 'cmd' \| 'out'` | |
| `tag` | string | metinden önce kalın araç adı ("Read", "Edit", "Bash") |
| `accent` | hesap rengi | ajan ● işaretini oturumun hesap rengine boyar |
| `children` | metin | sarar (`pre-wrap`), kesilmez |

## Kurallar
- **Önizlemeler, dokümanlar ve yerel katmanlar** (onay bağlamı, geçmiş) içindir — canlı terminali aynı token'larla terminal motoru çizer.
- Her yeni istemden önce 16px, her ajan paragrafından önce 6px boşluk bırak.
- Diff'ler `diff-*` token'larını kullanır, durum renklerini değil.
