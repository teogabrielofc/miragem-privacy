#!/bin/sh
# privacy.sh - agente root do app Miragem Privacy (Dumb TV) para Roku OS 15.x (H536X).
#
# Uso na TV (uid=0, root+superroot ativos, via SSH/legado ou /api/tweaks/run):
#   sh <privacy.sh> status|apply|restore
#   sh <privacy.sh> linkdb-apply|linkdb-restore|linkdb-status   (teste/diagnostico)
# Pelo app (POST /api/tweaks/run), o app prefixa "MODE=status|apply|restore".
#
# O que faz (firewall/hosts/DNS em RAM/sessao; LinkDB persistente no NVRAM real):
#   - DNS/hosts (sessao/RAM): monta (bind) um /etc/hosts tmpfs e o /etc/hosts
#     do chroot do dnsmasq com os dominios de ACR/telemetria/log/ads/voz/update
#     apontando para 127.0.0.2 / ::1; SIGHUP no dnsmasq recarrega hosts/cache.
#   - Firewall (sessao/RAM): cadeia MIRAGEM_PRIVACY (IPv4+IPv6) em OUTPUT que
#     rejeita payloads contendo os hostnames (SNI/Host TCP 80/443 e QUIC UDP
#     443), liberando loopback/LAN/link-local/multicast e o resto do trafego.
#   - LinkDB (PERSISTENTE no NVRAM real/yaffs): acessa /nvram/system.conf.db
#     real sem desmontar o overlay de sessao do apps.sh via bind alias somente
#     do diretorio /nvram em /tmp/miragem/privacy/nvram-real (bind simples nao
#     propaga o bind filho overlay; o alias e' sempre desmontado no EXIT/trap).
#     Desliga ACR/DAI/auto-sugestao, rastreio de AdID, voz opt-out, HbbTV DNT e
#     auto-update de Bluetooth no arquivo real E na copia overlay (sessao);
#     guarda o original em /nvram/miragem/privacy/backup/linkdb.tsv.
#   - Apps de streaming, cast/AirPlay/DIAL/SSDP/mDNS, ECP 8060, manager 8090,
#     SSH/2222 e a rede local continuam funcionando (allowlist por destino).
#
# Estado/preferencia persistente: /nvram/miragem/privacy/ (enabled, backup,
# privacy.sh). Nunca grava em firmware/MTD/particao de boot; o arquivo LinkDB
# real fica em /nvram (yaffs /dev/mtdblock3) e e' alterado via /bin/linkdbedit.
# Saida: um unico JSON compacto no stdout (usado pelo app e pelo manager).
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin

STATE_DIR=/nvram/miragem/privacy
RUN_DIR=/tmp/miragem/privacy
BACKUP_DIR=$STATE_DIR/backup
ENABLED_FILE=$STATE_DIR/enabled
LINKDB_BACKUP=$BACKUP_DIR/linkdb.tsv
PERSIST_SELF=$STATE_DIR/privacy.sh
RUN_HOSTS=$RUN_DIR/hosts
REAL_MNT=$RUN_DIR/nvram-real
SYS_HOSTS=/etc/hosts
DNS_HOSTS=/var/run/dnsmasq/etc/hosts
DNS_PIDFILE=/var/run/dnsmasq/dnsmasq.pid
LINKDB=/nvram/system.conf.db
LINKDBEDIT=/bin/linkdbedit
CHAIN=MIRAGEM_PRIVACY
CHAIN6=MIRAGEM_PRIVACY6

# Preenchidos por real_db_begin()/real_db_end().
REAL_DB=$REAL_MNT/system.conf.db
REAL_READY=0

OP="${1:-${MODE:-status}}"

# Hosts bloqueados (todos confirmados nesta TV/build ou necessarios ao update:
# ver docs/PRIVACY.md para a evidencia).
DOMAINS='logs.roku.com
liberty.logs.roku.com
scribe.logs.roku.com
sw-update.cs.roku.com
update.roku.com
component-cdn.cs.roku.com
lat-services.api.data.roku.com
i.ads.roku.com
identity.ads.roku.com
liberty.cores.roku.com
giga.cores.roku.com
voice.roku.com
voice-service.voice.roku.com
hints.voice.roku.com
wakeword4.cti.roku.com
samples.voice.cti.roku.com'

# Padroes (substring) para o firewall; cobrem os hosts acima e subdominios.
PATTERNS='logs.roku.com
sw-update.cs.roku.com
update.roku.com
component-cdn.cs.roku.com
lat-services.api.data.roku.com
ads.roku.com
cores.roku.com
voice.roku.com
wakeword4.cti.roku.com
samples.voice.cti.roku.com'

# Chaves LinkDB alvo (formato chave=valor); apenas chaves da whitelist do OS.
LINKDB_VARS='ACR/Enabled=false
ACR/Authorize=false
ACR/AutoSuggestEnabled=false
ACR/Backoff=false
ACR/DAI/Enabled=false
ACR/DAI/Authorize=false
AdIdTrackingDisabled=true
IsOptOutVoice=true
HbbTVDoNotTrack=true
Bluetooth/AutoUpdate=false
Bluetooth/AuxDataAutoUpdate=false'

log() {
    mkdir -p "$RUN_DIR" 2>/dev/null || true
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '?')" "$*" >> "$RUN_DIR/privacy.log" 2>/dev/null || true
}

jesc() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n\r\t' '   '
}

is_root() { [ "$(id -u 2>/dev/null)" = "0" ]; }

superroot_ok() {
    ft=$(cat /proc/sys/kernel/grsecurity/chroot_findtask 2>/dev/null | tr -d ' \r\n')
    lk=$(cat /proc/sys/kernel/grsecurity/grsec_lock 2>/dev/null | tr -d ' \r\n')
    [ "$ft" = "0" ] && [ "$lk" = "0" ]
}

mkdir_run() { mkdir -p "$RUN_DIR" 2>/dev/null || true; }

is_ours_mount() { # $1=mountpoint -> true se o mount do topo e' o nosso tmpfs
    awk -v m="$1" '
        $5 == m { line = $0 }
        END {
            if (line == "") exit 1
            if (line ~ / - tmpfs / && line ~ /\/privacy\/hosts /) exit 0
            exit 1
        }' /proc/self/mountinfo 2>/dev/null
}

bind_file() { # $1=src $2=dst (empilha bind; preserva mount original por baixo)
    src="$1"; dst="$2"
    if is_ours_mount "$dst"; then return 0; fi
    mount --bind "$src" "$dst" 2>/dev/null || { log "mount --bind $src $dst falhou"; return 1; }
    is_ours_mount "$dst" || { log "bind $dst nao confirmou"; return 1; }
    return 0
}

unbind_ours() { # $1=mountpoint (so desmonta o topo se for o nosso)
    dst="$1"
    if ! is_ours_mount "$dst"; then return 0; fi
    umount "$dst" 2>/dev/null || umount -l "$dst" 2>/dev/null || true
    if is_ours_mount "$dst"; then log "nao consegui desmontar $dst"; return 1; fi
    return 0
}

# ---------------------------------------------------------------- LinkDB real

is_yaffs_alias() { # $1=mountpoint: true se o mount e' yaffs de /nvram (/dev/mtdblock3)
    awk -v m="$1" '
        $5 == m { line = $0 }
        END {
            if (line == "") exit 1
            if (line ~ / - yaffs / && line ~ /\/dev\/mtdblock3/) exit 0
            exit 1
        }' /proc/self/mountinfo 2>/dev/null
}

is_mounted_at() { # $1=mountpoint
    awk -v m="$1" '$5==m{found=1} END{exit !found}' /proc/self/mountinfo 2>/dev/null
}

real_db_begin() {
    mkdir_run
    if is_mounted_at "$REAL_MNT"; then
        if is_yaffs_alias "$REAL_MNT"; then
            REAL_READY=1
            return 0
        fi
        log "alias $REAL_MNT ocupado por mount inesperado; nao usando"
        REAL_READY=0
        return 1
    fi
    mkdir -p "$REAL_MNT" 2>/dev/null || { log "nao criei $REAL_MNT"; REAL_READY=0; return 1; }
    # Bind simples de /nvram: NAO propaga o substream bind do overlay em
    # /nvram/system.conf.db, entao $REAL_DB aponta para o arquivo yaffs real.
    if ! mount --bind /nvram "$REAL_MNT" 2>/dev/null; then
        log "mount --bind /nvram $REAL_MNT falhou (superroot ativo?)"
        REAL_READY=0
        return 1
    fi
    if ! is_yaffs_alias "$REAL_MNT"; then
        log "alias $REAL_MNT nao confirmou yaffs /dev/mtdblock3; desmontando"
        umount "$REAL_MNT" 2>/dev/null || umount -l "$REAL_MNT" 2>/dev/null || true
        REAL_READY=0
        return 1
    fi
    if ! [ -f "$REAL_DB" ]; then
        log "LinkDB real ausente em $REAL_DB"
        umount "$REAL_MNT" 2>/dev/null || umount -l "$REAL_MNT" 2>/dev/null || true
        REAL_READY=0
        return 1
    fi
    REAL_READY=1
    return 0
}

real_db_end() {
    # Desmonta APENAS o alias privado deste script; nunca toca no overlay de
    # /nvram/system.conf.db nem em /etc/hosts.
    if is_mounted_at "$REAL_MNT" && is_yaffs_alias "$REAL_MNT"; then
        umount "$REAL_MNT" 2>/dev/null || umount -l "$REAL_MNT" 2>/dev/null || true
        if is_mounted_at "$REAL_MNT"; then log "nao consegui desmontar alias $REAL_MNT"; fi
    fi
    REAL_READY=0
    return 0
}

same_file() { # $1 $2 -> true se mesmo dev:ino
    [ -e "$1" ] && [ -e "$2" ] || return 1
    a=$(stat -c '%d:%i' "$1" 2>/dev/null || true)
    b=$(stat -c '%d:%i' "$2" 2>/dev/null || true)
    [ -n "$a" ] && [ "$a" = "$b" ]
}

linkdb_get_from() { # $1=db $2=key
    "$LINKDBEDIT" "$1" -g "$2" </dev/null 2>/dev/null | tr -d '\r\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

linkdb_set_in() { # $1=db $2=key $3=value
    db="$1"; k="$2"; v="$3"
    cur=$(linkdb_get_from "$db" "$k")
    [ "$cur" = "$v" ] && return 0
    "$LINKDBEDIT" "$db" -s "$k" "$v" </dev/null >/dev/null 2>&1 || return 1
    t=0
    while [ "$t" -lt 5 ]; do
        cur=$(linkdb_get_from "$db" "$k")
        [ "$cur" = "$v" ] && return 0
        t=$((t + 1))
        usleep 100000 2>/dev/null || sleep 1
    done
    return 1
}

linkdb_unset_in() { # $1=db $2=key $3=oldvalue (vazio = ausente)
    db="$1"; k="$2"; v="$3"
    if [ -n "$v" ]; then
        linkdb_set_in "$db" "$k" "$v" && return 0
        return 1
    fi
    cur=$(linkdb_get_from "$db" "$k")
    [ -z "$cur" ] && return 0
    "$LINKDBEDIT" "$db" -u "$k" </dev/null >/dev/null 2>&1 || true
    t=0
    while [ "$t" -lt 5 ]; do
        cur=$(linkdb_get_from "$db" "$k")
        [ -z "$cur" ] && return 0
        t=$((t + 1))
        usleep 100000 2>/dev/null || sleep 1
    done
    return 1
}

linkdb_backup_valid() {
    [ -s "$LINKDB_BACKUP" ] || return 1
    for kv in $LINKDB_VARS; do
        k=${kv%%=*}
        c=$(awk -F'|' -v k="$k" '$1==k{c++} END{print c+0}' "$LINKDB_BACKUP" 2>/dev/null)
        [ "$c" = "1" ] || return 1
    done
    return 0
}

backup_linkdb() {
    [ -x "$LINKDBEDIT" ] || return 1
    if [ -f "$LINKDB_BACKUP" ]; then
        if linkdb_backup_valid; then return 0; fi
        log "backup LinkDB existente invalido/incompleto; preservado sem sobrescrever"
        return 1
    fi
    [ "$REAL_READY" = "1" ] && [ -f "$REAL_DB" ] || { log "backup LinkDB sem acesso ao DB real"; return 1; }
    mkdir -p "$BACKUP_DIR" 2>/dev/null || return 1
    : > "$LINKDB_BACKUP.tmp" 2>/dev/null || return 1
    for kv in $LINKDB_VARS; do
        k=${kv%%=*}
        v=$(linkdb_get_from "$REAL_DB" "$k")
        printf '%s|%s\n' "$k" "$v" >> "$LINKDB_BACKUP.tmp" 2>/dev/null || { rm -f "$LINKDB_BACKUP.tmp"; return 1; }
    done
    mv -f "$LINKDB_BACKUP.tmp" "$LINKDB_BACKUP" 2>/dev/null || return 1
    chmod 644 "$LINKDB_BACKUP" 2>/dev/null || true
    return 0
}

linkdb_apply() {
    [ -x "$LINKDBEDIT" ] || { log "linkdbedit ausente"; return 1; }
    real_db_begin || { log "LinkDB real indisponivel no apply"; return 1; }
    if ! backup_linkdb; then
        log "backup LinkDB falhou; apply abortado sem alterar chaves"
        real_db_end
        return 1
    fi
    rc=0
    overlay_same=0
    same_file "$REAL_DB" "$LINKDB" && overlay_same=1
    for kv in $LINKDB_VARS; do
        k=${kv%%=*}; v=${kv#*=}
        if ! linkdb_set_in "$REAL_DB" "$k" "$v"; then
            log "LinkDB real falhou $k=$v"
            rc=1
        fi
        if [ "$overlay_same" = "0" ] && [ -f "$LINKDB" ]; then
            if ! linkdb_set_in "$LINKDB" "$k" "$v"; then
                log "LinkDB overlay falhou $k=$v"
                rc=1
            fi
        fi
    done
    real_db_end
    return "$rc"
}

linkdb_restore() {
    [ -x "$LINKDBEDIT" ] || return 1
    [ -f "$LINKDB_BACKUP" ] || return 0
    if ! linkdb_backup_valid; then
        log "backup LinkDB invalido; restore abortado (backup preservado)"
        return 1
    fi
    real_db_begin || { log "LinkDB real indisponivel no restore"; return 1; }
    rc=0
    overlay_same=0
    same_file "$REAL_DB" "$LINKDB" && overlay_same=1
    while IFS='|' read -r k v; do
        [ -n "$k" ] || continue
        if ! linkdb_unset_in "$REAL_DB" "$k" "$v"; then
            log "LinkDB real restore falhou $k=$v"
            rc=1
        fi
        if [ "$overlay_same" = "0" ] && [ -f "$LINKDB" ]; then
            if ! linkdb_unset_in "$LINKDB" "$k" "$v"; then
                log "LinkDB overlay restore falhou $k=$v"
                rc=1
            fi
        fi
    done < "$LINKDB_BACKUP"
    real_db_end
    if [ "$rc" = "0" ]; then
        rm -f "$LINKDB_BACKUP" 2>/dev/null || true
    fi
    return "$rc"
}

linkdb_matches() { # echo "combined overlay_matched real_matched total overlay_ok real_ok"
    both=0; om=0; rm=0; total=0
    [ -x "$LINKDBEDIT" ] || { printf '0 0 0 0 0 0\n'; return 1; }
    real_acc=0
    [ "$REAL_READY" = "1" ] && [ -f "$REAL_DB" ] && real_acc=1
    same=0
    if [ "$real_acc" = "1" ]; then same_file "$REAL_DB" "$LINKDB" && same=1; fi
    for kv in $LINKDB_VARS; do
        k=${kv%%=*}; v=${kv#*=}
        total=$((total + 1))
        mo=0; mr=0
        cur=$(linkdb_get_from "$LINKDB" "$k")
        [ "$cur" = "$v" ] && { mo=1; om=$((om + 1)); }
        if [ "$real_acc" = "1" ]; then
            if [ "$same" = "1" ]; then mr=$mo; else
                cur=$(linkdb_get_from "$REAL_DB" "$k")
                [ "$cur" = "$v" ] && mr=1
            fi
            [ "$mr" = "1" ] && rm=$((rm + 1))
        fi
        [ "$mo" = "1" ] && [ "$mr" = "1" ] && both=$((both + 1))
    done
    ov_ok=0; [ "$total" -gt 0 ] && [ "$om" = "$total" ] && ov_ok=1
    r_ok=0; [ "$real_acc" = "1" ] && [ "$total" -gt 0 ] && [ "$rm" = "$total" ] && r_ok=1
    printf '%s %s %s %s %s %s\n' "$both" "$om" "$rm" "$total" "$ov_ok" "$r_ok"
    [ "$both" = "$total" ]
}

persist_self() {
    src="${0:-}"
    [ -n "$src" ] && [ -f "$src" ] && [ -r "$src" ] || return 0
    mkdir -p "$STATE_DIR" 2>/dev/null || return 1
    if [ "$src" = "$PERSIST_SELF" ]; then
        chmod 755 "$PERSIST_SELF" 2>/dev/null || true
        return 0
    fi
    same_file "$src" "$PERSIST_SELF" && return 0
    tmp="$PERSIST_SELF.$$.tmp"
    if cp -f "$src" "$tmp" 2>/dev/null && chmod 755 "$tmp" 2>/dev/null && mv -f "$tmp" "$PERSIST_SELF" 2>/dev/null; then
        log "privacy.sh persistido em $PERSIST_SELF"
        return 0
    fi
    rm -f "$tmp" 2>/dev/null || true
    return 1
}

dnsmasq_hup() {
    pid=""
    if [ -f "$DNS_PIDFILE" ]; then
        pid=$(cat "$DNS_PIDFILE" 2>/dev/null | tr -d ' \r\n')
    fi
    [ -n "$pid" ] || pid=$(pidof dnsmasq 2>/dev/null | awk '{print $1}')
    if [ -n "$pid" ]; then
        kill -HUP "$pid" 2>/dev/null || true
        usleep 200000 2>/dev/null || sleep 1
        return 0
    fi
    return 1
}

dnsmasq_alive() {
    [ -n "$(pidof dnsmasq 2>/dev/null)" ]
}

write_hosts() {
    mkdir -p "$RUN_DIR" 2>/dev/null || return 1
    # sobrescreve o mesmo inode (se ja montado, o bind permanece valido)
    {
        printf '# Miragem Privacy - sinkhole local (tmpfs/sessao; restore desmonta)\n'
        printf '127.0.0.1 localhost localhost.localdomain\n'
        printf '::1 localhost ip6-localhost ip6-loopback\n'
        printf 'fe00::0 ip6-localnet\n'
        printf 'ff02::1 ip6-allnodes\n'
        printf 'ff02::2 ip6-allrouters\n'
        for d in $DOMAINS; do
            printf '127.0.0.2 %s\n' "$d"
            printf '::1 %s\n' "$d"
        done
    } > "$RUN_HOSTS" 2>/dev/null || return 1
    chmod 644 "$RUN_HOSTS" 2>/dev/null || true
    return 0
}

ipt_chain_rules() { # $1=bin $2=chain -> 0 se existe e tem regras
    "$1" -S "$2" >/dev/null 2>&1
}

ipt_chain_exists() { # $1=bin $2=chain
    "$1" -S "$2" >/dev/null 2>&1
}

ipt_jump_exists() { # $1=bin $2=chain
    "$1" -C OUTPUT -j "$2" >/dev/null 2>&1
}

ipt_rules_count() { # $1=bin $2=chain
    "$1" -S "$2" 2>/dev/null | grep -c '^-A' 2>/dev/null || true
}

ipt_hits() { # $1=bin $2=chain: pacotes barrados pelas regras de hostname (REJECT, exceto sinkhole 127.0.0.2)
    "$1" -L "$2" -n -v -x 2>/dev/null | awk 'NR>2 && $1 ~ /^[0-9]+$/ && $3 == "REJECT" && $0 !~ /127\.0\.0\.2/ {s+=$1} END{print s+0}'
}

ipt_apply_one() { # $1=bin $2=chain $3=v4|v6
    bin="$1"; chain="$2"; fam="$3"
    command -v "$bin" >/dev/null 2>&1 || return 1
    "$bin" -N "$chain" 2>/dev/null || true
    "$bin" -F "$chain" 2>/dev/null || { log "$bin: falha ao limpar $chain"; return 1; }
    # 127.0.0.2 e' o sinkhole DNS: rejeita rapido sem tocar em servicos locais
    if [ "$fam" = "v4" ]; then
        "$bin" -A "$chain" -d 127.0.0.2/32 -j REJECT --reject-with icmp-port-unreachable 2>/dev/null || true
        for net in 127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 224.0.0.0/4 255.255.255.255/32; do
            "$bin" -A "$chain" -d "$net" -j RETURN 2>/dev/null || true
        done
    else
        for net in ::1/128 fe80::/10 fc00::/7 ff00::/8; do
            "$bin" -A "$chain" -d "$net" -j RETURN 2>/dev/null || true
        done
    fi
    for pat in $PATTERNS; do
        if ! "$bin" -A "$chain" -p tcp --dport 80 -m string --algo bm --string "$pat" -j REJECT --reject-with tcp-reset 2>/dev/null; then
            log "$bin: falha regra tcp/80 $pat"; return 1
        fi
        if ! "$bin" -A "$chain" -p tcp --dport 443 -m string --algo bm --string "$pat" -j REJECT --reject-with tcp-reset 2>/dev/null; then
            log "$bin: falha regra tcp/443 $pat"; return 1
        fi
        if [ "$fam" = "v4" ]; then
            if ! "$bin" -A "$chain" -p udp --dport 443 -m string --algo bm --string "$pat" -j REJECT --reject-with icmp-port-unreachable 2>/dev/null; then
                log "$bin: falha regra udp/443 $pat"; return 1
            fi
        else
            if ! "$bin" -A "$chain" -p udp --dport 443 -m string --algo bm --string "$pat" -j REJECT --reject-with icmp6-port-unreachable 2>/dev/null; then
                log "$bin: falha regra udp6/443 $pat"; return 1
            fi
        fi
    done
    ipt_jump_exists "$bin" "$chain" || "$bin" -I OUTPUT 1 -j "$chain" 2>/dev/null || { log "$bin: falha jump OUTPUT"; return 1; }
    ipt_jump_exists "$bin" "$chain"
}

ipt_remove_one() { # $1=bin $2=chain
    bin="$1"; chain="$2"
    command -v "$bin" >/dev/null 2>&1 || return 0
    n=0
    while [ "$n" -lt 8 ] && "$bin" -D OUTPUT -j "$chain" 2>/dev/null; do
        n=$((n + 1))
    done
    "$bin" -F "$chain" 2>/dev/null || true
    "$bin" -X "$chain" 2>/dev/null || true
    return 0
}

write_pref() {
    mkdir -p "$STATE_DIR" 2>/dev/null || true
    printf '%s\n' "$1" > "$ENABLED_FILE" 2>/dev/null || true
    chmod 644 "$ENABLED_FILE" 2>/dev/null || true
}

read_pref() {
    if [ ! -f "$ENABLED_FILE" ]; then printf 'auto'; return; fi
    v=$(tr -d ' \r\n' < "$ENABLED_FILE" 2>/dev/null)
    case "$v" in
        1) printf 'on';;
        0) printf 'off';;
        *) printf 'auto';;
    esac
}

# Imprime o JSON de status (compacto, uma linha).
print_status() {
    pref=$(read_pref)
    sr=false; superroot_ok && sr=true
    ipt4=false; ipt6=false; r4=0; r6=0; h4=0; h6=0
    if command -v iptables >/dev/null 2>&1 && ipt_chain_exists iptables "$CHAIN" && ipt_jump_exists iptables "$CHAIN"; then
        ipt4=true; r4=$(ipt_rules_count iptables "$CHAIN"); h4=$(ipt_hits iptables "$CHAIN")
    fi
    if command -v ip6tables >/dev/null 2>&1 && ipt_chain_exists ip6tables "$CHAIN6" && ipt_jump_exists ip6tables "$CHAIN6"; then
        ipt6=true; r6=$(ipt_rules_count ip6tables "$CHAIN6"); h6=$(ipt_hits ip6tables "$CHAIN6")
    fi
    sh=false; is_ours_mount "$SYS_HOSTS" && sh=true
    dh=false; is_ours_mount "$DNS_HOSTS" && dh=true
    dm=false; dnsmasq_alive && dm=true
    # LinkDB: le a copia overlay e o arquivo yaffs real via alias temporario.
    real_acc=0
    if real_db_begin; then real_acc=1; fi
    lres=$(linkdb_matches 2>/dev/null || true)
    [ -n "$lres" ] || lres='0 0 0 0 0 0'
    set -- $lres
    both=${1:-0}; om=${2:-0}; rm=${3:-0}; ltot=${4:-0}; ovok=${5:-0}; rok=${6:-0}
    real_db_end
    lb=false
    [ "$ovok" = "1" ] && [ "$rok" = "1" ] && lb=true
    [ -n "$both" ] || both=0; [ -n "$ltot" ] || ltot=0
    [ -n "$om" ] || om=0; [ -n "$rm" ] || rm=0
    ov_bool=false; [ "$ovok" = "1" ] && ov_bool=true
    real_bool=false; [ "$rok" = "1" ] && real_bool=true
    acc_bool=false; [ "$real_acc" = "1" ] && acc_bool=true
    applied=false
    if [ "$ipt4" = "true" ] && [ "$sh" = "true" ] && [ "$dh" = "true" ] && [ "$dm" = "true" ] && [ "$lb" = "true" ]; then
        applied=true
    fi
    state="inactive"
    if [ "$pref" = "off" ]; then
        state="disabled"
    elif [ "$applied" = "true" ]; then
        state="active"
    elif [ "$pref" = "on" ]; then
        state="partial"
    fi
    dcount=0; for d in $DOMAINS; do dcount=$((dcount + 1)); done
    pcount=0; for p in $PATTERNS; do pcount=$((pcount + 1)); done
    djson=""
    for d in $DOMAINS; do
        [ -n "$djson" ] && djson="$djson,"
        djson="$djson\"$(jesc "$d")\""
    done
    rpm=$((r4 + r6)); hpm=$((h4 + h6))
    printf '{"ok":true,"applied":%s,"pref":"%s","state":"%s","superroot":%s,"firewall":{"v4":%s,"v6":%s,"rules":%s,"hits":%s},"dns":{"system_hosts":%s,"dnsmasq_hosts":%s,"dnsmasq":%s},"linkdb":{"ok":%s,"matched":%s,"total":%s,"overlay_ok":%s,"real_ok":%s,"persisted":%s,"overlay_matched":%s,"real_matched":%s,"real_access":%s},"counts":{"domains":%s,"patterns":%s},"domains":[%s],"timestamp":%s}\n' \
        "$applied" "$pref" "$state" "$sr" \
        "$ipt4" "$ipt6" "$rpm" "$hpm" \
        "$sh" "$dh" "$dm" \
        "$lb" "$both" "$ltot" "$ov_bool" "$real_bool" "$real_bool" \
        "$om" "$rm" "$acc_bool" \
        "$dcount" "$pcount" \
        "$djson" "$(date +%s 2>/dev/null || echo 0)"
}

do_apply() {
    is_root || { log "apply sem root"; print_status; return 1; }
    mkdir -p "$STATE_DIR" "$BACKUP_DIR" "$RUN_DIR" 2>/dev/null || true
    persist_self || true
    log "apply: inicio"
    rc=0
    linkdb_apply || rc=1
    write_hosts || { log "write_hosts falhou"; rc=1; }
    bind_file "$RUN_HOSTS" "$SYS_HOSTS" || rc=1
    bind_file "$RUN_HOSTS" "$DNS_HOSTS" || rc=1
    dnsmasq_hup || { log "dnsmasq HUP falhou"; }
    ipt_apply_one iptables "$CHAIN" v4 || { log "iptables v4 falhou"; rc=1; }
    ipt_apply_one ip6tables "$CHAIN6" v6 || { log "ip6tables v6 falhou"; rc=1; }
    if [ "$rc" = "0" ]; then
        write_pref 1
        log "apply: ok"
    else
        log "apply: parcial/falha rc=$rc"
    fi
    print_status
    return "$rc"
}

do_restore() {
    is_root || { log "restore sem root"; print_status; return 1; }
    persist_self || true
    log "restore: inicio"
    rc=0
    ipt_remove_one iptables "$CHAIN" || rc=1
    ipt_remove_one ip6tables "$CHAIN6" || rc=1
    unbind_ours "$SYS_HOSTS" || rc=1
    unbind_ours "$DNS_HOSTS" || rc=1
    dnsmasq_hup || true
    linkdb_restore || rc=1
    if [ "$rc" = "0" ]; then
        write_pref 0
        rm -rf "$RUN_DIR" 2>/dev/null || true
        log "restore: ok"
    else
        log "restore: parcial/falha rc=$rc"
    fi
    print_status
    return "$rc"
}

# Garante limpeza do alias temporario em qualquer saida/sinal. Nunca desmonta
# o overlay real de /nvram/system.conf.db nem /etc/hosts.
trap 'real_db_end' EXIT INT TERM HUP

case "$OP" in
    status|linkdb-status) print_status ;;
    apply) do_apply ;;
    restore|disable|off) do_restore ;;
    linkdb-apply)
        is_root || { log "linkdb-apply sem root"; print_status; exit 1; }
        mkdir_run
        persist_self || true
        rc=0
        linkdb_apply || rc=1
        print_status
        exit "$rc"
        ;;
    linkdb-restore)
        is_root || { log "linkdb-restore sem root"; print_status; exit 1; }
        mkdir_run
        persist_self || true
        rc=0
        linkdb_restore || rc=1
        print_status
        exit "$rc"
        ;;
    *) printf '{"ok":false,"error":"uso: privacy.sh status|apply|restore|linkdb-apply|linkdb-restore"}\n'; exit 2;;
esac
