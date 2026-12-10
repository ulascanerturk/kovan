# PurposePicker

Inspector'da bir oturumun amacını elle seçmek için 3×3 ızgara.

Prop'lar: `value` (amaç anahtarı), `onChange(key)`. Her hücre `purpose-*` rengindeki glifi ve Türkçe etiketiyle bir aç/kapa düğmesidir (`aria-pressed`). Seçim yapmak oturumu "Otomatik"ten "Elle seçildi"ye geçirir; tüketici bu durumu `SectionHeader` bilgisinde gösterir ve otomatiğe dönüş yolu sunar.
