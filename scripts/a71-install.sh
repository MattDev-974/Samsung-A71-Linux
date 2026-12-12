#!/usr/bin/env bash
# a71-install.sh - installateur interactif pour le Galaxy A71
#
#   ./scripts/a71-install.sh                 menu
#   ./scripts/a71-install.sh sd /dev/sdX     installer le système sur une carte SD
#   ./scripts/a71-install.sh userdata        installer dans la partition USERDATA
#   ./scripts/a71-install.sh boot            flasher le noyau (partition BOOT)
#   ./scripts/a71-install.sh status          état du système qui tourne
#   ./scripts/a71-install.sh logs            récupérer les journaux
#
# Options :
#   --dry-run    afficher les commandes sans les exécuter (aucune écriture)
#   -h, --help   afficher cette aide
#
# Variables : A71_ROOTFS (tar.gz), A71_BOOT (boot.img), A71_HOST (172.16.42.1),
#             A71_SSH_KEY, A71_KNOWN_HOSTS, A71_USERDATA_PART (/dev/sda32).
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib/disk-guard.sh
. "$ROOT/scripts/lib/disk-guard.sh"

first_existing() {
    local c
    for c in "$@"; do
        [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
    done
    printf '%s\n' "$1"
}

TARBALL=${A71_ROOTFS:-$(first_existing \
    "$ROOT/out/a71-base.tar.gz" \
    "$ROOT/dist/a71-base.tar.gz" \
    "$ROOT/../work/a71-rootfs.tar.gz")}
BOOTIMG=${A71_BOOT:-$(first_existing \
    "$ROOT/dist/boot.img" \
    "$ROOT/out/boot-direct.img" \
    "$ROOT/out/boot-uniloader.img")}
HEIMDALL=${HEIMDALL:-$(command -v heimdall 2>/dev/null || first_existing "$ROOT/dist/heimdall")}
HOST=${A71_HOST:-172.16.42.1}
SSH_KEY=${A71_SSH_KEY:-$HOME/.ssh/id_ed25519}
KNOWN_HOSTS=${A71_KNOWN_HOSTS:-$HOME/.ssh/a71_known_hosts}
USERDATA_PART=${A71_USERDATA_PART:-/dev/sda32}

msg()  { printf '\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
err()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

# Nettoie le point de montage temporaire, y compris en cas d'interruption.
TMP_MNT=""
cleanup() {
    local rc=$?
    trap - EXIT
    if [ -n "$TMP_MNT" ]; then
        umount "$TMP_MNT" 2>/dev/null || true
        rmdir "$TMP_MNT" 2>/dev/null || true
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

usage() {
    cat <<'EOF'
a71-install.sh - installateur Galaxy A71

Usage :
  ./scripts/a71-install.sh [--dry-run]                 menu
  ./scripts/a71-install.sh [--dry-run] sd /dev/sdX     installer sur une carte SD
  ./scripts/a71-install.sh [--dry-run] userdata        installer dans USERDATA
  ./scripts/a71-install.sh [--dry-run] boot            flasher le noyau (BOOT)
  ./scripts/a71-install.sh status                      état du système qui tourne
  ./scripts/a71-install.sh logs [dossier]              récupérer les journaux
  ./scripts/a71-install.sh pkgs paquet [paquet...]     installer des paquets apk

--dry-run n'écrit rien : il valide la cible et affiche les commandes.
EOF
}

need_root() { [ "$(id -u)" = 0 ] || die "cette opération demande root (relance avec sudo)"; }
need_file() { [ -f "$1" ] || die "fichier manquant : $1"; }

need_ssh_key() {
    [ -f "$SSH_KEY" ] || die "clé SSH absente : $SSH_KEY (voir docs/USB-SSH.md)"
    mkdir -p "$(dirname "$KNOWN_HOSTS")"
    chmod 700 "$(dirname "$KNOWN_HOSTS")" 2>/dev/null || true
}

ssh_run() {
    ssh -F /dev/null -i "$SSH_KEY" \
        -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 \
        -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$KNOWN_HOSTS" \
        "root@$HOST" "$@"
}

# Vérifie que l'archive ressemble à un rootfs A71 avant d'effacer quoi que ce soit.
check_tarball_layout() {
    local list
    list=$(tar -tzf "$TARBALL" 2>/dev/null) || die "archive illisible : $TARBALL"
    printf '%s\n' "$list" | grep -Eq '^\.?/?etc/passwd$' ||
        die "archive inattendue (etc/passwd absent) : $TARBALL"
    if printf '%s\n' "$list" | grep -qE '(^/|(^|/)\.\./)'; then
        die "archive refusée : chemin absolu ou '..' détecté dans $TARBALL"
    fi
}

# ---------------------------------------------------------------- SD (ext4)
install_sd() {
    local dev=${1:-}
    [ -n "$dev" ] || die "usage: a71-install.sh sd /dev/sdX"
    need_file "$TARBALL"
    a71_dg_require_tools lsblk findmnt tar mktemp
    a71_dg_guard_disk "$dev"
    a71_dg_summary "$dev"
    check_tarball_layout

    if [ "$A71_DRY_RUN" = 1 ]; then
        msg "[dry-run] cible validée : $dev (aucune écriture)"
        a71_dg_echo "mkfs.ext4 -q -F -L a71root $dev"
        a71_dg_echo "mount $dev <point-de-montage-temporaire>"
        a71_dg_echo "tar -xzf $TARBALL -C <point-de-montage-temporaire>"
        a71_dg_echo "umount <point-de-montage-temporaire>"
        return 0
    fi

    need_root
    a71_dg_require_tools mkfs.ext4 mount
    warn "TOUT sera effacé sur $dev (ext4, label a71root)."
    a71_dg_confirm "$dev"

    msg ">> formatage ext4"
    mkfs.ext4 -q -F -L a71root "$dev"
    TMP_MNT=$(mktemp -d)
    msg ">> montage et extraction du rootfs"
    mount "$dev" "$TMP_MNT"
    tar -xzf "$TARBALL" -C "$TMP_MNT"
    printf 'mode=ext4\ntarget=%s\ndate=%s\n' "$dev" "$(date -Is)" >"$TMP_MNT/etc/a71-install"
    sync
    umount "$TMP_MNT"
    rmdir "$TMP_MNT"
    TMP_MNT=""
    msg ">> installé sur $dev"
    msg "   flashe le noyau si besoin : ./scripts/a71-install.sh boot"
}

# ------------------------------------------------------------ USERDATA (SSH)
install_userdata() {
    local part=$USERDATA_PART
    need_file "$TARBALL"
    case "$part" in
        /dev/[a-z]*[0-9]) ;;
        *) die "A71_USERDATA_PART refusé : $part (attendu /dev/sdaN)" ;;
    esac
    need_ssh_key
    a71_dg_require_tools ssh scp
    check_tarball_layout

    msg ">> vérification de la connexion au téléphone"
    ssh_run 'true' 2>/dev/null || die "téléphone injoignable (SSH $HOST)"

    msg ">> vérification de $part (existence, montage, racine)"
    ssh_run "set -e
        [ -b '$part' ] || { echo \"$part absent\" >&2; exit 3; }
        root_src=\$(findmnt -n -o SOURCE / 2>/dev/null || true)
        [ \"\$root_src\" = '$part' ] && { echo \"$part porte la racine\" >&2; exit 3; }
        mp=\$(findmnt -n -o TARGET '$part' 2>/dev/null || true)
        [ -z \"\$mp\" ] || { echo \"$part monté sur \$mp\" >&2; exit 3; }
        lsblk -o NAME,SIZE,MODEL '$part'" ||
        die "cible $part refusée sur le téléphone (voir message ci-dessus)"

    warn "la partition USERDATA ($part) contient Android : tout sera effacé"
    if [ "$A71_DRY_RUN" = 1 ]; then
        msg "[dry-run] aucune écriture"
        a71_dg_echo "scp ... $TARBALL root@$HOST:/tmp/a71-rootfs.tar.gz"
        a71_dg_echo "ssh root@$HOST '(mkfs.ext4 -F $part; mount $part /mnt/ud; tar -xzf …)'"
        return 0
    fi
    a71_dg_confirm "$part"

    msg ">> copie de l'archive sur le téléphone"
    scp -F /dev/null -i "$SSH_KEY" -o BatchMode=yes \
        -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$KNOWN_HOSTS" \
        "$TARBALL" "root@$HOST:/tmp/a71-rootfs.tar.gz"
    msg ">> formatage (ext2/4 selon busybox) et extraction"
    ssh_run "
        set -e
        umount /mnt/ud 2>/dev/null || true
        mkdir -p /mnt/ud
        if ! mkfs.ext4 -F '$part' 2>/dev/null; then
            busybox mkfs.ext2 -F '$part'
        fi
        mount -t ext4 '$part' /mnt/ud || mount '$part' /mnt/ud
        tar -xzf /tmp/a71-rootfs.tar.gz -C /mnt/ud
        printf \"mode=userdata\\ntarget=$part\\n\" > /mnt/ud/etc/a71-install
        sync
        umount /mnt/ud
        rm -f /tmp/a71-rootfs.tar.gz
        echo \"installé sur $part\"
    "
    msg ">> terminé (au prochain démarrage, le sélecteur trouvera userdata)"
}

# ------------------------------------------------------------------- BOOT
flash_boot() {
    need_file "$BOOTIMG"
    [ -x "$HEIMDALL" ] || die "heimdall introuvable : $HEIMDALL (voir docs/QUICKSTART.md)"
    a71_dg_require_tools heimdall lsusb

    if [ "$A71_DRY_RUN" = 1 ]; then
        msg "[dry-run] flash simulé"
        a71_dg_echo "$HEIMDALL flash --BOOT $BOOTIMG --no-reboot"
        return 0
    fi

    msg ">> attente du Download mode"
    local i=0
    until lsusb 2>/dev/null | grep -q '04e8:685d'; do
        i=$((i + 1))
        [ "$i" -lt 60 ] || die "téléphone absent (Download mode : Power 15 s, Vol+ et Vol-, câble)"
        sleep 1
    done
    msg ">> flash de $(basename "$BOOTIMG") sur BOOT"
    "$HEIMDALL" flash --BOOT "$BOOTIMG" --no-reboot
    msg ">> flash terminé — maintiens Power 20 s pour démarrer"
}

# ----------------------------------------------------------------- STATUS
show_status() {
    need_ssh_key
    # shellcheck disable=SC2016 # script execute sur le telephone : $... expanse a distance
    ssh_run '
        echo "système   : $(cat /etc/a71-install 2>/dev/null | tr "\n" " ")"
        echo "noyau     : $(uname -r)"
        echo "racine    : $(findmnt -n -o SOURCE,FSTYPE / | tr "\t" " ")"
        echo "espace    : $(df -h / | awk "NR==2{print \$2\" total, \"\$4\" libres\"}")"
        echo "mémoire   : $(free -h | awk "/Mem:/{print \$2\" total, \"\$7\" dispo\"}")"
        echo "réseau    : $(for i in /sys/class/net/*; do n=${i##*/}; [ "$n" = lo ] && continue; a=$(ip addr show "$n" 2>/dev/null | awk "/inet /{print \$2; exit}"); printf "%s %s " "$n" "$a"; done)"
        echo "route     : $(ip route | awk "/default/{print \$3, \$5}")"
        echo "udc       : $(ls /sys/class/udc 2>/dev/null | tr "\n" " ")"
        echo "uptime    : $(uptime | sed "s/.*up //;s/,.*//")"
    '
}

# ---------------------------------------------------------------- PACKAGES
install_pkgs() {
    [ "$#" -gt 0 ] || die "usage: a71-install.sh pkgs <paquet> [paquet...]"
    need_ssh_key
    ssh_run 'true' 2>/dev/null || die "téléphone injoignable"
    msg ">> apk update"
    ssh_run 'apk update 2>&1 | tail -2'
    msg ">> installation : $*"
    local pkgs
    printf -v pkgs '%q ' "$@"
    ssh_run "apk add --no-cache $pkgs 2>&1 | tail -6"
}

# ------------------------------------------------------------------- LOGS
fetch_logs() {
    local out=${1:-$ROOT/../work/logs-$(date +%Y%m%d-%H%M%S)}
    need_ssh_key
    mkdir -p "$out"
    msg ">> récupération vers $out"
    ssh_run 'dmesg' >"$out/dmesg.txt" 2>/dev/null || warn "dmesg indisponible"
    ssh_run 'ls -la /sys/fs/pstore 2>/dev/null; cat /sys/fs/pstore/console-ramoops-0 2>/dev/null' \
        >"$out/pstore.txt" 2>/dev/null || true
    ssh_run 'ip addr; ip route; head -3 /proc/meminfo' >"$out/state.txt" 2>/dev/null || true
    msg ">> $(find "$out" -type f -printf '%f ' 2>/dev/null)"
}

# ------------------------------------------------------------------- MENU
menu() {
    local c d p
    local -a pkgs=()
    while :; do
        cat <<EOF

=== Galaxy A71 — installateur ===
 0) assistant complet (hôte, SSH, clés, mot de passe, paquets…)
 1) installer le système sur une carte SD (ext4, persistant)
 2) installer dans USERDATA (eMMC, écrase Android)
 3) flasher le noyau (partition BOOT)
 4) état du système qui tourne
 5) récupérer les journaux
 6) installer des paquets Alpine (apk)
 q) quitter
EOF
        printf 'choix : '
        read -r c || exit 0
        case "$c" in
            0) exec "$ROOT/scripts/a71-setup.sh" ;;
            1) printf 'périphérique de la carte (ex. /dev/sde) : '; read -r d; install_sd "$d" ;;
            2) install_userdata ;;
            3) flash_boot ;;
            4) show_status ;;
            5) fetch_logs ;;
            6) printf 'paquets (ex. nano htop curl) : '; read -r p; read -r -a pkgs <<<"$p"; install_pkgs "${pkgs[@]}" ;;
            q | Q) exit 0 ;;
            *) warn "choix inconnu" ;;
        esac
    done
}

# ------------------------------------------------------------------- main
main() {
    local -a args=()
    local a
    for a in "$@"; do
        case "$a" in
            --dry-run) A71_DRY_RUN=1; export A71_DRY_RUN ;;
            -h | --help) usage; exit 0 ;;
            *) args+=("$a") ;;
        esac
    done

    set -- "${args[@]}"
    local action=${1:-menu}
    [ "$#" -eq 0 ] || shift

    case "$action" in
        menu) menu ;;
        sd) install_sd "${1:-}" ;;
        userdata) install_userdata ;;
        boot) flash_boot ;;
        status) show_status ;;
        logs) if [ "$#" -ge 1 ]; then fetch_logs "$1"; else fetch_logs; fi ;;
        pkgs) install_pkgs "$@" ;;
        *) usage; exit 1 ;;
    esac
}

main "$@"
