# rspamd_autolearn.sh

DirectAdmin sunucularında Rspamd otomatik spam öğrenmesini kuran ve
yöneten Bash scripti.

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
