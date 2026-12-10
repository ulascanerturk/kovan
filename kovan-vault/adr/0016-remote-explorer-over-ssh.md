---
title: "ADR-0016 — Sağ panelde dosya gezgini; SSH'ta uzak dizinler kullanıcının ssh'ıyla, onayla"
type: adr
project: terminal
domains: [window-layout, terminal-core, security]
status: accepted
updated: 2026-12-10
description: "Sağ panel iki sekme oldu (Oturum, Gezgin). Gezgin terminalin çalışma dizinini VS Code Explorer gibi ağaç olarak listeler; ön planda ssh varken uzak dizini, kullanıcı oturum başına onay verince Kovan'ın açtığı kısa, salt okunur, BatchMode ssh bağlantılarıyla listeler — 'ağ çağrısı yok' kuralına ikinci istisna. Uzak OSC 7 artık yerel dizinin üzerine yazmaz. Kullanıcı geçişi (su / sudo -i) istem başlığından algılanır; o kullanıcı olarak listeleme ayrı onayla, önce parolasız sudo -n, sonra o kullanıcıyla doğrudan bağlantı."
aliases: [Dosya gezgini kararı, Uzak gezgin kararı, SSH gezgini]
tags: [type/adr, project/terminal, domain/window-layout, domain/terminal-core, domain/security]
related: ["[[sdd#18.2 Tehdit modeli (özet)]]", "[[sdd#9.4 Shell entegrasyonu]]", "[[sdd#2.2 Kapsam dışı (v1)]]", "[[ROADMAP#^f3-ui-06]]", "[[ROADMAP#^f3-term-01]]", "[[domain-window-layout]]", "[[domain-terminal-core]]", "[[domain-security]]", "[[0009-stores-in-kovanui]]", "[[HOME]]"]
---
# ADR-0016 — Sağ panelde dosya gezgini; SSH'ta uzak dizinler kullanıcının ssh'ıyla, onayla

## Bağlam
Lead isteği (2026-12-10): sağ panel iki sekmeye ayrılsın. Birinci sekme bugünkü içeriği (oturum, bağlam penceresi, yan asistan) taşısın; yeni sekme, terminalin bulunduğu dizini VS Code'un Explorer görünümü gibi açılıp kapanabilen bir ağaç olarak göstersin. Terminal SSH ile bir sunucuya bağlıysa aynı ağaç, bağlanılan kullanıcının yetkisiyle uzak sunucuyu göstersin.

İki engel vardı:
- **Ağ kuralı.** Kovan ağ çağrısı yapmaz; tek istisna kapatılabilir güncelleme denetimidir ([[sdd#18.2 Tehdit modeli (özet)]], [[0007-developer-id-distribution]]). SSH yöneticisi v2 adayıdır ([[sdd#2.2 Kapsam dışı (v1)]]). Uzak dosyaları listelemek için birinin uzak makineye bağlanması gerekir.
- **OSC 7 host'u.** Ayrıştırıcı `file://host/path` içindeki host'u atıyordu. Uzak kabuk OSC 7 gönderdiğinde uzak yol yerel çalışma dizini sanılıyordu; branch okuma ve "yeni sekme aynı dizinde" yanlış yola bakıyordu.

Seçenekler (lead, 2026-12-10): (1) BatchMode ssh ile Kovan'ın kendi kısa bağlantısı, (2) yalnızca kullanıcının ControlMaster soketi, (3) SSH'ı ertele. Lead (1)'i seçti.

## Karar
- **Sağ panel iki sekme:** "Oturum" (mevcut bölümler, değişmedi) ve "Gezgin". Seçili sekme `window.json`'da saklanır (`inspectorTab`; eski dosyada yoksa "Oturum").
- **Gezgin kökü terminali izler.** Yerelde kök `SessionMeta.workingDirectory`'dir (OSC 7). Ön planda etkileşimli bir `ssh` varsa kök uzaktır: yol, uzak kabuğun OSC 7'sinden; gelmediyse uzak ev dizini. Klasörler tıklanınca açılır, içerik ilk açılışta tembel listelenir. Önce klasörler, sonra Finder sırası; `.git`, `.svn`, `.hg`, `CVS`, `.DS_Store`, `Thumbs.db` gizlenir (VS Code `files.exclude` varsayılanları); klasör başına en çok 5000 öğe.
- **Yerel tazeleme:** kök değişince, sekme gösterilince ve bir komut bitince (OSC 133 D). Uzak kök kendiliğinden tazelenmez; her listeleme bir bağlantıdır. Elle yenileme her zaman var.
- **Uzak listeleme kullanıcının onayıyla başlar.** Sekme, makineyi adlandırır ve ne olacağını söyler; "Uzak dosyaları göster" o makine için o oturumda izin verir. Onay olmadan hiçbir bağlantı açılmaz. Böylece varsayılan "ağ yok" korunur.
- **Bağlantı biçimi:** her listeleme `/usr/bin/ssh` ile tek bir kısa çalıştırmadır. Kovan'ın seçenekleri kullanıcınınkilerden önce gelir; ssh her ayar için ilk değeri kullandığından komut satırını ve yapılandırma dosyalarını geçersiz kılar:
  `-T -q -o BatchMode=yes -o ConnectTimeout=8 -o ControlMaster=no -o ClearAllForwardings=yes -o ForwardAgent=no -o ForwardX11=no -o PermitLocalCommand=no -o RemoteCommand=none -o RequestTTY=no`.
  - Parola, parola cümlesi, host anahtarı onayı **asla** sorulmaz; Kovan kimlik bilgisi görmez ve tutmaz. Anahtar, ssh-agent ya da kullanıcının açık ControlMaster bağlantısı (varsa yeniden kullanılır) gerekir; aksi hâlde gezgin nedenini söyler.
  - Hedef, ön plandaki `ssh` sürecinin komut satırından okunur; yalnızca bağlantı seçenekleri tekrarlanır (`-4 -6 -C -B -b -c -F -i -J -l -m -o -P -p -S`). Yönlendirme, kayıt ve kaçış seçenekleri ile `-o` içinde yönlendirme / komut / çoklama / batch anahtarları atılır. `-N -W -O -Q -G -V` kabuk açmadığı için hedef yoktur. tmux / mosh içindeki ssh tanınmaz.
  - Uzak tarafta yalnızca `sh -s` çalışır; listeleme betiği standart girdiden gider, yol POSIX tırnaklanır. Betik salt okunurdur (`cd`, `[ -d ]`, `printf`).
- **Uzak çıktı güvenilmez girdidir:** işaretçi kaydı (`KOVAN-LIST-1`; rc dosyalarının çıktısı atlanır), NUL ayrımı, 4 MB / 10 sn / 5000 öğe sınırı, ad başına 1 KB, UTF-8 olmayan adlar atlanır, denetim karakterleri ekranda � olarak gösterilir. Hiçbir şey diske, veritabanına ya da loga yazılmaz.
- **Ön plan argümanları:** hâlâ yalnızca bellekte okunur. ssh hedefi (`SSHTarget`) argümanlar atılmadan önce ayrıştırılır ve `SessionRuntime.remoteTarget` olarak yalnızca bellekte, ssh sürdükçe tutulur.
- **OSC 7:** host boşsa, `localhost` / loopback ise ya da bu Mac'in adıysa (`gethostname`, ilk etiket dahil) `TerminalSignal.workingDirectory`; değilse yeni `TerminalSignal.remoteWorkingDirectory(host:path:)`. Uzak yol `SessionMeta.workingDirectory`'ye hiç yazılmaz.
- **Katmanlar** ([[0009-stores-in-kovanui]]): tipler ve `DirectoryListing` portu `KovanCore`'da; `LocalDirectoryReader`, `RemoteDirectoryReader`, `FileSystemExplorer` `KovanTerminal`'da; `ExplorerTree` (oturum başına, `@MainActor @Observable`) ve görünümler `KovanUI`'da; `App/` `FileSystemExplorer`'ı enjekte eder, demo modu sabit bir örnek ağaç.
- **Eylemler:** klasöre tıklama aç / kapa; yerel dosyaya çift tıklama varsayılan uygulamayla açar. Bağlam menüsü: yolu kopyala (uzakta `hedef:yol`, `scp` biçimi), yolu terminale ekle (tırnaklı, ardından boşluk, ⏎ yok), yerelde Finder'da göster / aç. Uzak dosya açma, düzenleme, kopyalama yok. *(2026-12-10: yerel dosyaya tıklama artık dosyayı Kovan'ın düzenleyici sekmesinde açıyor; varsayılan uygulama bağlam menüsünde — [[0021-monaco-editor-tab]].)*

## Kullanıcı geçişi (2026-12-10)
Lead'in bildirdiği hata: SSH oturumunda `su` / `sudo -i` ile root'a geçilince gezgin hep ilk bağlanılan kullanıcının dizininde kalıyordu — [[2026-12-10-fix-window-layout-ssh-kullanici-gecisi-klavye]].

**Kök sebep.**
1. Kovan geçerli uzak kullanıcıyı bilmiyordu. Hedef yerel `ssh` komut satırından okunuyordu. Geçiş uzak tarafta olur ve yerel süreç ağacı değişmez. OSC 7 kullanıcı bilgisi taşımaz; root kabuğu çoğu zaman OSC 7 göndermez. Bu yüzden kök, giriş kullanıcısının ev dizini olarak kalıyordu ve uzak `cd`'ler de izlenmiyordu.
2. Listeleme bağlantısı ayrı bir ssh oturumudur ve kimliği her zaman giriş kullanıcısıdır. Terminalde parolayla kazanılan yetki bu bağlantıya geçmez; Kovan parolayı görmez.

**Karar** (lead, 2026-12-10: "Onayla: sudo -n, sonra doğrudan").
- **Algılama:** Debian / Ubuntu ve RHEL / Fedora'nın varsayılan kabuk ayarları her istemde pencere başlığını `kullanıcı@makine: dizin` / `kullanıcı@makine:dizin` yapar. Ön planda ssh varken Kovan bu başlıktan uzak kullanıcıyı (`SessionRuntime.remoteUser`) ve dizini okur; `~` ve `~/x`, `~kullanıcı/x` biçimine çevrilir. Uzak kabuk OSC 7 gönderiyorsa dizin OSC 7'den, kullanıcı başlıktan gelir. Kullanıcı adı yalnızca `[A-Za-z0-9_.-]`, `-` ile başlamaz.
- **Giriş kullanıcısı:** listeleme betiği `id -un` bildirir; Kovan giriş kullanıcısını makine başına öğrenir. Kök giriş kullanıcısı olarak okunamıyorsa (ör. `/root`), yalnızca kullanıcı adını öğrenmek için bir kez giriş kullanıcısının ev dizini listelenir.
- **Onay:** uzak kullanıcı giriş kullanıcısından farklıysa gezgin sorar: "root olarak listele" / "dev olarak devam et". Onay makine ve kullanıcı başınadır; reddedilirse bir daha sorulmaz.
- **Deneme sırası:**
  1. `sudo -n -H -u <kullanıcı> sh -s`, mevcut bağlantıda. `-n` parola istemini kesin olarak kapatır; yalnızca parolasız sudo'da çalışır.
  2. Olmazsa o kullanıcıyla doğrudan bağlantı (`SSHTarget.replacingUser`: `kullanıcı@makine`, `-l` atılır; aynı BatchMode seçenekleri).
  3. Çalışan yol oturum boyunca hatırlanır.
  4. İkisi de olmazsa gezgin nedenini söyler ve giriş kullanıcısıyla devam eder.
- **Parola hiçbir zaman sorulmaz, görülmez, saklanmaz.** Uzak betik yine salt okunurdur; `~kullanıcı` çözümü doğrulanmış adla yapılır.

**Sonuçları.**
- `sudo -n` sunucunun yetki günlüğüne (`auth.log` / `secure`) `COMMAND=/bin/sh -s` olarak düşer.
- Root girişi kapalı ve parolasız sudo yoksa root olarak listelenemez. Kart bunu açıkça söyler; ağaç giriş kullanıcısının yetkisiyle görünür.
- İstem başlığını değiştiren özel `PS1` / `PROMPT_COMMAND` ayarlarında geçiş algılanmaz.

## Sonuçlar
- "Kovan ağ çağrısı yapmaz" kuralının ikinci istisnası: kullanıcının açıkça istediği, kullanıcının kendi ssh yapılandırması ve kimliğiyle yapılan salt okunur uzak listeleme. [[sdd#18.2 Tehdit modeli (özet)]] ve [[domain-security#İş kuralları]] buna göre güncellendi.
- Her uzak listeleme bir ssh bağlantısıdır (kullanıcının ControlMaster'ı yoksa tam el sıkışma). Bu nedenle uzak ağaç kendiliğinden tazelenmez.
- Uzak kabuk OSC 7 göndermiyorsa uzak `cd`'ler izlenmez; gezgin ev dizininde kalır ve bunu söyler. Uzak kabukta Kovan'ın entegrasyon betiği yoktur.
- Uzak sunucuda yalnızca POSIX `sh` gerekir; Windows OpenSSH sunucuları desteklenmez.
- Sunucunun `ForceCommand`'ı ya da kısıtlı kabuğu listelemeyi engelleyebilir; gezgin "beklenmeyen çıktı" der.
- SSH bağlantı yöneticisi, uzak dosya düzenleme ve SFTP v2 adayı olarak kalır.

## Doğrulama
Lead gerçek bir sunucuda bütün güncellemeleri doğruladı (2026-12-10); [[ROADMAP#^f3-term-01]], [[ROADMAP#^f3-ui-06]] ve [[ROADMAP#^f3-ui-07]] tamamlandı. Doğrulama sırası:
- Gerçek bir sunucuyla kullanıcı geçişi: `sudo -i` / `su -` sonrası başlık algılaması, parolasız sudo, root için anahtar, ikisi de yokken açıklama, `exit` ile geri dönüş.
- Gerçek bir sunucuyla: anahtar / ssh-agent, ProxyJump, kullanıcının ControlMaster'ı, parolalı sunucuda "parola istiyor" mesajı, bilinmeyen host anahtarı.
- Uzak kabuk OSC 7 gönderdiğinde (ör. VTE betiği) kökün uzak `cd`'yi izlemesi.
- Büyük dizinlerde (`node_modules`) kaydırma akıcılığı; Desktop / Documents için macOS'un TCC izni.
