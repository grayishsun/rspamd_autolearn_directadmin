# rspamd_autolearn — Rspamd Otomatik Öğrenme Kurulum Scripti

DirectAdmin + Rspamd kullanan Linux sunucularda **Bayes otomatik öğrenme**, **IMAP Sieve entegrasyonu** ve **spam/ham eşiklerini** tek komutla yapılandıran bash scripti.

## Özellikler

- **3 hazır profil:** Kurumsal / Genel Amaçlı / Kişisel
- **Manuel ayar modu:** Her eşiği kendiniz belirleyin
- **Otomatik yedekleme:** Mevcut config dosyaları değiştirilmeden önce yedeklenir
- **IMAP Sieve öğrenmesi:** Kullanıcı Junk/Spam klasörüne taşıdıkça Bayes öğrenir
- **Pigeonhole otomatik kurulumu:** DirectAdmin CustomBuild ile eksik bileşenler kurulur
- **Controller worker düzeltmesi:** Hem Unix socket hem TCP port birlikte çalışacak şekilde yapılandırılır
- **Redis bağlantı kontrolü**

## Gereksinimler

- Linux (CentOS/AlmaLinux/Debian/Ubuntu)
- Rspamd
- Dovecot + Pigeonhole (Sieve)
- Redis
- DirectAdmin (opsiyonel — CustomBuild otomatik kurulum için)

## Kurulum

```bash
# Scripti çalıştırılabilir yap
chmod +x rspamd_autolearn.sh

# İnteraktif kurulum (profil seçimi)
sudo ./rspamd_autolearn.sh

# Genel Amaçlı profille otomatik kurulum
sudo ./rspamd_autolearn.sh --auto
```

## Kullanım

```
./rspamd_autolearn.sh            → İnteraktif kurulum (profil seç)
./rspamd_autolearn.sh --auto     → Genel Amaçlı profille otomatik kur
./rspamd_autolearn.sh --status   → Mevcut durumu göster
./rspamd_autolearn.sh --reset    → Tüm ayarları sıfırla
```

## Profiller

| Profil | Spam Eşiği | Reddetme | Min. Öğrenme | Uygun Ortam |
|---|---|---|---|---|
| Kurumsal / Şirket | 5.0 | 12.0 | 100 | Banka, finans, e-ticaret |
| Genel Amaçlı *(önerilen)* | 6.0 | 15.0 | 200 | Hosting, VPS |
| Kişisel / Toleranslı | 8.0 | 20.0 | 300 | Kişisel sunucu |

## Oluşturulan / Değiştirilen Dosyalar

| Dosya | Açıklama |
|---|---|
| `/etc/rspamd/local.d/classifier-bayes.conf` | Bayes sınıflandırıcı |
| `/etc/rspamd/local.d/actions.conf` | Aksiyon eşikleri |
| `/etc/rspamd/local.d/milter_headers.conf` | Mail header işaretleme |
| `/etc/rspamd/local.d/autolearn.conf` | Sembol tabanlı öğrenme |
| `/etc/rspamd/local.d/worker-controller.inc` | Controller worker (socket + TCP) |
| `/etc/dovecot/conf.d/90-imapsieve-rspamd.conf` | Dovecot IMAP Sieve entegrasyonu |

## Kurulum Sonrası

```bash
# Durum kontrolü
./rspamd_autolearn.sh --status

# Rspamd logları
tail -f /var/log/rspamd/rspamd.log

# Manuel spam öğretme
rspamc learn_spam /path/to/spam.eml

# Manuel ham öğretme
rspamc learn_ham /path/to/ham.eml
```

## Lisans

MIT
