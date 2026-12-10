# Tab

Aktif grubun yatay sekme şeridindeki bir oturum: amaç glifi, başlık, hesap rozeti.

Prop'lar: `title`, `purpose`, `account`, `active` (`aria-selected` ayarlar) ve button öznitelikleri. Tüketici `role="tablist"` kapsayıcıyı `surface-chrome` üzerinde, altta `line` kenarıyla verir ve her sekmeye `margin-bottom: -1px` uygular; böylece aktif sekme terminal zeminiyle birleşir. En fazla 220px; başlıklar kesilir.
