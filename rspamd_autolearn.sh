#!/bin/bash
# =============================================================================
# rspamd_autolearn.sh — Rspamd Otomatik Öğrenme Kurulum Scripti
# =============================================================================
# Kullanım:
#   ./rspamd_autolearn.sh            → İnteraktif kurulum (profil seç)
#   ./rspamd_autolearn.sh --auto     → Genel Amaçlı profille otomatik kur
#   ./rspamd_autolearn.sh --status   → Mevcut durumu göster
#   ./rspamd_autolearn.sh --reset    → Tüm ayarları sıfırla
# =============================================================================

# --- Renkler ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BLUE='\033[0;34m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

# --- Dosya Yolları ---
LOG_FILE="/var/log/rspamd/autolearn_setup.log"
BACKUP_DIR="/etc/rspamd/backups/$(date '+%Y%m%d_%H%M%S')"

# --- Controller ayarları ---
CONTROLLER_PORT=11334
CONTROLLER_SOCK="/var/run/rspamd/rspamd_controller.sock"
RSPAMC_CONNECT="--connect ${CONTROLLER_SOCK}"

# =============================================================================
# PROFİLLER
# =============================================================================

set_profile_corporate() {
    PROFILE_NAME="Kurumsal / Şirket"
    HAM_THRESHOLD=0.5
    GREYLIST_SCORE=3.0
    ADD_HEADER_SCORE=5.0
    SPAM_THRESHOLD=5.0
    REJECT_SCORE=12.0
    MIN_LEARNS=100
}

set_profile_general() {
    PROFILE_NAME="Genel Amaçlı (Önerilen)"
    HAM_THRESHOLD=0.5
    GREYLIST_SCORE=4.0
    ADD_HEADER_SCORE=6.0
    SPAM_THRESHOLD=6.0
    REJECT_SCORE=15.0
    MIN_LEARNS=200
}

set_profile_tolerant() {
    PROFILE_NAME="Kişisel / Toleranslı"
    HAM_THRESHOLD=1.0
    GREYLIST_SCORE=6.0
    ADD_HEADER_SCORE=8.0
    SPAM_THRESHOLD=8.0
    REJECT_SCORE=20.0
    MIN_LEARNS=300
}

# =============================================================================
# YARDIMCI FONKSİYONLAR
# =============================================================================

log()     { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE" 2>/dev/null; }
info()    { echo -e "${CYAN}[INFO]${NC}    $1"; }
success() { echo -e "${GREEN}[OK]${NC}      $1"; }
warn()    { echo -e "${YELLOW}[UYARI]${NC}  $1"; }
error()   { echo -e "${RED}[HATA]${NC}   $1"; }
step()    { echo -e "\n${BOLD}${BLUE}▶ $1${NC}"; echo "$(printf '─%.0s' {1..55})"; }

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "Bu script root olarak çalıştırılmalıdır."
        exit 1
    fi
}

check_rspamd() {
    if ! command -v rspamd &>/dev/null; then
        error "Rspamd kurulu değil veya PATH'te bulunamadı."
        exit 1
    fi
}

backup_configs() {
    step "Mevcut Ayarlar Yedekleniyor"
    mkdir -p "$BACKUP_DIR"
    local files=(
        "/etc/rspamd/local.d/classifier-bayes.conf"
        "/etc/rspamd/local.d/actions.conf"
        "/etc/rspamd/local.d/milter_headers.conf"
        "/etc/rspamd/local.d/autolearn.conf"
        "/etc/rspamd/local.d/worker-controller.inc"
        "/etc/dovecot/conf.d/90-imapsieve-rspamd.conf"
    )
    local backed=0
    for f in "${files[@]}"; do
        if [[ -f "$f" ]]; then
            cp "$f" "$BACKUP_DIR/"
            ((backed++))
        fi
    done
    [[ $backed -gt 0 ]] \
        && success "$backed dosya yedeklendi → $BACKUP_DIR" \
        || info "Yedeklenecek mevcut dosya yok (ilk kurulum)."
}

# =============================================================================
# rspamc BAĞLANTI YARDIMCISI
# Socket varsa socket üzerinden, yoksa TCP üzerinden bağlan.
# GUI için socket korunur, rspamc komutları socket üzerinden çalışır.
# =============================================================================

rspamc_cmd() {
    if [[ -S "$CONTROLLER_SOCK" ]]; then
        rspamc --connect "$CONTROLLER_SOCK" "$@"
    elif ss -tlnp 2>/dev/null | grep -q ":${CONTROLLER_PORT}"; then
        rspamc --connect "localhost:${CONTROLLER_PORT}" "$@"
    else
        error "Controller'a bağlanılamadı. (Socket: $CONTROLLER_SOCK, Port: $CONTROLLER_PORT)"
        return 1
    fi
}

# =============================================================================
# CONTROLLER WORKER KONTROLÜ VE YAPILANDIRMASI
# Socket'i KORUYARAK TCP portu da ekler.
# DirectAdmin GUI socket üzerinden çalışır, rspamc TCP üzerinden çalışır.
# =============================================================================

check_and_fix_controller() {
    step "Controller Worker Kontrol Ediliyor"

    local sock_ok=false
    local port_ok=false

    [[ -S "$CONTROLLER_SOCK" ]] && sock_ok=true
    ss -tlnp 2>/dev/null | grep -q ":${CONTROLLER_PORT}" && port_ok=true

    if $sock_ok && $port_ok; then
        success "Controller socket ve TCP port zaten aktif ✓"
        return 0
    fi

    if $sock_ok && ! $port_ok; then
        warn "Controller sadece socket üzerinden dinliyor."
        info "TCP port ekleniyor (socket korunuyor)..."
    elif ! $sock_ok && ! $port_ok; then
        warn "Controller worker yapılandırması eksik, oluşturuluyor..."
    fi

    # Socket'i KORU, TCP port'u da EKLE
    cat > /etc/rspamd/local.d/worker-controller.inc << EOF
# ================================================================
# worker-controller.inc
# Oluşturuldu : $(date '+%Y-%m-%d %H:%M:%S')
# rspamd_autolearn.sh tarafından yönetilmektedir.
# ----------------------------------------------------------------
# ÖNEMLI: Her iki bind_socket satırı da aktif olmalıdır.
#   - Socket → DirectAdmin GUI ve Nginx proxy için gerekli
#   - TCP    → rspamc komut satırı araçları için gerekli
# ================================================================

# DirectAdmin GUI / Nginx proxy için (KALDIRILMAMALI)
bind_socket = "/var/run/rspamd/rspamd_controller.sock mode=0600 owner=_rspamd";

# rspamc komut satırı araçları için
bind_socket = "localhost:${CONTROLLER_PORT}";

# Yerel IP'lerden şifresiz erişime izin ver
secure_ip = "127.0.0.1";
secure_ip = "::1";

# Web UI statik dosyaları
static_dir = "/usr/share/rspamd/www";
EOF

    success "worker-controller.inc yazıldı (socket + TCP port)"
    log "worker-controller.inc yazıldı"

    # Config test
    info "Yapılandırma test ediliyor..."
    if rspamadm configtest > /tmp/rspamd_ctrl_test.log 2>&1; then
        success "Config testi başarılı"
    else
        error "Config testi BAŞARISIZ!"
        cat /tmp/rspamd_ctrl_test.log
        exit 1
    fi

    # Restart
    if systemctl restart rspamd 2>/dev/null; then
        sleep 2
        success "Rspamd yeniden başlatıldı"
        log "RSPAMD RESTART: controller düzeltmesi için"

        # Doğrulama
        [[ -S "$CONTROLLER_SOCK" ]] \
            && success "Socket aktif: $CONTROLLER_SOCK ✓" \
            || warn "Socket henüz oluşmadı: $CONTROLLER_SOCK"

        ss -tlnp 2>/dev/null | grep -q ":${CONTROLLER_PORT}" \
            && success "TCP port aktif: localhost:${CONTROLLER_PORT} ✓" \
            || warn "TCP port henüz açılmadı: localhost:${CONTROLLER_PORT}"
    else
        error "Rspamd yeniden başlatılamadı!"
        echo "  → journalctl -u rspamd -n 30"
        exit 1
    fi
}

# =============================================================================
# PROFİL SEÇİM EKRANI
# =============================================================================

show_profile_menu() {
    clear
    echo ""
    echo -e "${BOLD}╔══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║         Rspamd Otomatik Öğrenme — Kurulum Sihirbazı     ║${NC}"
    echo -e "${BOLD}╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "  Sunucunuz için en uygun profili seçin:\n"

    echo -e "  ${BOLD}1) Kurumsal / Şirket${NC}"
    echo -e "     ${DIM}Çok sıkı filtre. Spam kesinlikle geçmesin.${NC}"
    echo -e "     ${DIM}Nadir de olsa temiz bir mail spam sayılabilir.${NC}"
    echo -e "     ${DIM}Banka, finans, e-ticaret ortamları için uygundur.${NC}"
    echo ""
    echo -e "  ${BOLD}2) Genel Amaçlı${NC} ${GREEN}← Önerilen${NC}"
    echo -e "     ${DIM}Dengeli filtre. Çoğu sunucu için idealdir.${NC}"
    echo -e "     ${DIM}Spam büyük ölçüde engellenir, temiz mail kaybı minimumdur.${NC}"
    echo -e "     ${DIM}Hosting, VPS, ortak kullanım sunucuları için uygundur.${NC}"
    echo ""
    echo -e "  ${BOLD}3) Kişisel / Toleranslı${NC}"
    echo -e "     ${DIM}Gevşek filtre. Hiçbir temiz mail kaybolmasın öncelik.${NC}"
    echo -e "     ${DIM}Zaman zaman spam geçebilir, Bayes zamanla öğrenir.${NC}"
    echo -e "     ${DIM}Kişisel mail sunucuları için uygundur.${NC}"
    echo ""
    echo -e "  ${BOLD}4) Gelişmiş — Manuel Ayar${NC}"
    echo -e "     ${DIM}Her değeri kendiniz belirleyin.${NC}"
    echo ""
    echo -ne "  Seçiminiz ${CYAN}[1-4, varsayılan: 2]${NC}: "
    read -r choice
    choice="${choice:-2}"

    case "$choice" in
        1) set_profile_corporate ;;
        2) set_profile_general   ;;
        3) set_profile_tolerant  ;;
        4) manual_setup          ;;
        *)
            warn "Geçersiz seçim. Genel Amaçlı profil kullanılıyor."
            set_profile_general
            ;;
    esac
}

# =============================================================================
# GELİŞMİŞ MANUEL AYAR
# =============================================================================

manual_setup() {
    step "Gelişmiş Manuel Ayar"
    echo ""
    echo -e "  ${DIM}Boş bırakırsanız Genel Amaçlı profil değeri kullanılır.${NC}"
    echo ""

    set_profile_general
    PROFILE_NAME="Manuel"

    ask_manual() {
        local question="$1" default="$2" hint="$3"
        echo -e "  ${BOLD}$question${NC}"
        echo -e "  ${DIM}$hint${NC}"
        echo -ne "  ${CYAN}[varsayılan: $default]${NC}: "
        read -r val
        echo "${val:-$default}"
    }

    HAM_THRESHOLD=$(ask_manual \
        "Temiz mail eşiği" "$HAM_THRESHOLD" \
        "Bu skorun ALTINDA kalan mailler kesinlikle temiz sayılır ve Bayes'e ham olarak öğretilir. (Önerilen: 0.5)")

    GREYLIST_SCORE=$(ask_manual \
        "Greylisting eşiği" "$GREYLIST_SCORE" \
        "Bu skoru geçen mailler geçici reddedilir, gerçek sunucudan tekrar gelmesi beklenir. Spam botlar genellikle tekrar denemez. (Önerilen: 4.0)")

    ADD_HEADER_SCORE=$(ask_manual \
        "Spam işaretleme eşiği" "$ADD_HEADER_SCORE" \
        "Bu skoru geçen maillerin başlığına [SPAM] işareti eklenir, posta kutusuna düşer ama işaretli gelir. (Önerilen: 6.0)")

    SPAM_THRESHOLD=$(ask_manual \
        "Spam öğrenme eşiği" "$SPAM_THRESHOLD" \
        "Bu skoru geçen mailler Bayes'e otomatik spam olarak kaydedilir. İşaretleme eşiğiyle aynı veya biraz üstü mantıklıdır. (Önerilen: 6.0)")

    REJECT_SCORE=$(ask_manual \
        "Reddetme eşiği" "$REJECT_SCORE" \
        "Bu skoru geçen mailler tamamen reddedilir, sunucuya alınmaz. Çok düşük ayarlanırsa temiz mailler kaybolabilir. (Önerilen: 15.0)")

    MIN_LEARNS=$(ask_manual \
        "Bayes minimum öğrenme sayısı" "$MIN_LEARNS" \
        "Bayes bu kadar mail öğrenmeden aktif olmaz. Az = hızlı aktif ama güvenilmez. (Önerilen: 200)")
}

# =============================================================================
# ONAY EKRANI
# =============================================================================

show_confirmation() {
    echo ""
    step "Uygulanacak Ayarlar — $PROFILE_NAME"
    echo ""
    printf "  %-45s ${GREEN}%s${NC}\n"  "Skor $HAM_THRESHOLD altı    → Temiz mail (ham öğren)"   "✓"
    printf "  %-45s ${YELLOW}%s${NC}\n" "Skor $GREYLIST_SCORE üstü   → Geçici beklet (greylist)"  "⏳"
    printf "  %-45s ${YELLOW}%s${NC}\n" "Skor $ADD_HEADER_SCORE üstü → [SPAM] işareti ekle"       "⚠"
    printf "  %-45s ${CYAN}%s${NC}\n"   "Skor $SPAM_THRESHOLD üstü   → Bayes'e spam öğret"        "🧠"
    printf "  %-45s ${RED}%s${NC}\n"    "Skor $REJECT_SCORE üstü     → Tamamen reddet"            "✗"
    echo ""
    echo -e "  ${DIM}Bayes aktif olması için minimum öğrenme: $MIN_LEARNS mail${NC}"
    echo ""
    echo -ne "  ${YELLOW}Bu ayarlarla kurulum yapılsın mı?${NC} ${CYAN}[E/h]${NC}: "
    read -r confirm
    if [[ "$confirm" =~ ^[Hh]$ ]]; then
        warn "Kurulum iptal edildi."
        exit 0
    fi
}

# =============================================================================
# KONFİGÜRASYON DOSYALARI
# =============================================================================

write_classifier_bayes() {
    step "Bayes Sınıflandırıcı Yapılandırılıyor"
    cat > /etc/rspamd/local.d/classifier-bayes.conf << EOF
# ================================================================
# classifier-bayes.conf
# Profil      : $PROFILE_NAME
# Oluşturuldu : $(date '+%Y-%m-%d %H:%M:%S')
# ================================================================

autolearn                = true;
autolearn_spam_threshold = $SPAM_THRESHOLD;
autolearn_ham_threshold  = $HAM_THRESHOLD;
min_learns               = $MIN_LEARNS;
backend                  = "redis";
per_user                 = true;
tokenizer                = "osb";
max_word_hits            = 10;
EOF
    success "classifier-bayes.conf yazıldı"
    log "classifier-bayes.conf | Profil: $PROFILE_NAME"
}

write_actions() {
    step "Aksiyon Eşikleri Yapılandırılıyor"
    cat > /etc/rspamd/local.d/actions.conf << EOF
# ================================================================
# actions.conf
# Profil      : $PROFILE_NAME
# Oluşturuldu : $(date '+%Y-%m-%d %H:%M:%S')
# ================================================================

add_header  = $ADD_HEADER_SCORE;
greylist    = $GREYLIST_SCORE;
reject      = $REJECT_SCORE;
EOF
    success "actions.conf yazıldı"
    log "actions.conf yazıldı"
}

write_milter_headers() {
    step "Mail Header İşaretleme Yapılandırılıyor"
    cat > /etc/rspamd/local.d/milter_headers.conf << EOF
# ================================================================
# milter_headers.conf
# Oluşturuldu : $(date '+%Y-%m-%d %H:%M:%S')
# ================================================================

use = ["x-spamd-result", "x-rspamd-server", "x-rspamd-queue-id",
       "x-spam-status", "x-spam-level", "authentication-results"];

routines {
  x-spam-level {
    char = "*";
  }
}

extended_spam_headers = true;
EOF
    success "milter_headers.conf yazıldı"
}

write_autolearn_extra() {
    step "Sembol Tabanlı Öğrenme Kuralları Yazılıyor"
    cat > /etc/rspamd/local.d/autolearn.conf << EOF
# ================================================================
# autolearn.conf — Sembol Tabanlı Ek Öğrenme
# Oluşturuldu : $(date '+%Y-%m-%d %H:%M:%S')
# Belirli güvenilir semboller eşleşince skora bakmaksızın öğren.
# ================================================================

autolearn {
  spam_symbols = [
    "RCVD_IN_XBL",       # Spamhaus XBL listesi
    "RCVD_IN_SBL",       # Spamhaus SBL listesi
    "RCVD_IN_MSPIKE_H2", # Kötü itibarli IP
    "URIBL_BLACK"        # Kara listedeki URL
  ];

  ham_symbols = [
    "R_SPF_ALLOW",       # SPF geçerli
    "R_DKIM_ALLOW",      # DKIM imzası geçerli
    "RCVD_IN_DNSWL_HI"  # Güvenilir gönderici listesi
  ];
}
EOF
    success "autolearn.conf yazıldı"
}

# =============================================================================
# PIGEONHOLE KURULUM KONTROLÜ
# =============================================================================

# DirectAdmin kurulumunu algıla
is_directadmin() {
    [[ -f "/usr/local/directadmin/custombuild/build" ]]
}

# DirectAdmin ise imap_mail_plugins.conf ve sieve plugin ayarlarını düzelt.
# Bu adım; sievec kurulu olsa bile vnd.dovecot.pipe / imapsieve hatası
# veren sunucularda gereklidir (imap_sieve ve sieve_extprograms eksik).
fix_dovecot_sieve_plugins() {
    step "Dovecot Sieve Plugin Ayarları Düzeltiliyor"

    local changed=false

    # --- 1. imap_mail_plugins.conf → imap_sieve ekle ---
    local imap_plugins_conf="/etc/dovecot/conf/imap_mail_plugins.conf"
    if [[ -f "$imap_plugins_conf" ]]; then
        if ! grep -q "imap_sieve" "$imap_plugins_conf"; then
            sed -i 's/mail_plugins = \$mail_plugins \(.*\)/mail_plugins = $mail_plugins  imap_sieve/'                 "$imap_plugins_conf"
            # sed başarısız olduysa (örn. satır farklı formattaysa) elle ekle
            if ! grep -q "imap_sieve" "$imap_plugins_conf"; then
                echo 'mail_plugins = $mail_plugins imap_sieve' >> "$imap_plugins_conf"
            fi
            success "imap_sieve → $imap_plugins_conf eklendi"
            changed=true
        else
            info "imap_sieve zaten mevcut: $imap_plugins_conf"
        fi
    else
        warn "imap_mail_plugins.conf bulunamadı: $imap_plugins_conf"
    fi

    # --- 2. sieve_extprograms + sieve_global_extensions ayarları ---
    # vnd.dovecot.pipe komutu için sieve_extprograms plugin gereklidir.
    local sieve_ext_conf="/etc/dovecot/conf.d/91-sieve-extprograms-rspamd.conf"
    if [[ ! -f "$sieve_ext_conf" ]]; then
        cat > "$sieve_ext_conf" << 'EOF'
# ================================================================
# sieve_extprograms — vnd.dovecot.pipe desteği (Rspamd için)
# rspamd_autolearn.sh tarafından oluşturuldu
# ================================================================
plugin {
  sieve_plugins = sieve_imapsieve sieve_extprograms
  sieve_global_extensions = +vnd.dovecot.pipe +vnd.dovecot.environment
}
EOF
        success "sieve_extprograms konfigürasyonu yazıldı: $sieve_ext_conf"
        changed=true
    else
        info "sieve_extprograms konfigürasyonu zaten mevcut"
    fi

    # --- 3. Dovecot restart (sadece değişiklik yapıldıysa) ---
    if $changed; then
        if systemctl restart dovecot 2>/dev/null; then
            success "Dovecot yeniden başlatıldı (sieve plugin düzeltmesi)"
            sleep 1
        else
            warn "Dovecot yeniden başlatılamadı — manuel kontrol edin"
        fi
    fi
}

check_pigeonhole_capabilities() {
    # vnd.dovecot.pipe ve imapsieve eklentilerinin gerçekten yüklü olup olmadığını test et
    local test_sieve=$(mktemp /tmp/test_XXXXXX.sieve)
    cat > "$test_sieve" << 'TSIEVE'
require ["vnd.dovecot.pipe", "imapsieve"];
TSIEVE
    local result=0
    sievec "$test_sieve" &>/dev/null || result=1
    rm -f "$test_sieve" "${test_sieve}c" 2>/dev/null
    return $result
}

install_pigeonhole_custombuild() {
    step "Pigeonhole (Dovecot Sieve) CustomBuild ile Kuruluyor"

    local cb="/usr/local/directadmin/custombuild/build"

    if [[ ! -f "$cb" ]]; then
        warn "CustomBuild bulunamadı: $cb"
        warn "Manuel kurulum için: yum install dovecot-pigeonhole / apt install dovecot-sieve"
        return 1
    fi

    info "CustomBuild ile dovecot yeniden derleniyor (pigeonhole dahil)..."
    info "Bu işlem birkaç dakika sürebilir..."

    # Pigeonhole/sieve desteğini aktif et
    "$cb" set pigeonhole yes 2>/dev/null || true
	
	 # Dovecot conf güncelle
    if "$cb" pigeonhole >> /tmp/pigeonhole_install.log 2>&1; then
        success "pigeonhole yüklendi"
    else
        warn "pigeonhole yükleme başarısız, log: /tmp/pigeonhole_install.log"
    fi

    # Dovecot conf güncelle
    if "$cb" dovecot_conf >> /tmp/pigeonhole_install.log 2>&1; then
        success "dovecot_conf güncellendi"
    else
        warn "dovecot_conf güncellemesi başarısız, log: /tmp/pigeonhole_install.log"
    fi

    # Dovecot yeniden derle/kur
    if "$cb" dovecot >> /tmp/pigeonhole_install.log 2>&1; then
        success "Dovecot yeniden kuruldu (Pigeonhole dahil)"
        systemctl restart dovecot 2>/dev/null
        sleep 2
    else
        error "Dovecot kurulumu başarısız! Log: /tmp/pigeonhole_install.log"
        return 1
    fi

    # Kurulum sonrası tekrar kontrol et
    if command -v sievec &>/dev/null && check_pigeonhole_capabilities; then
        success "Pigeonhole eklentileri aktif ✓"
        return 0
    else
        warn "Pigeonhole kuruldu ama eklentiler hâlâ eksik."
        warn "Log dosyasına bakın: /tmp/pigeonhole_install.log"
        return 1
    fi
}

write_imap_sieve() {
    step "IMAP Klasör Öğrenmesi (Sieve) Yapılandırılıyor"

    # 1. sievec kurulu mu?
    if ! command -v sievec &>/dev/null 2>&1; then
        warn "sievec bulunamadı — Pigeonhole kurulu değil."
        info "DirectAdmin CustomBuild ile kurmayı deniyorum..."
        if ! install_pigeonhole_custombuild; then
            warn "IMAP Sieve öğrenmesi atlandı. Pigeonhole kurulduktan sonra scripti tekrar çalıştırın."
            return 0
        fi
    fi

    # 2. Gerekli eklentiler yüklü mü? (vnd.dovecot.pipe, imapsieve)
    if ! check_pigeonhole_capabilities; then
        warn "sievec kurulu ama gerekli eklentiler eksik (vnd.dovecot.pipe / imapsieve)."

        # DirectAdmin ise önce config düzeltmesini dene (imap_sieve + sieve_extprograms)
        if is_directadmin; then
            info "DirectAdmin algılandı — Dovecot sieve plugin ayarları düzeltiliyor..."
            fix_dovecot_sieve_plugins
            # Düzeltme sonrası tekrar test et
            if check_pigeonhole_capabilities; then
                success "Sieve eklentileri config düzeltmesiyle aktif hale getirildi ✓"
            else
                # Config düzeltmesi yetmedi, CustomBuild ile tam yeniden kur
                warn "Config düzeltmesi yetmedi, CustomBuild ile yeniden kuruluyor..."
                if ! install_pigeonhole_custombuild; then
                    warn "IMAP Sieve öğrenmesi atlandı."
                    warn "Kurulum sonrası tekrar deneyin: ./rspamd_autolearn.sh"
                    return 0
                fi
            fi
        else
            # DirectAdmin değil, doğrudan CustomBuild veya paket dene
            info "CustomBuild ile yeniden kurmayı deniyorum..."
            if ! install_pigeonhole_custombuild; then
                warn "IMAP Sieve öğrenmesi atlandı."
                warn "Kurulum sonrası tekrar deneyin: ./rspamd_autolearn.sh"
                return 0
            fi
        fi
    fi

    success "Sieve eklentileri mevcut ✓"

    local sieve_dir="/etc/dovecot/sieve"
    mkdir -p "$sieve_dir"

    # rspamc tam yolunu bul
    local rspamc_bin
    rspamc_bin=$(which rspamc 2>/dev/null || echo "rspamc")

    cat > "$sieve_dir/learn_spam.sieve" << 'SIEVE'
require ["vnd.dovecot.pipe", "copy", "imapsieve", "environment", "variables"];
if environment :matches "imap.mailbox" "*" { set "mailbox" "${1}"; }
if string "${mailbox}" "Junk"  { pipe :copy "rspamc" ["learn_spam"]; }
if string "${mailbox}" "Spam"  { pipe :copy "rspamc" ["learn_spam"]; }
SIEVE

    cat > "$sieve_dir/learn_ham.sieve" << 'SIEVE'
require ["vnd.dovecot.pipe", "copy", "imapsieve", "environment", "variables"];
if environment :matches "imap.mailbox" "*" { set "mailbox" "${1}"; }
if string "${mailbox}" "INBOX" { pipe :copy "rspamc" ["learn_ham"]; }
SIEVE

    # Derle ve hata varsa göster
    local compile_ok=true
    if ! sievec "$sieve_dir/learn_spam.sieve" 2>/tmp/sieve_err.log; then
        warn "learn_spam.sieve derleme hatası:"
        cat /tmp/sieve_err.log | while read -r l; do warn "  $l"; done
        compile_ok=false
    fi
    if ! sievec "$sieve_dir/learn_ham.sieve" 2>/tmp/sieve_err.log; then
        warn "learn_ham.sieve derleme hatası:"
        cat /tmp/sieve_err.log | while read -r l; do warn "  $l"; done
        compile_ok=false
    fi

    if $compile_ok; then
        success "Sieve scriptleri derlendi ✓"
    else
        warn "Derleme hatası — IMAP Sieve öğrenmesi aktif olmayabilir."
        return 0
    fi

    cat > /etc/dovecot/conf.d/90-imapsieve-rspamd.conf << EOF
# ================================================================
# Dovecot IMAPSieve — Rspamd Entegrasyonu
# Oluşturuldu : $(date '+%Y-%m-%d %H:%M:%S')
# Mail Junk/Spam'e taşınınca  → spam öğren
# Mail INBOX'a taşınınca     → ham öğren
# ================================================================

plugin {
  imapsieve_mailbox1_name   = Junk
  imapsieve_mailbox1_causes = COPY
  imapsieve_mailbox1_before = file:${sieve_dir}/learn_spam.sieve

  imapsieve_mailbox2_name   = Spam
  imapsieve_mailbox2_causes = COPY
  imapsieve_mailbox2_before = file:${sieve_dir}/learn_spam.sieve

  imapsieve_mailbox3_name   = INBOX
  imapsieve_mailbox3_causes = COPY
  imapsieve_mailbox3_before = file:${sieve_dir}/learn_ham.sieve
}

protocol imap {
  mail_plugins = \$mail_plugins imap_sieve
}
EOF
    success "Dovecot IMAPSieve konfigürasyonu yazıldı"

    if systemctl restart dovecot 2>/dev/null; then
        success "Dovecot yeniden başlatıldı"
    else
        warn "Dovecot yeniden başlatılamadı — manuel kontrol edin"
    fi
}

check_redis() {
    step "Redis Bağlantısı Kontrol Ediliyor"

    if ! command -v redis-cli &>/dev/null; then
        warn "redis-cli bulunamadı. Redis kurulu mu?"
        return 0
    fi

    # rspamd redis.conf dosyasından gerçek socket/host yolunu oku
    local redis_conf="/etc/rspamd/local.d/redis.conf"
    local redis_sock=""

    if [[ -f "$redis_conf" ]]; then
        redis_sock=$(grep -E '^\s*servers\s*=' "$redis_conf" | head -1             | sed 's/.*=\s*"//;s/".*//' | tr -d ' ;')
    fi

    # Socket ile dene
    if [[ -n "$redis_sock" && "$redis_sock" == /* ]]; then
        if [[ -S "$redis_sock" ]]; then
            if redis-cli -s "$redis_sock" ping 2>/dev/null | grep -q PONG; then
                success "Redis socket bağlantısı OK → $redis_sock"
                return 0
            else
                warn "Redis socket mevcut ama yanıt vermiyor: $redis_sock"
            fi
        else
            warn "Redis socket dosyası bulunamadı: $redis_sock"
        fi
    fi

    # TCP ile dene
    if redis-cli ping 2>/dev/null | grep -q PONG; then
        success "Redis TCP bağlantısı OK → 127.0.0.1:6379"
        return 0
    fi

    warn "Redis'e bağlanılamadı!"
    [[ -n "$redis_sock" ]] && info "Manuel test : redis-cli -s $redis_sock ping"
    info "Servis durumu: systemctl status redis"
}

# =============================================================================
# CONFIG TEST VE RESTART
# =============================================================================

apply_and_restart() {
    step "Rspamd Yapılandırması Test Ediliyor"
    if rspamadm configtest > /tmp/rspamd_test.log 2>&1; then
        success "Config testi başarılı"
    else
        error "Config testi BAŞARISIZ! Rspamd yeniden başlatılmıyor."
        echo ""
        cat /tmp/rspamd_test.log
        warn "Yedekler: $BACKUP_DIR"
        log "CONFIG TEST BASARISIZ"
        exit 1
    fi

    step "Rspamd Yeniden Başlatılıyor"
    if systemctl restart rspamd 2>/dev/null; then
        sleep 2
        success "Rspamd başarıyla yeniden başlatıldı"
        log "RSPAMD RESTART: BASARILI | Profil: $PROFILE_NAME"

        # Bağlantı doğrulama
        [[ -S "$CONTROLLER_SOCK" ]] \
            && success "Socket aktif: $CONTROLLER_SOCK ✓" \
            || warn "Socket bulunamadı: $CONTROLLER_SOCK"

        ss -tlnp 2>/dev/null | grep -q ":${CONTROLLER_PORT}" \
            && success "TCP port aktif: localhost:${CONTROLLER_PORT} ✓" \
            || warn "TCP port açılmadı: localhost:${CONTROLLER_PORT}"
    else
        error "Rspamd yeniden başlatılamadı! → journalctl -u rspamd -n 30"
        log "RSPAMD RESTART: BASARISIZ"
        exit 1
    fi
}

# =============================================================================
# DURUM
# =============================================================================

show_status() {
    step "Rspamd Otomatik Öğrenme Durumu"
    echo ""

    systemctl is-active rspamd &>/dev/null \
        && echo -e "  Rspamd servisi  : ${GREEN}Çalışıyor ✓${NC}" \
        || echo -e "  Rspamd servisi  : ${RED}Durmuş ✗${NC}"

    # Controller bağlantı durumu
    echo ""
    echo "  Controller Bağlantısı:"
    if [[ -S "$CONTROLLER_SOCK" ]]; then
        echo -e "  ${GREEN}✓${NC} Socket  : $CONTROLLER_SOCK"
    else
        echo -e "  ${RED}✗${NC} Socket  : $CONTROLLER_SOCK ${DIM}(bulunamadı)${NC}"
    fi

    if ss -tlnp 2>/dev/null | grep -q ":${CONTROLLER_PORT}"; then
        echo -e "  ${GREEN}✓${NC} TCP     : localhost:${CONTROLLER_PORT}"
    else
        echo -e "  ${RED}✗${NC} TCP     : localhost:${CONTROLLER_PORT} ${DIM}(kapalı)${NC}"
    fi

    echo ""
    echo "  Konfigürasyon Dosyaları:"
    local files=(
        "/etc/rspamd/local.d/classifier-bayes.conf:Bayes sınıflandırıcı"
        "/etc/rspamd/local.d/actions.conf:Aksiyon eşikleri"
        "/etc/rspamd/local.d/milter_headers.conf:Header işaretleme"
        "/etc/rspamd/local.d/autolearn.conf:Sembol öğrenme"
        "/etc/rspamd/local.d/worker-controller.inc:Controller worker"
        "/etc/dovecot/conf.d/90-imapsieve-rspamd.conf:IMAP Sieve"
    )
    for entry in "${files[@]}"; do
        local path="${entry%%:*}" name="${entry##*:}"
        if [[ -f "$path" ]]; then
            printf "  ${GREEN}✓${NC} %-30s %s\n" "$name" "$path"
        else
            printf "  ${RED}✗${NC} %-30s ${DIM}Kurulmamış${NC}\n" "$name"
        fi
    done

    echo ""
    echo "  Aktif Eşikler:"
    if [[ -f /etc/rspamd/local.d/actions.conf ]]; then
        local reject greylist header
        reject=$(  grep "^reject"     /etc/rspamd/local.d/actions.conf | awk '{print $3}' | tr -d ';')
        greylist=$(grep "^greylist"   /etc/rspamd/local.d/actions.conf | awk '{print $3}' | tr -d ';')
        header=$(  grep "^add_header" /etc/rspamd/local.d/actions.conf | awk '{print $3}' | tr -d ';')
        printf "  %-30s %s\n" "Greylisting eşiği:" "$greylist"
        printf "  %-30s %s\n" "İşaretleme eşiği:"  "$header"
        printf "  %-30s %s\n" "Reddetme eşiği:"    "$reject"
    else
        warn "actions.conf bulunamadı."
    fi

    echo ""
    echo "  Bayes İstatistikleri:"
    local stat_out
    if stat_out=$(rspamc_cmd stat 2>/dev/null); then
        echo "$stat_out" | grep -iE "learned|spam|ham|total messages" \
            | while read -r line; do echo "  → $line"; done
    else
        warn "İstatistik alınamadı."
        info "Manuel denemek için: rspamc --connect $CONTROLLER_SOCK stat"
    fi
    echo ""
}

# =============================================================================
# SIFIRLA
# =============================================================================

reset_configs() {
    step "Konfigürasyonlar Sıfırlanıyor"
    warn "Bu işlem tüm otomatik öğrenme ayarlarını silecek!"
    echo -ne "  ${YELLOW}Emin misiniz?${NC} ${CYAN}[e/H]${NC}: "
    read -r confirm
    [[ ! "$confirm" =~ ^[Ee]$ ]] && { info "İptal edildi."; exit 0; }

    backup_configs

    local files=(
        "/etc/rspamd/local.d/classifier-bayes.conf"
        "/etc/rspamd/local.d/actions.conf"
        "/etc/rspamd/local.d/milter_headers.conf"
        "/etc/rspamd/local.d/autolearn.conf"
        "/etc/rspamd/local.d/worker-controller.inc"
        "/etc/dovecot/conf.d/90-imapsieve-rspamd.conf"
    )
    for f in "${files[@]}"; do
        [[ -f "$f" ]] && rm -f "$f" && warn "Silindi: $f"
    done

    systemctl restart rspamd 2>/dev/null && success "Rspamd yeniden başlatıldı"
    success "Sıfırlama tamamlandı. Yedekler: $BACKUP_DIR"
}

# =============================================================================
# KULLANIM
# =============================================================================

usage() {
    echo -e "${BOLD}Rspamd Otomatik Öğrenme Kurulum Scripti${NC}"
    echo ""
    echo "Kullanım:"
    echo "  ./rspamd_autolearn.sh           Profil seçerek interaktif kurulum"
    echo "  ./rspamd_autolearn.sh --auto    Genel Amaçlı profille otomatik kur"
    echo "  ./rspamd_autolearn.sh --status  Mevcut ayarları ve durumu göster"
    echo "  ./rspamd_autolearn.sh --reset   Tüm ayarları sıfırla"
    echo ""
    echo "Kurulum sonrası:"
    echo "  rspamc --connect $CONTROLLER_SOCK stat"
    echo "  rspamc --connect $CONTROLLER_SOCK learn_spam /path/to.eml"
    echo "  rspamc --connect $CONTROLLER_SOCK learn_ham  /path/to.eml"
    echo "  tail -f /var/log/rspamd/rspamd.log"
}

# =============================================================================
# ANA AKIŞ
# =============================================================================

check_root
check_rspamd

case "${1:-}" in
    --auto|-a)
        set_profile_general
        backup_configs
        check_and_fix_controller
        write_classifier_bayes
        write_actions
        write_milter_headers
        write_autolearn_extra
        check_redis
        write_imap_sieve
        apply_and_restart
        echo ""
        echo -e "${BOLD}${GREEN}━━━ Kurulum Tamamlandı! (Genel Amaçlı Profil) ━━━${NC}"
        echo ""
        echo "  Durum : ./rspamd_autolearn.sh --status"
        echo "  Log   : tail -f /var/log/rspamd/rspamd.log"
        echo ""
        log "KURULUM TAMAMLANDI (--auto, Genel Amaçlı)"
        ;;
    --status|-s)
        show_status
        ;;
    --reset|-r)
        reset_configs
        ;;
    --help|-h)
        usage
        ;;
    "")
        show_profile_menu
        show_confirmation
        backup_configs
        check_and_fix_controller
        write_classifier_bayes
        write_actions
        write_milter_headers
        write_autolearn_extra
        check_redis
        write_imap_sieve
        apply_and_restart
        echo ""
        echo -e "${BOLD}${GREEN}━━━ Kurulum Tamamlandı! ━━━${NC}"
        echo ""
        echo "  Profil  : $PROFILE_NAME"
        echo "  Durum   : ./rspamd_autolearn.sh --status"
        echo "  Log     : tail -f /var/log/rspamd/rspamd.log"
        echo ""
        log "KURULUM TAMAMLANDI (interaktif, $PROFILE_NAME)"
        ;;
    *)
        error "Bilinmeyen parametre: $1"
        usage
        exit 1
        ;;
esac
