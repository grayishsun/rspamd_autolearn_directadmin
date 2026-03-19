# Rspamd DirectAdmin Araç Seti

DirectAdmin sunucularında Rspamd spam filtreleme yönetimi için Bash scriptleri.

| Script | Açıklama |
|---|---|
| `rspamd_autolearn.sh` | Otomatik spam öğrenme kurulum sihirbazı |
| `block_mail.sh` | Domain bazlı mail engelleme (kara liste) yönetimi |

---

# rspamd_autolearn.sh

Rspamd otomatik spam öğrenmesini kuran ve yöneten script.

---

## Özellikler

- 3 hazır filtre profili (Kurumsal / Genel / Toleranslı) + Manuel mod
- Bayes sınıflandırıcı otomatik kurulumu (Redis destekli)
- IMAP Sieve entegrasyonu — kullanıcı Junk'a taşıyınca otomatik öğrenir
- DirectAdmin GUI uyumluluğu korunur (socket + TCP port birlikte aktif)
- Pigeonhole/sieve_extprograms eksikliğini algılar ve otomatik düzeltir
- Her işlem öncesi otomatik yedekleme
- Config test geçmeden restart yapmaz

---

## Gereksinimler

- DirectAdmin + CustomBuild
- Rspamd (kurulu ve çalışır durumda)
- Redis (Rspamd Bayes backend'i için)
- Dovecot + Pigeonhole (IMAP Sieve öğrenmesi için)
- Root erişimi

---

## Kurulum

```bash
# Scripti indirin
wget https://your-server/rspamd_autolearn.sh

# Çalıştırılabilir yapın
chmod +x rspamd_autolearn.sh

# Çalıştırın
./rspamd_autolearn.sh
```

---

## Kullanım

### İnteraktif Kurulum (Önerilen)

```bash
./rspamd_autolearn.sh
```

Profil seçim ekranı açılır:

```
╔══════════════════════════════════════════════════════════╗
║         Rspamd Otomatik Öğrenme — Kurulum Sihirbazı     ║
╚══════════════════════════════════════════════════════════╝

  1) Kurumsal / Şirket      → Çok sıkı filtre
  2) Genel Amaçlı           → Dengeli (önerilen)
  3) Kişisel / Toleranslı   → Gevşek filtre
  4) Gelişmiş — Manuel Ayar → Her değeri kendiniz belirleyin
```

### Otomatik Kurulum

```bash
# Genel Amaçlı profille, soru sormadan kur
./rspamd_autolearn.sh --auto
```

### Durum Kontrolü

```bash
./rspamd_autolearn.sh --status
```

Örnek çıktı:
```
▶ Rspamd Otomatik Öğrenme Durumu
───────────────────────────────────────────────────────

  Rspamd servisi  : Çalışıyor ✓

  Controller Bağlantısı:
  ✓ Socket  : /var/run/rspamd/rspamd_controller.sock
  ✓ TCP     : localhost:11334

  Konfigürasyon Dosyaları:
  ✓ Bayes sınıflandırıcı     /etc/rspamd/local.d/classifier-bayes.conf
  ✓ Aksiyon eşikleri         /etc/rspamd/local.d/actions.conf
  ✓ Header işaretleme        /etc/rspamd/local.d/milter_headers.conf
  ✓ Sembol öğrenme           /etc/rspamd/local.d/autolearn.conf
  ✓ Controller worker        /etc/rspamd/local.d/worker-controller.inc
  ✓ IMAP Sieve               /etc/dovecot/conf.d/90-imapsieve-rspamd.conf

  Aktif Eşikler:
  Greylisting eşiği:           4.0
  İşaretleme eşiği:            6.0
  Reddetme eşiği:              15.0

  Bayes İstatistiklikleri:
  → Total learns: 1247
  → Spam learned: 823
  → Ham learned: 424
```

### Sıfırlama

```bash
# Tüm ayarları temizle (yedek alındıktan sonra)
./rspamd_autolearn.sh --reset
```

---

## Profil Karşılaştırması

| Eşik | Kurumsal | Genel | Toleranslı |
|---|---|---|---|
| Ham öğrenme | 0.5 | 0.5 | 1.0 |
| Greylisting | 3.0 | 4.0 | 6.0 |
| Header ekle | 5.0 | 6.0 | 8.0 |
| Spam öğrenme | 5.0 | 6.0 | 8.0 |
| Reddetme | 12.0 | 15.0 | 20.0 |
| Min öğrenme | 100 | 200 | 300 |

**Kurumsal:** Banka, finans, e-ticaret. Spam kesinlikle geçmesin, nadir
de olsa temiz mail kaybolabilir.

**Genel Amaçlı:** Hosting, VPS, ortak sunucu. Dengeli — çoğu ortam için idealdir.

**Toleranslı:** Kişisel sunucu. Hiçbir temiz mail kaybolmasın öncelik,
zaman zaman spam geçebilir.

---

## Oluşturulan Dosyalar

### Rspamd

```
/etc/rspamd/local.d/
├── classifier-bayes.conf      Bayes sınıflandırıcı (autolearn ayarları)
├── actions.conf               Skor eşikleri ve aksiyonlar
├── milter_headers.conf        E-posta başlık işaretleme
├── autolearn.conf             Sembol tabanlı öğrenme kuralları
└── worker-controller.inc      Controller socket + TCP port
```

### Dovecot

```
/etc/dovecot/
├── sieve/
│   ├── learn_spam.sieve       Junk/Spam → rspamc learn_spam
│   └── learn_ham.sieve        INBOX → rspamc learn_ham
└── conf.d/
    ├── 90-imapsieve-rspamd.conf    IMAPSieve kural tanımları
    └── 91-sieve-extprograms-rspamd.conf  vnd.dovecot.pipe desteği
```

### Yedekler

```
/etc/rspamd/backups/
└── 20240315_143022/    Her çalıştırmada yeni, tarih damgalı dizin
```

---

## Faydalı Komutlar

### Bayes İstatistikleri

```bash
rspamc --connect /var/run/rspamd/rspamd_controller.sock stat
```

### Manuel Öğretme

```bash
# Bir e-postayı spam olarak öğret
rspamc --connect /var/run/rspamd/rspamd_controller.sock learn_spam /path/to/mail.eml

# Bir e-postayı temiz olarak öğret
rspamc --connect /var/run/rspamd/rspamd_controller.sock learn_ham /path/to/mail.eml
```

### Log Takibi

```bash
# Rspamd genel log
tail -f /var/log/rspamd/rspamd.log

# Script kurulum logu
tail -f /var/log/rspamd/autolearn_setup.log

# Dovecot Sieve logu (Sieve öğrenme hataları için)
tail -f /var/log/dovecot-sieve-errors.log
```

### Config Test

```bash
rspamadm configtest
```

---

## Sık Sorulan Sorular

**Bayes ne zaman aktif olmaya başlar?**
Minimum öğrenme sayısına (`min_learns`) ulaşıldıktan sonra. Genel Amaçlı
profilde bu 200 e-postadır. Gerçek öğrenme ondan önce başlar ama
sınıflandırma aktif olmaz.

**Kullanıcı Junk'a taşıyınca sistem nasıl öğreniyor?**
Dovecot IMAPSieve bu hareketi algılar ve `learn_spam.sieve` scriptini
çalıştırır. Script, e-postayı `rspamc learn_spam` komutuna iletir.
Bu işlem kullanıcıya görünmez, arka planda gerçekleşir.

**DirectAdmin GUI'si neden 502 veriyor?**
Controller socket silinmiş olabilir. `worker-controller.inc` dosyasında
her iki `bind_socket` satırının da bulunduğundan emin olun. Script
bunu otomatik düzeltir.

**rspamc stat "Connection refused" hatası veriyor?**
Controller TCP portu (11334) kapalı. Scripti tekrar çalıştırın, port
otomatik açılacaktır. Veya socket üzerinden bağlanın:
```bash
rspamc --connect /var/run/rspamd/rspamd_controller.sock stat
```

**Sieve derleme hatası veriyor?**
`vnd.dovecot.pipe` veya `imapsieve` eklentisi eksik. Script bunu otomatik
algılar ve DirectAdmin'de önce config düzeltmesi, sonra CustomBuild
kurulumu dener.

---

## Daha Fazla Bilgi

Sistem mimarisi, Bayes algoritması ve tüm teknik detaylar için
`HOW_TO_WORK.md` dosyasına bakın.

---

# block_mail.sh

Domain bazlı mail engelleme scripti. Belirli domainlerden gelen tüm mailleri
sunucu genelinde reddeder. Rspamd **multimap** modülünü kullanır.

---

## Özellikler

- Tek komutla domain engelleme — ana domain + tüm alt domainler otomatik wildcard
- Engel kaldırma ve toplu temizleme
- İlk çalıştırmada Rspamd multimap otomatik kurulumu
- Mevcut multimap kuralları korunur (sadece BLOCKED_DOMAIN bloğu eklenir)
- Config test geçmeden reload yapmaz
- Renkli terminal çıktısı

---

## Kurulum

```bash
chmod +x block_mail.sh
```

---

## Kullanım

### Domain Engelle

```bash
# ornekdomain.com ve tüm alt domainlerini engelle
./block_mail.sh -d ornekdomain.com
```

Çıktı:
```
▶ Domain Engelleniyor
───────────────────────────────────────────────────────
[OK]      Engellendi: ornekdomain.com (+ tüm alt domainler)
            Ana domain : ornekdomain.com
            Wildcard   : *.ornekdomain.com
[OK]      Rspamd yeniden yüklendi (reload)
```

### Domain Engelini Kaldır

```bash
# ornekdomain.com engelini kaldır (wildcard dahil)
./block_mail.sh -a ornekdomain.com
```

### Engelli Domainleri Listele

```bash
./block_mail.sh -l
# veya
./block_mail.sh --list
```

Çıktı:
```
▶ Engelli Domain Listesi
───────────────────────────────────────────────────────

  Toplam: 3 domain (wildcard dahil — tüm alt domainler de engelli)

  ✗  1) ornekdomain.com  (+ *.ornekdomain.com)
  ✗  2) spam-sender.net  (+ *.spam-sender.net)
  ✗  3) junk-domain.org  (+ *.junk-domain.org)
```

### Tüm Engelleri Temizle

```bash
./block_mail.sh --flush
```

Onay ister, `e` ile onaylanırsa tüm liste temizlenir.

### Yardım

```bash
./block_mail.sh --help
```

---

## Nasıl Çalışır?

```
./block_mail.sh -d ornekdomain.com
        │
        ▼
  ┌─────────────────────────────────┐
  │  /etc/rspamd/local.d/           │
  │  local_domain_blocklist.map     │
  │  ┌───────────────────────────┐  │
  │  │ ornekdomain.com           │  │  ← Ana domain
  │  │ .ornekdomain.com          │  │  ← Wildcard (tüm alt domainler)
  │  └───────────────────────────┘  │
  └─────────────────────────────────┘
        │
        ▼
  ┌─────────────────────────────────┐
  │  multimap.conf                  │
  │  BLOCKED_DOMAIN {               │
  │    type = "from";               │
  │    filter = "email:domain";     │
  │    map = "...blocklist.map";    │
  │    action = "reject";           │
  │  }                              │
  └─────────────────────────────────┘
        │
        ▼
  Rspamd reload → Gelen mail from @ornekdomain.com → REJECT
```

- **`-d`** komutu map dosyasına 2 satır ekler: `domain.com` ve `.domain.com`
- Rspamd multimap'te nokta (`.`) ile başlayan kayıt, o domain ve tüm alt domainlerini eşleştirir
- `action = "reject"` ile eşleşen mailler doğrudan reddedilir (spam klasörüne bile düşmez)
- Değişiklikler sunucu genelinde geçerlidir (tüm hesaplar)

---

## Oluşturulan Dosyalar

```
/etc/rspamd/local.d/
├── local_domain_blocklist.map     Engelli domain listesi (map dosyası)
└── multimap.conf                  Multimap kuralları (BLOCKED_DOMAIN bloğu eklenir)

/var/log/rspamd/
└── domain_blocklist.log           İşlem logu
```

---

## Sık Sorulan Sorular

**Engellenen domainden gelen mailler ne oluyor?**
Doğrudan reddediliyor (SMTP 550 reject). Gönderici "delivery failed"
bilgilendirmesi alır. Mail spam klasörüne bile düşmez.

**Alt domainler de engelleniyor mu?**
Evet. `-d ornekdomain.com` komutu otomatik olarak `*.ornekdomain.com`
dahil tüm alt domainleri de engeller. Ayrıca belirtmeye gerek yok.

**Mevcut multimap kurallarım bozulur mu?**
Hayır. Script, `multimap.conf` dosyası zaten varsa sadece
`BLOCKED_DOMAIN` bloğunu ekler, mevcut kurallarınız korunur.

**Map dosyasını elle düzenleyebilir miyim?**
Evet. `/etc/rspamd/local.d/local_domain_blocklist.map` dosyasını
düzenleyip `systemctl reload rspamd` çalıştırmanız yeterli.
