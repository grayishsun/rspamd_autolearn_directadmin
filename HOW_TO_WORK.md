# Rspamd Otomatik Öğrenme — Teknik Detaylar

> Bu belge `rspamd_autolearn.sh` scriptinin tam olarak ne yaptığını,
> Rspamd'ın nasıl çalıştığını ve Bayes öğrenme sisteminin nasıl işlediğini
> teknik düzeyde açıklamaktadır.

---

## İçindekiler

1. [Genel Mimari](#1-genel-mimari)
2. [Bir E-posta Sunucuya Geldiğinde Ne Olur?](#2-bir-e-posta-sunucuya-geldiğinde-ne-olur)
3. [Rspamd Nasıl Çalışır?](#3-rspamd-nasıl-çalışır)
4. [Skor Sistemi](#4-skor-sistemi)
5. [Bayes Öğrenme Nasıl Çalışır?](#5-bayes-öğrenme-nasıl-çalışır)
6. [Otomatik Öğrenme Yöntemleri](#6-otomatik-öğrenme-yöntemleri)
7. [IMAP Sieve Öğrenmesi](#7-imap-sieve-öğrenmesi)
8. [Script Ne Yapar — Adım Adım](#8-script-ne-yapar--adım-adım)
9. [Script Tarafından Oluşturulan Dosyalar](#9-script-tarafından-oluşturulan-dosyalar)
10. [Controller Worker ve Bağlantı Yapısı](#10-controller-worker-ve-bağlantı-yapısı)
11. [Redis'in Rolü](#11-redisin-rolü)
12. [DirectAdmin Entegrasyonu](#12-directadmin-entegrasyonu)
13. [Olası Hatalar ve Çözümleri](#13-olası-hatalar-ve-çözümleri)

---

## 1. Genel Mimari

```
İnternet
    │
    ▼
[Exim MTA]  ←─── Gelen e-posta
    │
    │  milter protokolü (port 11332)
    ▼
[Rspamd]  ←─── Her e-postayı tarar ve skor hesaplar
    │
    ├── Skor < 4.0   → Temiz, kabul et
    ├── Skor 4–6     → Şüpheli, geçici reddet (greylist)
    ├── Skor 6–15    → Spam, başlığa işaret ekle
    └── Skor > 15    → Kesin spam, tamamen reddet
    │
    ▼
[Redis]  ←─── Bayes istatistikleri burada saklanır
    │
    ▼
[Dovecot IMAP]  ←─── Kullanıcı maili Junk/Spam klasörüne taşıyınca
    │                  Sieve scripti otomatik rspamc learn_spam çağırır
    ▼
[Bayes Veritabanı]  ←─── Zamanla öğrenir, daha akıllı hale gelir
```

---

## 2. Bir E-posta Sunucuya Geldiğinde Ne Olur?

```
Gönderici → Exim → Rspamd → Karar → Kullanıcı Posta Kutusu
```

### Adım Adım:

**1. Exim e-postayı alır**
Exim, gelen bağlantıyı kabul eder ve e-postayı Rspamd'a iletir.

**2. Rspamd paralel olarak onlarca kural çalıştırır**

Her kural bir puan ekler veya çıkarır:

| Kural | Örnek Puan | Açıklama |
|---|---|---|
| `R_SPF_ALLOW` | -0.5 | SPF kaydı geçerli → güvenilir |
| `R_DKIM_ALLOW` | -0.2 | DKIM imzası geçerli → güvenilir |
| `RCVD_IN_SBL` | +8.0 | Spamhaus kara listesinde |
| `BAYES_SPAM` | +5.0 | Bayes %95 spam diyor |
| `MIME_BAD_ATTACHMENT` | +4.0 | Şüpheli ek dosya |
| `URIBL_BLACK` | +6.0 | Linkte kara listedeki domain |

**3. Toplam skor hesaplanır**

Tüm kuralların puanları toplanır. Örnek:
```
SPF geçerli:     -0.5
DKIM geçerli:    -0.2
Spamhaus:        +8.0
Bayes spam:      +5.0
Şüpheli link:    +4.0
─────────────────────
Toplam:          16.3  → REDDET
```

**4. Eşiğe göre aksiyon alınır**

Rspamd skoru Exim'e bildirir, Exim karara göre davranır.

---

## 3. Rspamd Nasıl Çalışır?

Rspamd birden fazla **worker** (işçi süreç) çalıştırır:

```
rspamd ana süreç
├── normal worker      (port 11333) → E-posta tarama
├── controller worker  (port 11334 + socket) → Yönetim, istatistik
├── proxy worker       (socket) → Exim milter entegrasyonu
└── fuzzy worker       → Bulanık hash karşılaştırma
```

### Normal Worker (Tarama)
Exim her e-postayı buraya gönderir. Worker tüm kuralları çalıştırır ve sonucu döner.

### Controller Worker (Yönetim)
`rspamc stat`, `rspamc learn_spam` gibi komutlar buraya bağlanır.
DirectAdmin GUI de buraya socket üzerinden bağlanır.

Script her iki bağlantı yolunu da aktif eder:
- **Socket** → DirectAdmin GUI için (`/var/run/rspamd/rspamd_controller.sock`)
- **TCP** → Komut satırı araçları için (`localhost:11334`)

---

## 4. Skor Sistemi

Script kurulumda 3 profil sunar. Profillerin skor karşılaştırması:

```
Skor:    0    0.5   3.0   4.0   5.0   6.0   8.0   12.0  15.0  20.0
         │     │     │     │     │     │     │      │     │     │
Kurumsal:│←ham→│     │←gl→ │     │←hdr→│←sp→ │      │←rej→│     │
Genel:   │←ham─────→│     │←gl──────→ │←sp──────────────→│     │
Toleranslı│←ham────────────────────────────→│←gl──────────────→│←rej→
```

- **ham**: Bu skorun altı → kesinlikle temiz, Bayes'e ham öğret
- **gl**: Greylisting başlangıcı → geçici reddet
- **hdr**: Header ekleme → `[SPAM]` işareti koy
- **sp**: Spam öğrenme → Bayes'e spam kaydet
- **rej**: Reddetme → e-postayı tamamen reddet

### Profil Skor Tablosu

| Eşik | Kurumsal | Genel | Toleranslı |
|---|---|---|---|
| Ham öğrenme | 0.5 | 0.5 | 1.0 |
| Greylisting | 3.0 | 4.0 | 6.0 |
| Header ekle | 5.0 | 6.0 | 8.0 |
| Spam öğrenme | 5.0 | 6.0 | 8.0 |
| Reddetme | 12.0 | 15.0 | 20.0 |
| Min öğrenme | 100 | 200 | 300 |

---

## 5. Bayes Öğrenme Nasıl Çalışır?

Bayes filtresi istatistiksel bir yöntemdir. E-postalardaki kelime ve token
örüntülerine bakarak spam olasılığı hesaplar.

### Tokenizasyon (OSB algoritması)

Rspamd her e-postayı token'lara böler:

```
"Tebrikler! 1000 TL kazandınız. Hemen tıklayın!"
     ↓
Token'lar: ["tebrikler", "1000", "tl", "kazandınız",
            "hemen", "tıklayın", "tebrikler+1000",
            "1000+tl", "tl+kazandınız", ...]
```

**OSB (Orthogonal Sparse Bigrams):** Sadece yan yana kelimeleri değil,
aralarında boşluk olan ikilileri de token olarak kullanır. Bu sayede
kelime sırasına duyarlı ve daha güçlü bir analiz yapılır.

### Öğrenme Süreci

```
Spam e-posta gelir
    ↓
"tıklayın" kelimesi → spam sayacı: 47, ham sayacı: 2
"kazandınız" kelimesi → spam sayacı: 93, ham sayacı: 1
    ↓
P(spam | bu kelimeler) = yüksek olasılık
    ↓
BAYES_SPAM sembolü tetiklenir → +5.0 puan
```

### Minimum Öğrenme Sayısı

Bayes, `min_learns` sayısına ulaşmadan aktif olmaz. Bu bir güvenlik
önlemidir — az örnekle yanlış kararlar verilmesini engeller.

```
min_learns = 200 → 200 spam + 200 ham öğrenilmeden Bayes devreye girmez
```

### Per-User Bayes

`per_user = true` ayarıyla her kullanıcı kendi Bayes modelini oluşturur.
Bir kullanıcının bülten aboneliği, diğeri için spam sayılmaz.

---

## 6. Otomatik Öğrenme Yöntemleri

Script üç katmanlı otomatik öğrenme kurar:

### Katman 1: Skor Tabanlı Otomatik Öğrenme

`classifier-bayes.conf` tarafından yönetilir:

```
Her e-posta tarandıktan sonra:
  Skor < 0.5  → rspamd otomatik olarak learn_ham çağırır
  Skor > 6.0  → rspamd otomatik olarak learn_spam çağırır
```

Bu öğrenme **insan müdahalesi olmadan** gerçekleşir.

### Katman 2: Sembol Tabanlı Öğrenme

`autolearn.conf` tarafından yönetilir. Skora bakmaksızın belirli
semboller tetiklenince öğrenir:

```
RCVD_IN_XBL tetiklenirse → %100 spam olarak öğren
R_SPF_ALLOW + R_DKIM_ALLOW → %100 ham olarak öğren
```

Bu katman çok güvenilir sinyallere dayanır, hata payı düşüktür.

### Katman 3: IMAP Klasör Öğrenmesi (Sieve)

Kullanıcı davranışına dayalı öğrenme. En değerli öğrenme biçimidir
çünkü gerçek insan kararı içerir.

---

## 7. IMAP Sieve Öğrenmesi

### Sistem Nasıl Çalışır?

```
Kullanıcı Outlook/Thunderbird/Webmail açar
    │
    │ E-postayı Junk klasörüne sürükler
    │
    ▼
Dovecot IMAP sunucusu bu hareketi algılar
    │
    │ IMAPSieve kuralı tetiklenir
    │
    ▼
learn_spam.sieve scripti çalışır
    │
    │ pipe :copy "rspamc" ["learn_spam"]
    │
    ▼
rspamc learn_spam komutu çalışır
    │
    ▼
Redis'teki Bayes veritabanı güncellenir
    │
    ▼
Bir sonraki benzer e-posta daha yüksek skor alır
```

### Sieve Script Anatomisi

```sieve
require ["vnd.dovecot.pipe", "copy", "imapsieve", "environment", "variables"];
```
Gerekli Sieve eklentilerini yükler:
- `vnd.dovecot.pipe` → Harici program çalıştırma (rspamc)
- `imapsieve` → IMAP olaylarını dinleme
- `environment` → Ortam değişkenlerine erişim
- `variables` → Değişken tanımlama

```sieve
if environment :matches "imap.mailbox" "*" { set "mailbox" "${1}"; }
```
Mail hangi klasöre taşındıysa o klasörün adını `mailbox` değişkenine atar.

```sieve
if string "${mailbox}" "Junk"  { pipe :copy "rspamc" ["learn_spam"]; }
```
Klasör adı "Junk" ise e-postayı `rspamc learn_spam` komutuna pipe eder.
`:copy` parametresi e-postanın silinmeden iletileceği anlamına gelir.

### Dovecot IMAPSieve Konfigürasyonu

`90-imapsieve-rspamd.conf` dosyası üç kural tanımlar:

```
imapsieve_mailbox1: Junk klasörü → learn_spam
imapsieve_mailbox2: Spam klasörü → learn_spam
imapsieve_mailbox3: INBOX        → learn_ham (spam'den çıkarınca)
```

INBOX kuralı önemlidir: Kullanıcı yanlışlıkla spam işaretlenen bir
e-postayı Inbox'a geri taşıdığında, sistem bunu ham olarak öğrenir
ve gelecekte benzer e-postaları spam saymaz.

### Gerekli Dovecot Eklentileri

`vnd.dovecot.pipe` komutunun çalışması için iki eklenti gereklidir:

- **imap_sieve** → IMAP protokol katmanında Sieve desteği
  (`imap_mail_plugins.conf`'a eklenir)
- **sieve_extprograms** → Harici program çalıştırma desteği
  (`91-sieve-extprograms-rspamd.conf` ile eklenir)

---

## 8. Script Ne Yapar — Adım Adım

Script çalıştırıldığında şu sırayla ilerler:

### 1. Ön Kontroller
```
check_root()    → Root yetkisi var mı?
check_rspamd()  → Rspamd kurulu mu?
```

### 2. Profil Seçimi
Kullanıcıdan 4 seçenekten birini alır:
- Kurumsal / Şirket
- Genel Amaçlı (varsayılan)
- Kişisel / Toleranslı
- Manuel (her değeri elle gir)

### 3. Yedekleme
```
backup_configs() → Mevcut config dosyalarını /etc/rspamd/backups/TARIH/ altına kopyalar
```
Her çalıştırmada yeni bir yedek dizini oluşturulur. Eski yedekler silinmez.

### 4. Controller Worker Kontrolü
```
check_and_fix_controller()
  ├── Socket var mı?    (/var/run/rspamd/rspamd_controller.sock)
  ├── TCP port açık mı? (localhost:11334)
  └── İkisi de yoksa → worker-controller.inc yazar, her ikisini aktif eder
```

**Kritik:** Socket silinmez. DirectAdmin GUI socket üzerinden çalışır.
TCP port sadece eklenir, socket korunur.

### 5. Config Dosyalarını Yazar

```
write_classifier_bayes()  → /etc/rspamd/local.d/classifier-bayes.conf
write_actions()           → /etc/rspamd/local.d/actions.conf
write_milter_headers()    → /etc/rspamd/local.d/milter_headers.conf
write_autolearn_extra()   → /etc/rspamd/local.d/autolearn.conf
```

### 6. Redis Kontrolü
```
check_redis()
  ├── redis.conf dosyasından gerçek socket/host yolunu oku
  ├── Socket üzerinden bağlanmayı dene
  └── Başarısız → TCP üzerinden dene
```

### 7. IMAP Sieve Kurulumu
```
write_imap_sieve()
  │
  ├── sievec kurulu mu?
  │     Hayır → install_pigeonhole_custombuild()
  │
  ├── check_pigeonhole_capabilities()
  │   (vnd.dovecot.pipe + imapsieve test et)
  │     Başarısız → is_directadmin()?
  │                   Evet → fix_dovecot_sieve_plugins()
  │                            ├── imap_mail_plugins.conf'a imap_sieve ekle
  │                            └── 91-sieve-extprograms-rspamd.conf yaz
  │                          Hâlâ başarısız → install_pigeonhole_custombuild()
  │
  ├── learn_spam.sieve yaz
  ├── learn_ham.sieve yaz
  ├── sievec ile derle (hata varsa detaylı göster)
  ├── 90-imapsieve-rspamd.conf yaz
  └── Dovecot restart
```

### 8. Config Test ve Restart
```
apply_and_restart()
  ├── rspamadm configtest → başarısız olursa restart YOK
  ├── systemctl restart rspamd
  └── Socket ve TCP port doğrulaması
```

---

## 9. Script Tarafından Oluşturulan Dosyalar

### Rspamd Config Dosyaları

| Dosya | Amaç |
|---|---|
| `/etc/rspamd/local.d/classifier-bayes.conf` | Bayes sınıflandırıcı ayarları |
| `/etc/rspamd/local.d/actions.conf` | Skor eşikleri ve aksiyonlar |
| `/etc/rspamd/local.d/milter_headers.conf` | E-posta başlık işaretleme |
| `/etc/rspamd/local.d/autolearn.conf` | Sembol tabanlı öğrenme kuralları |
| `/etc/rspamd/local.d/worker-controller.inc` | Controller worker bağlantı ayarları |

### Dovecot Config Dosyaları

| Dosya | Amaç |
|---|---|
| `/etc/dovecot/sieve/learn_spam.sieve` | Spam öğrenme Sieve scripti |
| `/etc/dovecot/sieve/learn_ham.sieve` | Ham öğrenme Sieve scripti |
| `/etc/dovecot/conf.d/90-imapsieve-rspamd.conf` | IMAPSieve kural tanımları |
| `/etc/dovecot/conf.d/91-sieve-extprograms-rspamd.conf` | Pipe eklenti desteği |

### Yedek Dizini

```
/etc/rspamd/backups/
└── 20240315_143022/    ← Her çalıştırmada yeni dizin
    ├── classifier-bayes.conf
    ├── actions.conf
    └── ...
```

---

## 10. Controller Worker ve Bağlantı Yapısı

Rspamd controller worker iki farklı kanaldan dinler:

```
/var/run/rspamd/rspamd_controller.sock  ← DirectAdmin GUI / Nginx
localhost:11334                          ← rspamc komut satırı araçları
```

### Neden İkisi Birden?

DirectAdmin, Rspamd Web UI'sını Nginx üzerinden proxy eder ve
Unix socket kullanır. Eğer sadece TCP port bırakılırsa GUI çöker (HTTP 502).

Eğer sadece socket bırakılırsa `rspamc stat` gibi komutlar varsayılan
olarak TCP'ye bağlanmaya çalışır ve "Connection refused" hatası verir.

```bash
# Script rspamc komutlarını her zaman socket üzerinden çalıştırır:
rspamc --connect /var/run/rspamd/rspamd_controller.sock stat
```

---

## 11. Redis'in Rolü

Redis, Rspamd'ın belleğidir. Tüm Bayes istatistikleri burada tutulur.

```
Redis veri yapısı (örnek):
  rspamd:bayes:KULLANICI@DOMAIN:spam:TOKEN → 47   (bu token spam'de 47 kez görüldü)
  rspamd:bayes:KULLANICI@DOMAIN:ham:TOKEN  → 2    (temiz e-postada 2 kez görüldü)
```

`per_user = true` ayarı sayesinde her kullanıcının kendi namespace'i vardır.
Bu veriler Redis'te kalıcı olarak saklanır, Rspamd restart olsa bile silinmez.

Script, Redis bağlantısını `/etc/rspamd/local.d/redis.conf` dosyasından
okuyarak doğrular. Sabit bir yol kullanmak yerine gerçek konfigürasyonu
okur. Bu sayede farklı sunuculardaki farklı Redis konumları otomatik
olarak algılanır.

---

## 12. DirectAdmin Entegrasyonu

Script, DirectAdmin sunucularını otomatik algılar:

```bash
is_directadmin() {
    [[ -f "/usr/local/directadmin/custombuild/build" ]]
}
```

Bu dosya varsa sunucunun DirectAdmin ile yönetildiği anlaşılır.

### DirectAdmin'e Özel Davranışlar

**Pigeonhole eklenti sorunu algılandığında:**
DirectAdmin sunucularda Pigeonhole kurulu olsa bile `imap_sieve` ve
`sieve_extprograms` eklentileri config'e otomatik eklenmeyebilir.
Script bunu algılayıp düzeltir:

1. `/etc/dovecot/conf/imap_mail_plugins.conf` → `imap_sieve` eklenir
2. `/etc/dovecot/conf.d/91-sieve-extprograms-rspamd.conf` → oluşturulur

Bu DirectAdmin'e özgü bir yapı olduğu için önce bu yol denenir,
başarısız olursa CustomBuild ile tam yeniden kurulum yapılır.

**Pigeonhole yoksa CustomBuild ile kurulum:**
```bash
./build set pigeonhole yes
./build pigeonhole
./build dovecot_conf
./build dovecot
```

---

## 13. Olası Hatalar ve Çözümleri

### "Connection refused" — rspamc stat

Controller TCP portu kapalı. Script `--status` ile durumu kontrol edin
veya tekrar çalıştırın. Script portu otomatik açacaktır.

### "vnd.dovecot.pipe unknown capability"

`sieve_extprograms` eklentisi yüklü değil. Script bunu otomatik düzeltir.
Manuel düzeltme:
```bash
cat >> /etc/dovecot/conf.d/91-sieve-extprograms-rspamd.conf << 'EOF'
plugin {
  sieve_plugins = sieve_imapsieve sieve_extprograms
  sieve_global_extensions = +vnd.dovecot.pipe +vnd.dovecot.environment
}
EOF
systemctl restart dovecot
```

### "Redis bağlanılamadı"

Redis servisi durmuş veya socket yolu yanlış. Kontrol:
```bash
systemctl status redis
cat /etc/rspamd/local.d/redis.conf   # gerçek yolu görün
redis-cli -s /var/lib/rspamd/.redis/redis.sock ping
```

### "Config testi BAŞARISIZ"

Rspamd config sözdizimi hatası. `/tmp/rspamd_test.log` dosyasına bakın.
Yedekten geri dönmek için:
```bash
cp /etc/rspamd/backups/TARIH/* /etc/rspamd/local.d/
systemctl restart rspamd
```

### "HTTP 502" — DirectAdmin Rspamd GUI

Controller socket silinmiş. `worker-controller.inc` dosyasında
socket satırının mevcut olduğunu doğrulayın:
```
bind_socket = "/var/run/rspamd/rspamd_controller.sock mode=0600 owner=_rspamd";
```
