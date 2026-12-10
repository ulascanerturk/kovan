# PaletteItem

⌘K komut paletinde bir sonuç satırı: baş işaret, başlık + alt başlık, isteğe bağlı hesap/bilgi ve uygulayan tuş.

## Prop'lar
| prop | tür | not |
|---|---|---|
| `title`, `subtitle` | string | "Claude Sonnet 5.5" · "Anthropic" |
| `purpose` / `icon` / `account` | | baş işaret: amaç karosu (terminaller), ikon karosu (modeller, komutlar) ya da 28px rozet (hesaplar, `meta` yokken) |
| `account` + `meta` | | sağda "Ş Şirket ile" — model hangi hesapla çalışacak |
| `shortcut` | string | ⏎ buraya uygula, ⌥⏎ yeni sekme, ⌘2 atla |
| `selected` | boolean | klavyeyle vurgulanan satır (`aria-selected`) |

Tüketici `role="listbox"` kapsayıcıyı `surface-overlay` üzerinde `shadow-overlay` ile, bölüm etiketlerini `SectionHeader` ile ve ok tuşu gezinmesini verir.
