#!/bin/bash
# =============================================================================
# block_mail.sh — Rspamd Domain Bazlı Mail Engelleme Scripti
# =============================================================================
# Kullanım:
#   ./block_mail.sh -d <domain>     → Domain'i engelle (wildcard dahil)
#   ./block_mail.sh -a <domain>     → Domain engelini kaldır
#   ./block_mail.sh -l / --list     → Engelli domainleri listele
#   ./block_mail.sh --flush         → Tüm engelleri temizle
#   ./block_mail.sh --help          → Yardım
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
MAP_FILE="/etc/rspamd/local.d/local_domain_blocklist.map"
MULTIMAP_CONF="/etc/rspamd/local.d/multimap.conf"
LOG_FILE="/var/log/rspamd/domain_blocklist.log"

# --- Sabitler ---
BLOCK_MARKER_START="# >>> BLOCKED_DOMAIN — block_mail.sh tarafından yönetilir"
BLOCK_MARKER_END="# <<< BLOCKED_DOMAIN sonu"

# =============================================================================
# YARDIMCI FONKSİYONLAR
# =============================================================================

log()     { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE" 2>/dev/null; }
info()    { echo -e "${CYAN}[INFO]${NC}    $1"; }
success() { echo -e "${GREEN}[OK]${NC}      $1"; }
warn()    { echo -e "${YELLOW}[UYARI]${NC}  $1"; }
error()   { echo -e "${RED}[HATA]${NC}   $1"; }
step()    { echo -e "\n${BOLD}${BLUE}▶ $1${NC}"; echo "$(printf '─%.0s' {1..55})"; }

# =============================================================================
# ÖN KONTROLLER
# =============================================================================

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
    if ! systemctl is-active --quiet rspamd 2>/dev/null; then
        error "Rspamd servisi çalışmıyor."
        echo -e "  → ${DIM}systemctl start rspamd${NC}"
        exit 1
    fi
}

# =============================================================================
# DOMAIN FORMAT DOĞRULAMA
# =============================================================================

validate_domain() {
    local domain="$1"
    # Basit domain format kontrolü: en az bir nokta, geçerli karakterler
    if [[ ! "$domain" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$ ]]; then
        error "Geçersiz domain formatı: $domain"
        echo -e "  ${DIM}Örnek: capturesoul.com, spam-domain.net${NC}"
        exit 1
    fi
}

# =============================================================================
# RSPAMD MULTIMAP KURULUMU (İlk çalıştırmada otomatik)
# =============================================================================

ensure_setup() {
    local needs_reload=false

    # 1. Log dizini
    mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null

    # 2. Map dosyası yoksa oluştur
    if [[ ! -f "$MAP_FILE" ]]; then
        touch "$MAP_FILE"
        chmod 644 "$MAP_FILE"
        success "Blocklist map dosyası oluşturuldu: $MAP_FILE"
        log "MAP OLUŞTURULDU: $MAP_FILE"
    fi

    # 3. Multimap konfigürasyonu — BLOCKED_DOMAIN kuralı var mı?
    if [[ ! -f "$MULTIMAP_CONF" ]] || ! grep -q "BLOCKED_DOMAIN" "$MULTIMAP_CONF" 2>/dev/null; then
        step "Rspamd Multimap Yapılandırılıyor"

        # Dosya yoksa oluştur, varsa sonuna ekle
        if [[ ! -f "$MULTIMAP_CONF" ]]; then
            cat > "$MULTIMAP_CONF" << 'EOF'
# ================================================================
# multimap.conf — Rspamd Multimap Kuralları
# ================================================================

EOF
        else
            echo "" >> "$MULTIMAP_CONF"
        fi

        cat >> "$MULTIMAP_CONF" << EOF
${BLOCK_MARKER_START}
BLOCKED_DOMAIN {
    type = "from";
    filter = "email:domain";
    map = "${MAP_FILE}";
    action = "reject";
    message = "Mail from this domain is not accepted.";
    description = "Engellenen domain listesi (block_mail.sh)";
}
${BLOCK_MARKER_END}
EOF

        success "BLOCKED_DOMAIN kuralı multimap.conf'a eklendi"
        log "MULTIMAP KURULUMU: BLOCKED_DOMAIN kuralı eklendi"

        # Config test
        info "Yapılandırma test ediliyor..."
        if rspamadm configtest > /tmp/rspamd_block_test.log 2>&1; then
            success "Config testi başarılı ✓"
            needs_reload=true
        else
            error "Config testi BAŞARISIZ!"
            cat /tmp/rspamd_block_test.log
            error "multimap.conf geri alınıyor..."
            # BLOCKED_DOMAIN bloğunu geri al
            sed -i "/${BLOCK_MARKER_START}/,/${BLOCK_MARKER_END}/d" "$MULTIMAP_CONF"
            exit 1
        fi
    fi

    # 4. Gerekirse reload
    if $needs_reload; then
        reload_rspamd
    fi
}

# =============================================================================
# RSPAMD RELOAD
# =============================================================================

reload_rspamd() {
    if systemctl reload rspamd 2>/dev/null; then
        success "Rspamd yeniden yüklendi (reload)"
        log "RSPAMD RELOAD"
    else
        warn "Reload başarısız, restart deneniyor..."
        if systemctl restart rspamd 2>/dev/null; then
            success "Rspamd yeniden başlatıldı (restart)"
            log "RSPAMD RESTART (reload başarısız)"
        else
            error "Rspamd yeniden başlatılamadı!"
            echo -e "  → ${DIM}journalctl -u rspamd -n 20${NC}"
        fi
    fi
}

# =============================================================================
# DOMAIN ENGELLE (-d / deny)
# =============================================================================

block_domain() {
    local domain="$1"
    validate_domain "$domain"

    # Küçük harfe çevir
    domain=$(echo "$domain" | tr '[:upper:]' '[:lower:]')

    # Zaten engellenmiş mi?
    if grep -qFx "$domain" "$MAP_FILE" 2>/dev/null; then
        warn "Domain zaten engellenmiş: $domain"
        info "Mevcut engelli domainleri görmek için: ./block_mail.sh -l"
        exit 0
    fi

    step "Domain Engelleniyor"

    # Ana domain + wildcard (alt domainler) ekle
    echo "$domain" >> "$MAP_FILE"
    echo ".$domain" >> "$MAP_FILE"

    success "Engellendi: ${BOLD}$domain${NC}${GREEN} (+ tüm alt domainler)${NC}"
    echo -e "  ${DIM}Ana domain : $domain${NC}"
    echo -e "  ${DIM}Wildcard   : *.$domain${NC}"

    log "ENGELLEME: $domain (+ .$domain)"

    reload_rspamd
}

# =============================================================================
# DOMAIN ENGELİNİ KALDIR (-a / allow)
# =============================================================================

unblock_domain() {
    local domain="$1"
    validate_domain "$domain"

    # Küçük harfe çevir
    domain=$(echo "$domain" | tr '[:upper:]' '[:lower:]')

    # Engelli mi?
    if ! grep -qFx "$domain" "$MAP_FILE" 2>/dev/null; then
        warn "Domain zaten engelli değil: $domain"
        info "Mevcut engelli domainleri görmek için: ./block_mail.sh -l"
        exit 0
    fi

    step "Domain Engeli Kaldırılıyor"

    # Hem ana domain hem wildcard satırını kaldır
    local tmp_file
    tmp_file=$(mktemp)
    grep -vFx "$domain" "$MAP_FILE" | grep -vFx ".$domain" > "$tmp_file"
    mv "$tmp_file" "$MAP_FILE"
    chmod 644 "$MAP_FILE"

    success "Engel kaldırıldı: ${BOLD}$domain${NC}${GREEN} (+ tüm alt domainler)${NC}"

    log "ENGEL KALDIRILDI: $domain (+ .$domain)"

    reload_rspamd
}

# =============================================================================
# TÜM ENGELLERİ TEMİZLE (--flush)
# =============================================================================

flush_blocklist() {
    step "Tüm Engeller Temizleniyor"

    local count
    count=$(grep -cv '^\.' "$MAP_FILE" 2>/dev/null | tr -d ' ')
    # Boş satırları da say
    count=$(grep -cE '^[^.]' "$MAP_FILE" 2>/dev/null || echo "0")

    if [[ "$count" -eq 0 ]]; then
        info "Engelli domain listesi zaten boş."
        exit 0
    fi

    echo -e "  ${YELLOW}${BOLD}$count${NC}${YELLOW} domain engellenmiş durumda.${NC}"
    echo ""
    echo -ne "  ${RED}Tüm engeller kaldırılsın mı?${NC} ${CYAN}[e/H]${NC}: "
    read -r confirm

    if [[ ! "$confirm" =~ ^[Ee]$ ]]; then
        info "İşlem iptal edildi."
        exit 0
    fi

    > "$MAP_FILE"

    success "Tüm engeller temizlendi ($count domain)"
    log "FLUSH: Tüm engeller temizlendi ($count domain)"

    reload_rspamd
}

# =============================================================================
# ENGELLİ DOMAİNLERİ LİSTELE (-l / --list)
# =============================================================================

list_blocked() {
    step "Engelli Domain Listesi"

    if [[ ! -f "$MAP_FILE" ]] || [[ ! -s "$MAP_FILE" ]]; then
        info "Engelli domain yok."
        echo -e "  ${DIM}Domain engellemek için: ./block_mail.sh -d <domain>${NC}"
        exit 0
    fi

    # Sadece ana domainleri göster (nokta ile başlamayanlar)
    local domains
    domains=$(grep -v '^\.' "$MAP_FILE" | sort -u)
    local count
    count=$(echo "$domains" | grep -c '[^[:space:]]')

    echo ""
    echo -e "  ${BOLD}Toplam: $count domain${NC} ${DIM}(wildcard dahil — tüm alt domainler de engelli)${NC}"
    echo ""

    local i=1
    while IFS= read -r domain; do
        [[ -z "$domain" ]] && continue
        printf "  ${RED}✗${NC}  %-3s ${BOLD}%s${NC}  ${DIM}(+ *.%s)${NC}\n" "$i)" "$domain" "$domain"
        ((i++))
    done <<< "$domains"

    echo ""
}

# =============================================================================
# KULLANIM BİLGİSİ (--help)
# =============================================================================

show_help() {
    echo ""
    echo -e "${BOLD}╔══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║       block_mail.sh — Domain Bazlı Mail Engelleme       ║${NC}"
    echo -e "${BOLD}╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "  ${BOLD}Kullanım:${NC}"
    echo ""
    echo -e "    ${GREEN}./block_mail.sh -d <domain>${NC}     Domain'i engelle"
    echo -e "    ${GREEN}./block_mail.sh -a <domain>${NC}     Domain engelini kaldır"
    echo -e "    ${GREEN}./block_mail.sh -l${NC}              Engelli domainleri listele"
    echo -e "    ${GREEN}./block_mail.sh --list${NC}          Engelli domainleri listele"
    echo -e "    ${GREEN}./block_mail.sh --flush${NC}         Tüm engelleri temizle"
    echo -e "    ${GREEN}./block_mail.sh --help${NC}          Bu yardım mesajı"
    echo ""
    echo -e "  ${BOLD}Örnekler:${NC}"
    echo ""
    echo -e "    ${CYAN}# capturesoul.com ve tüm alt domainlerini engelle${NC}"
    echo -e "    ./block_mail.sh -d capturesoul.com"
    echo ""
    echo -e "    ${CYAN}# capturesoul.com engelini kaldır${NC}"
    echo -e "    ./block_mail.sh -a capturesoul.com"
    echo ""
    echo -e "    ${CYAN}# Engelli domainleri listele${NC}"
    echo -e "    ./block_mail.sh -l"
    echo ""
    echo -e "  ${BOLD}Nasıl Çalışır:${NC}"
    echo ""
    echo -e "    ${DIM}• Rspamd multimap modülü kullanılır${NC}"
    echo -e "    ${DIM}• Her engelleme, ana domain + wildcard (alt domainler) olarak eklenir${NC}"
    echo -e "    ${DIM}• Engellenen domainlerden gelen mailler doğrudan reddedilir (reject)${NC}"
    echo -e "    ${DIM}• Değişiklikler sunucu genelinde geçerlidir (tüm kullanıcılar)${NC}"
    echo ""
    echo -e "  ${BOLD}Dosyalar:${NC}"
    echo ""
    echo -e "    ${DIM}Blocklist : $MAP_FILE${NC}"
    echo -e "    ${DIM}Multimap  : $MULTIMAP_CONF${NC}"
    echo -e "    ${DIM}Log       : $LOG_FILE${NC}"
    echo ""
}

# =============================================================================
# ANA PROGRAM
# =============================================================================

main() {
    # Parametre yoksa yardım göster
    if [[ $# -eq 0 ]]; then
        show_help
        exit 0
    fi

    # Yardım her zaman (root gerekmez)
    if [[ "$1" == "--help" || "$1" == "-h" ]]; then
        show_help
        exit 0
    fi

    # Root ve rspamd kontrolü
    check_root
    check_rspamd

    # İlk çalıştırma kurulumu
    ensure_setup

    case "$1" in
        -d)
            if [[ -z "$2" ]]; then
                error "Domain belirtilmedi."
                echo -e "  ${DIM}Kullanım: ./block_mail.sh -d <domain>${NC}"
                exit 1
            fi
            block_domain "$2"
            ;;
        -a)
            if [[ -z "$2" ]]; then
                error "Domain belirtilmedi."
                echo -e "  ${DIM}Kullanım: ./block_mail.sh -a <domain>${NC}"
                exit 1
            fi
            unblock_domain "$2"
            ;;
        -l|--list)
            list_blocked
            ;;
        --flush)
            flush_blocklist
            ;;
        *)
            error "Bilinmeyen parametre: $1"
            echo -e "  ${DIM}Kullanım bilgisi için: ./block_mail.sh --help${NC}"
            exit 1
            ;;
    esac
}

main "$@"
