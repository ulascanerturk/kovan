# FilterChip

Kenar çubuğunu tek bir hesaba süzen aç/kapa çipi ("Hesaba göre süz").

## Prop'lar
`label` (string), `account` (`{letter, color}` — 18px rozet gösterir), `pressed` (boolean, `aria-pressed` ayarlar), `onClick`.

## Kurallar
- Her zaman tam bir çip açıktır: "Tümü" ya da bir hesap. Çipler kaymaz, ikinci satıra sarar.
- Süzme satırları gizler, grupların çalışıyor/bekliyor işaretlerini gizlemez: daraltılmış ya da süzülmüş grup içindekini bildirmeye devam eder.
