#!/usr/bin/env bash
# shellcheck shell=bash
#
# install-disk.sh - ecriture d'une image SD du chemin U-Boot/sdboot.
#
# Ecrit work/sdcard/a71-sd.img sur une carte amovible, applique la
# configuration (nom d'hote, fuseau, cle SSH root, mot de passe root), etend
# A71ROOT a toute la carte, puis peut flasher U-Boot sdboot sur BOOT.
#
#   sudo ./install.sh sd --device /dev/sdX
#   sudo ./install.sh sd --device /dev/sdX --hostname a71 \
#        --timezone Europe/Paris --ssh-key ~/.ssh/id_ed25519.pub --root-password
#   sudo ./install.sh sd --device /dev/sdX --flash-sdboot --boot-backup FILE
#   ./install.sh sd --device /dev/sdX --dry-run
#
# La carte est TOTALEMENT effacee. Le script refuse un disque non amovible,
# le disque systeme, une partition montee ou un swap.
#
# Codes : 0 ok, 2 usage, 3 garde/entree, 4 image/hash, 5 ecriture,
#         6 configuration, 7 flash.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
# Outils hote construits par le projet (sfdisk, depmod...). Le crochet
# A71_INSTALL_NO_HOST_PATH=1 est reserve aux tests hermetiques : il laisse
# le PATH du test (bouchons) intact.
if [ "${A71_INSTALL_NO_HOST_PATH:-0}" != 1 ]; then
    export PATH="$REPO_ROOT/build/tools/host/localbin:$REPO_ROOT/build/tools/host/sbin:$REPO_ROOT/build/tools/host/usr/sbin:$PATH"
    export LD_LIBRARY_PATH="$REPO_ROOT/build/tools/host/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"
fi
PROG=${A71_INSTALL_PROG:-$(basename "$0")}

# shellcheck source=scripts/lib/disk-guard.sh
. "$SCRIPT_DIR/../lib/disk-guard.sh"

EXIT_OK=0
EXIT_USAGE=2
EXIT_GUARD=3
EXIT_IMAGE=4
EXIT_WRITE=5
EXIT_CONFIG=6

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - installer A71ROOT 3.22.8 sur une carte SD (U-Boot/sdboot)

Usage
  sudo ./install.sh sd --device DEV [options]
  ./install.sh sd --device DEV --dry-run

Options
  --device DEV               carte SD (ex. /dev/sde) ; demande si absent
  --image FILE               image disque (defaut work/sdcard/a71-sd.img)
  --hostname NAME            nom d'hote (defaut a71)
  --timezone TZ              fuseau (defaut UTC, ex. Europe/Paris)
  --ssh-key FILE             cle publique root (defaut ~/.ssh/id_ed25519.pub
                             de l'utilisateur sudo, pas de /root)
  --root-password            demander un mot de passe root (obligatoire)
  --root-password-file FILE  mot de passe root depuis un fichier (1re ligne)
  --password-auth            autoriser SSH par mot de passe (deconseille)
  --keymap LAYOUT            keymap console (si bkeymaps present)
  --dns "NS..."              serveurs DNS separes par des espaces
  --ntp yes|no               active/desactive chronyd (defaut oui)
  --user NAME                cree/met a jour un utilisateur
  --user-password-file FILE  mot de passe utilisateur (1re ligne)
  --user-groups LIST         groupes supplementaires (defaut wheel)
  --no-user                  aucun utilisateur
  --ssh-server openssh|none  serveur SSH (defaut openssh)
  --ssh-port N               port SSH (defaut 22)
  --ssh-root-login key|no|yes  root SSH (defaut key)
  --serial-console yes|no    console ACM sur ttyGS0 (defaut oui)
  --serial-baud N            debit serie (defaut 115200)
  --usb-net yes|no           reseau USB ECM usb0 (defaut oui)
  --usb-internet yes|no      route Internet via le PC (defaut oui)
  --usb0-addr CIDR           adresse usb0 (defaut 172.16.42.1/24)
  --force-no-access          autorise l'absence de serie et de SSH
  --no-expand                ne pas etendre A71ROOT a toute la carte
  --flash-sdboot             flasher U-Boot sdboot apres installation
  --uboot-image FILE         image U-Boot a flasher
  --boot-backup FILE         sauvegarde de BOOT exigee pour le flash
  --verify-only              verifications seules, aucune ecriture
  --dry-run                  affiche les operations, aucune ecriture
  --yes                      ne pas redemander le chemin du peripherique
  -h, --help

Le telephone doit etre en Download mode pour --flash-sdboot.
EOF
}

pick_disk() {
    local -a rows=()
    local line
    while IFS= read -r line; do
        rows+=("$line")
    done < <(lsblk -dn -P -o NAME,RM,TRAN,SIZE,MODEL 2>/dev/null |
        awk -F'"' '$4==1 {printf "/dev/%s\t%s\t%s\t%s\n", $2, $8, $6, $10}')
    [ "${#rows[@]}" -gt 0 ] || die_code "$EXIT_GUARD" "aucun disque amovible detecte"
    printf 'Cartes/disques amovibles :\n' >&2
    local i dev
    for i in "${!rows[@]}"; do
        printf '  %d) %s\n' "$((i + 1))" "${rows[$i]}" >&2
    done
    printf 'Numero : ' >&2
    local n
    IFS= read -r n || die_code "$EXIT_GUARD" "choix impossible"
    case "$n" in '' | *[!0-9]*) die_code "$EXIT_GUARD" "choix invalide : $n" ;; esac
    if [ "$n" -lt 1 ] || [ "$n" -gt "${#rows[@]}" ]; then
        die_code "$EXIT_GUARD" "choix hors liste : $n"
    fi
    dev=$(printf '%s' "${rows[$((n - 1))]}" | cut -f1)
    printf '%s\n' "$dev"
}

part_dev() {
    case "$1" in
        /dev/mmcblk* | /dev/nvme*n* | /dev/loop*) printf '%sp1\n' "$1" ;;
        *) printf '%s1\n' "$1" ;;
    esac
}

first_existing() {
    local c
    for c in "$@"; do
        [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
    done
    printf '%s\n' "$1"
}

# Cle SSH par defaut : le HOME de l'utilisateur qui a lance sudo, pas /root.
default_ssh_key() {
    local home=""
    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
        home=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)
    fi
    home=${home:-${HOME:-/root}}
    printf '%s/.ssh/id_ed25519.pub\n' "$home"
}

IMAGE=""
DEVICE=""
HOSTNAME=a71
TIMEZONE=UTC
SSH_KEY=${A71_SSH_KEY:-}
ROOT_PASSWORD=0
ROOT_PASSWORD_FILE=""
PASSWORD_AUTH=0
KEYMAP=""
DNS_SERVERS=""
NTP=1
USER_NAME=""
USER_PASSWORD_FILE=""
USER_GROUPS=wheel
SSH_SERVER=openssh
SSH_PORT=22
SSH_ROOT_LOGIN=prohibit-password
SERIAL_CONSOLE=1
SERIAL_BAUD=115200
USB_NET=1
USB_INTERNET=1
USB0_ADDR=172.16.42.1/24
FORCE_NO_ACCESS=0
EXPAND=1
FLASH_SDBOOT=0
UBOOT_IMAGE=""
BOOT_BACKUP=""
VERIFY_ONLY=0
DRY_RUN=0
ASSUME_YES=0
SEEN=" "
mark_opt() { case "$SEEN" in *" $1 "*) usage_error "option repetee : --$1" ;; esac; SEEN="$SEEN$1 "; }

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --device) mark_opt device; [ $# -ge 2 ] || usage_error "--device attend un chemin"; DEVICE=$2; shift ;;
        --image) mark_opt image; [ $# -ge 2 ] || usage_error "--image attend un fichier"; IMAGE=$2; shift ;;
        --hostname) mark_opt hostname; [ $# -ge 2 ] || usage_error "--hostname attend un nom"; HOSTNAME=$2; shift ;;
        --timezone) mark_opt timezone; [ $# -ge 2 ] || usage_error "--timezone attend un fuseau"; TIMEZONE=$2; shift ;;
        --ssh-key) mark_opt ssh-key; [ $# -ge 2 ] || usage_error "--ssh-key attend un fichier"; SSH_KEY=$2; shift ;;
        --root-password) mark_opt root-password; ROOT_PASSWORD=1 ;;
        --root-password-file) mark_opt root-password-file; [ $# -ge 2 ] || usage_error "--root-password-file attend un fichier"; ROOT_PASSWORD_FILE=$2; shift ;;
        --password-auth) mark_opt password-auth; PASSWORD_AUTH=1 ;;
        --keymap) mark_opt keymap; [ $# -ge 2 ] || usage_error "--keymap attend un nom"; KEYMAP=$2; shift ;;
        --dns) mark_opt dns; [ $# -ge 2 ] || usage_error "--dns attend des adresses"; DNS_SERVERS=$2; shift ;;
        --ntp) mark_opt ntp; [ $# -ge 2 ] || usage_error "--ntp attend yes|no"; case "$2" in yes) NTP=1 ;; no) NTP=0 ;; *) usage_error "--ntp attend yes|no" ;; esac; shift ;;
        --user) mark_opt user; [ $# -ge 2 ] || usage_error "--user attend un nom"; USER_NAME=$2; shift ;;
        --user-password-file) mark_opt user-password-file; [ $# -ge 2 ] || usage_error "--user-password-file attend un fichier"; USER_PASSWORD_FILE=$2; shift ;;
        --user-groups) mark_opt user-groups; [ $# -ge 2 ] || usage_error "--user-groups attend une liste"; USER_GROUPS=$2; shift ;;
        --no-user) mark_opt no-user; USER_NAME="" ;;
        --ssh-server) mark_opt ssh-server; [ $# -ge 2 ] || usage_error "--ssh-server attend openssh|none"; case "$2" in openssh | none) SSH_SERVER=$2 ;; *) usage_error "--ssh-server attend openssh|none" ;; esac; shift ;;
        --ssh-port) mark_opt ssh-port; [ $# -ge 2 ] || usage_error "--ssh-port attend un entier"; SSH_PORT=$2; shift ;;
        --ssh-root-login) mark_opt ssh-root-login; [ $# -ge 2 ] || usage_error "--ssh-root-login attend key|no|yes"; case "$2" in key) SSH_ROOT_LOGIN=prohibit-password ;; no | yes) SSH_ROOT_LOGIN=$2 ;; *) usage_error "--ssh-root-login attend key|no|yes" ;; esac; shift ;;
        --serial-console) mark_opt serial-console; [ $# -ge 2 ] || usage_error "--serial-console attend yes|no"; case "$2" in yes) SERIAL_CONSOLE=1 ;; no) SERIAL_CONSOLE=0 ;; *) usage_error "--serial-console attend yes|no" ;; esac; shift ;;
        --serial-baud) mark_opt serial-baud; [ $# -ge 2 ] || usage_error "--serial-baud attend un entier"; SERIAL_BAUD=$2; shift ;;
        --usb-net) mark_opt usb-net; [ $# -ge 2 ] || usage_error "--usb-net attend yes|no"; case "$2" in yes) USB_NET=1 ;; no) USB_NET=0 ;; *) usage_error "--usb-net attend yes|no" ;; esac; shift ;;
        --usb-internet) mark_opt usb-internet; [ $# -ge 2 ] || usage_error "--usb-internet attend yes|no"; case "$2" in yes) USB_INTERNET=1 ;; no) USB_INTERNET=0 ;; *) usage_error "--usb-internet attend yes|no" ;; esac; shift ;;
        --usb0-addr) mark_opt usb0-addr; [ $# -ge 2 ] || usage_error "--usb0-addr attend une adresse CIDR"; USB0_ADDR=$2; shift ;;
        --force-no-access) mark_opt force-no-access; FORCE_NO_ACCESS=1 ;;
        --no-expand) mark_opt no-expand; EXPAND=0 ;;
        --flash-sdboot) mark_opt flash-sdboot; FLASH_SDBOOT=1 ;;
        --uboot-image) mark_opt uboot-image; [ $# -ge 2 ] || usage_error "--uboot-image attend un fichier"; UBOOT_IMAGE=$2; shift ;;
        --boot-backup) mark_opt boot-backup; [ $# -ge 2 ] || usage_error "--boot-backup attend un fichier"; BOOT_BACKUP=$2; shift ;;
        --verify-only) mark_opt verify-only; VERIFY_ONLY=1 ;;
        --dry-run) mark_opt dry-run; DRY_RUN=1 ;;
        --yes) mark_opt yes; ASSUME_YES=1 ;;
        -*) usage_error "option inconnue : $1" ;;
        *) usage_error "argument inattendu : $1" ;;
    esac
    shift
done

if [ "$ROOT_PASSWORD" = 1 ] && [ -n "$ROOT_PASSWORD_FILE" ]; then
    usage_error "--root-password et --root-password-file sont exclusifs"
fi

[ -n "$DEVICE" ] || {
    if [ -t 0 ] && [ "$DRY_RUN" != 1 ] && [ "$VERIFY_ONLY" != 1 ]; then
        DEVICE=$(pick_disk)
    else
        usage_error "--device est obligatoire"
    fi
}
case "$DEVICE" in /*) ;; *) usage_error "--device doit etre un chemin absolu" ;; esac

IMAGE=${IMAGE:-$(first_existing \
    "$REPO_ROOT/work/sdcard/a71-sd.img" \
    "$REPO_ROOT/out/a71-sd.img")}
[ -f "$IMAGE" ] || die_code "$EXIT_IMAGE" "image absente : $IMAGE (lance ./build.sh)"
[ ! -L "$IMAGE" ] || die_code "$EXIT_IMAGE" "image est un lien symbolique : $IMAGE"

SSH_KEY=${SSH_KEY:-$(default_ssh_key)}

case "$HOSTNAME" in
    '' | *[!A-Za-z0-9.-]*) die_code "$EXIT_USAGE" "nom d'hote invalide : $HOSTNAME" ;;
    -* | *-) die_code "$EXIT_USAGE" "nom d'hote invalide : $HOSTNAME" ;;
esac
case "$TIMEZONE" in
    '' | *..* | /*) die_code "$EXIT_USAGE" "fuseau invalide : $TIMEZONE" ;;
esac

if [ -n "$ROOT_PASSWORD_FILE" ]; then
    [ -f "$ROOT_PASSWORD_FILE" ] ||
        die_code "$EXIT_CONFIG" "mot de passe root : fichier absent : $ROOT_PASSWORD_FILE"
    [ -r "$ROOT_PASSWORD_FILE" ] ||
        die_code "$EXIT_CONFIG" "mot de passe root : fichier illisible : $ROOT_PASSWORD_FILE"
fi
if [ "$DRY_RUN" != 1 ] && [ "$VERIFY_ONLY" != 1 ] &&
    [ "$ROOT_PASSWORD" != 1 ] && [ -z "$ROOT_PASSWORD_FILE" ]; then
    die_code "$EXIT_CONFIG" "mot de passe root obligatoire : --root-password ou --root-password-file FILE (la console ACM en depend)"
fi

case "$SSH_PORT" in '' | *[!0-9]*) usage_error "--ssh-port doit etre un entier" ;; esac
if [ "$SSH_PORT" -lt 1 ] || [ "$SSH_PORT" -gt 65535 ]; then
    usage_error "--ssh-port hors plage 1-65535"
fi
case "$SERIAL_BAUD" in '' | *[!0-9]*) usage_error "--serial-baud doit etre un entier" ;; esac
[ "$SERIAL_BAUD" -ge 1200 ] || usage_error "--serial-baud trop faible"
case "$USB0_ADDR" in
    '' | *[!0-9./]*) usage_error "--usb0-addr invalide" ;;
    */*/* | */ | /*) usage_error "--usb0-addr invalide" ;;
    */*) ;;
    *) usage_error "--usb0-addr doit contenir un prefixe CIDR" ;;
esac
case "$USER_NAME" in
    '' ) ;;
    -* | *:* | */* | *[!A-Za-z0-9_.-]*) usage_error "--user invalide" ;;
esac
if [ -n "$USER_PASSWORD_FILE" ]; then
    if [ ! -f "$USER_PASSWORD_FILE" ] || [ ! -r "$USER_PASSWORD_FILE" ]; then
        die_code "$EXIT_CONFIG" "mot de passe utilisateur : fichier absent ou illisible : $USER_PASSWORD_FILE"
    fi
fi
if [ "$SERIAL_CONSOLE" = 0 ] && [ "$SSH_SERVER" = none ] && [ "$FORCE_NO_ACCESS" = 0 ]; then
    die_code "$EXIT_CONFIG" "aucun acces : serie et SSH sont desactives (ajoute --force-no-access pour assumer)"
fi
if [ "$USB_NET" = 0 ] && [ "$SSH_SERVER" = openssh ]; then
    say "attention : SSH est active mais le reseau USB est desactive"
fi
if [ "$SSH_SERVER" = openssh ] && [ "$SSH_ROOT_LOGIN" = no ] && [ -z "$USER_NAME" ]; then
    say "attention : root SSH interdit et aucun utilisateur cree"
fi

if [ "$DRY_RUN" = 1 ]; then
    export A71_DRY_RUN=1
fi

# --- image / hash ---------------------------------------------------------
IMAGE_SHA=$(sha256sum "$IMAGE" | awk '{print $1}')
if [ -f "$IMAGE.sha256" ]; then
    EXPECTED_SHA=$(awk 'NR==1 {print $1}' "$IMAGE.sha256")
    [ "$IMAGE_SHA" = "$EXPECTED_SHA" ] ||
        die_code "$EXIT_IMAGE" "SHA-256 de l'image different : $IMAGE_SHA != $EXPECTED_SHA"
    say "image verifiee : $(basename "$IMAGE") ($IMAGE_SHA)"
else
    say "image sans manifeste .sha256 : $IMAGE ($IMAGE_SHA)"
fi

# --- validation du contenu de l'image (avant toute ecriture) --------------
image_part_start() {
    # sfdisk -d aligne ses colonnes ("start=        2048,") : ne pas decouper par champs.
    sfdisk -d "$IMAGE" 2>/dev/null |
        sed -n 's/.*start=[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1
}

validate_image_content() {
    local start offset stats
    sfdisk -d "$IMAGE" >/dev/null 2>&1 ||
        die_code "$EXIT_IMAGE" "image sans table de partition valide : $IMAGE"
    start=$(image_part_start)
    [ -n "$start" ] || die_code "$EXIT_IMAGE" "image : partition 1 absente"
    offset=$((start * 512))

    stats=$(debugfs -R 'show_super_stats' "$IMAGE?offset=$offset" 2>/dev/null) ||
        die_code "$EXIT_IMAGE" "image : partition 1 ext4 illisible"
    printf '%s\n' "$stats" | grep -q 'volume name:.*A71ROOT' ||
        die_code "$EXIT_IMAGE" "image : partition 1 sans label A71ROOT"

    local f st
    for f in /boot/Image-embedded /boot/a71-headless.dtb /etc/alpine-release; do
        st=$(debugfs -R "stat $f" "$IMAGE?offset=$offset" 2>/dev/null) || true
        printf '%s\n' "$st" | grep -q 'Type: regular' ||
            die_code "$EXIT_IMAGE" "image : $f absent de la partition A71ROOT"
    done
    say "image : partition 1 = A71ROOT, $f verifies"
}

# --- garde-fous disque ----------------------------------------------------
a71_dg_require_tools lsblk findmnt mount umount mkfs.ext4 e2fsck resize2fs sfdisk blockdev dd sha256sum debugfs
validate_image_content
a71_dg_guard_disk "$DEVICE"
a71_dg_summary "$DEVICE"
PART=$(part_dev "$DEVICE")

if [ "$VERIFY_ONLY" = 1 ]; then
    say "verification OK : image et cible valides, aucune ecriture"
    exit "$EXIT_OK"
fi

need_root() { [ "$(id -u)" = 0 ] || die_code "$EXIT_WRITE" "root requis (relance avec sudo)"; }

printf '\nPlan :\n' >&2
printf '  image   : %s (%s)\n' "$IMAGE" "$IMAGE_SHA" >&2
printf '  cible   : %s\n' "$DEVICE" >&2
printf '  racine  : %s\n' "$PART" >&2
printf '  hote    : %s\n' "$HOSTNAME" >&2
printf '  fuseau  : %s\n' "$TIMEZONE" >&2
printf '  etendre : %s\n' "$([ "$EXPAND" = 1 ] && echo oui || echo non)" >&2
printf '  flash   : %s\n' "$([ "$FLASH_SDBOOT" = 1 ] && echo oui || echo non)" >&2
printf '  mot de passe root : %s\n' "$([ "$ROOT_PASSWORD" = 1 ] || [ -n "$ROOT_PASSWORD_FILE" ] && echo oui || echo NON)" >&2
if [ "$DRY_RUN" = 1 ]; then
    printf '\n[dry-run] aucune ecriture.\n' >&2
fi

if [ "$DRY_RUN" != 1 ] && [ "$ASSUME_YES" != 1 ]; then
    need_root
    a71_dg_confirm "$DEVICE"
fi

# --- ecriture -------------------------------------------------------------
if [ "$DRY_RUN" != 1 ]; then
    need_root
fi
a71_dg_echo "dd if=$IMAGE of=$DEVICE bs=4M conv=fsync status=progress"
if [ "$DRY_RUN" != 1 ]; then
    dd if="$IMAGE" of="$DEVICE" bs=4M conv=fsync status=progress ||
        die_code "$EXIT_WRITE" "ecriture dd echouee"
    sync
    IMAGE_SIZE=$(stat -c '%s' "$IMAGE")
    READBACK_SHA=$(head -c "$IMAGE_SIZE" "$DEVICE" | sha256sum | awk '{print $1}')
    [ "$READBACK_SHA" = "$IMAGE_SHA" ] ||
        die_code "$EXIT_WRITE" "relecture de la carte differente de l'image ($READBACK_SHA != $IMAGE_SHA)"
    say "relecture verifiee : $READBACK_SHA"
fi

# Les environnements de bureau montent automatiquement la partition des que
# le noyau relit la table. sfdisk/e2fsck refusent alors la cible (EBUSY).
# On detache explicitement la partition avant chaque operation critique.
unmount_part() {
    local part=$1 target
    while IFS= read -r target; do
        [ -n "$target" ] || continue
        umount "$target" 2>/dev/null || umount -l "$target" 2>/dev/null || true
    done < <(findmnt -rn -S "$part" -o TARGET 2>/dev/null || true)
    umount "$part" 2>/dev/null || umount -l "$part" 2>/dev/null || true
    if command -v swapoff >/dev/null 2>&1; then
        swapoff "$part" 2>/dev/null || true
    fi
    # udisks peut avoir monte la carte via le bus utilisateur.
    if command -v udisksctl >/dev/null 2>&1; then
        udisksctl unmount -b "$part" >/dev/null 2>&1 || true
    fi
    if command -v udevadm >/dev/null 2>&1; then
        udevadm settle 2>/dev/null || true
    fi
    if findmnt -rn -S "$part" -o TARGET 2>/dev/null | grep -q .; then
        say "attention : $part est encore monte apres demontage"
        findmnt -rn -S "$part" -o TARGET,OPTIONS >&2 || true
        if command -v fuser >/dev/null 2>&1; then
            fuser -vm "$part" >&2 2>/dev/null || true
        fi
    fi
}

# Verifie que la carte restitue un fs sain, pas seulement le SHA du dd. Une
# carte qui corrompt les bitmaps apres ecriture doit etre detectee avant
# d'ecrire la configuration.
verify_card_fs() {
    local part=$1 rc=0 log
    log=$(mktemp /tmp/a71-e2fsck-XXXXXXXX) || return 1
    unmount_part "$part"
    e2fsck -fn "$part" >"$log" 2>&1 || rc=$?
    if [ "$rc" -ne 0 ]; then
        say "e2fsck -fn code $rc sur $part :"
        sed -n '1,25p' "$log" >&2 || true
        rm -f "$log"
        return 1
    fi
    rm -f "$log"
    return 0
}

reread_partitions() {
    partprobe "$DEVICE" >/dev/null 2>&1 || true
    blockdev --rereadpt "$DEVICE" >/dev/null 2>&1 || true
    # Loop (tests e2e) : le noyau ne relit pas toujours la table via partprobe.
    if command -v partx >/dev/null 2>&1; then
        partx -u "$DEVICE" >/dev/null 2>&1 || true
    fi
    case "$DEVICE" in
        /dev/loop*)
            if command -v losetup >/dev/null 2>&1; then
                losetup -c "$DEVICE" >/dev/null 2>&1 || true
            fi
            ;;
    esac
    sleep 1
    local i
    for i in $(seq 1 30); do
        [ -b "$PART" ] && return 0
        sleep 1
    done
    return 1
}

a71_dg_echo "partprobe $DEVICE / attente de $PART"
if [ "$DRY_RUN" != 1 ]; then
    reread_partitions || die_code "$EXIT_WRITE" "partition $PART absente apres ecriture"
    unmount_part "$PART"
fi

# --- extension a toute la carte ------------------------------------------
if [ "$EXPAND" = 1 ]; then
    TOTAL_SECTORS=$(blockdev --getsz "$DEVICE")
    START_SECTOR=$(sfdisk -d "$DEVICE" | awk -v p="$PART" '
        $1 == p && match($0, /start= *[0-9]+/) {
            s = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", s); print s; exit }')
    [ -n "$START_SECTOR" ] || die_code "$EXIT_WRITE" "secteur de depart de $PART introuvable"
    NEW_SIZE=$((TOTAL_SECTORS - START_SECTOR))
    [ "$NEW_SIZE" -gt 0 ] || die_code "$EXIT_WRITE" "taille de partition invalide"
    a71_dg_echo "sfdisk -N 1 $DEVICE : start=$START_SECTOR size=$NEW_SIZE type=83"
    if [ "$DRY_RUN" != 1 ]; then
        unmount_part "$PART"
        printf '%s,%s,83\n' "$START_SECTOR" "$NEW_SIZE" |
            sfdisk --force --no-reread -N 1 "$DEVICE" >/dev/null ||
            die_code "$EXIT_WRITE" "redimensionnement de la table impossible"
        reread_partitions || die_code "$EXIT_WRITE" "partition $PART absente apres extension"
        unmount_part "$PART"
        # Verifier que le noyau voit la nouvelle taille avant resize2fs.
        i=0
        while [ "$i" -lt 30 ]; do
            [ "$(blockdev --getsz "$PART" 2>/dev/null || echo 0)" = "$NEW_SIZE" ] && break
            i=$((i + 1))
            sleep 1
        done
        [ "$(blockdev --getsz "$PART" 2>/dev/null || echo 0)" = "$NEW_SIZE" ] ||
            die_code "$EXIT_WRITE" "le noyau ne voit pas la nouvelle taille de $PART (demonte $PART puis relance)"
        rc=0
        for i in 1 2 3; do
            unmount_part "$PART"
            rc=0
            e2fsck -f -p "$PART" || rc=$?
            [ "$rc" -le 1 ] && break
            [ "$rc" -eq 8 ] || break
            sleep 2
        done
        [ "$rc" -le 1 ] ||
            die_code "$EXIT_WRITE" "e2fsck a echoue (code $rc) : $PART est probablement monte automatiquement ; fais 'sudo umount $PART' puis relance, ou utilise --no-expand"
        resize2fs "$PART" || die_code "$EXIT_WRITE" "resize2fs a echoue"
    fi
fi

# Monte la partition en ecriture et le prouve. Si un automontage l'a deja
# montee en lecture seule, le noyau reutilise ce superblock : un simple
# "mount -o rw" ne suffit pas, il faut remonter puis, en dernier recours,
# detacher/fsck/remonter. Sans ce controle, la configuration echoue avec
# "Systeme de fichiers accessible en lecture seulement".
mount_config_rw() {
    local part=$1 mnt=$2
    unmount_part "$part"
    mount -t ext4 -o rw "$part" "$mnt" ||
        die_code "$EXIT_CONFIG" "montage de $part impossible"
    if ( : >"$mnt/.a71-write-test" ) 2>/dev/null; then
        rm -f "$mnt/.a71-write-test"
        return 0
    fi
    mount -o remount,rw "$part" "$mnt" 2>/dev/null || true
    if ( : >"$mnt/.a71-write-test" ) 2>/dev/null; then
        rm -f "$mnt/.a71-write-test"
        return 0
    fi
    umount "$mnt" 2>/dev/null || umount -l "$mnt" 2>/dev/null || true
    unmount_part "$part"
    e2fsck -f -p "$part" >/dev/null 2>&1 || true
    mount -t ext4 -o rw "$part" "$mnt" ||
        die_code "$EXIT_CONFIG" "remontage de $part impossible"
    if ( : >"$mnt/.a71-write-test" ) 2>/dev/null; then
        rm -f "$mnt/.a71-write-test"
        return 0
    fi
    opts=$(findmnt -rn -S "$part" -o OPTIONS 2>/dev/null || true)
    findmnt -rn -S "$part" -o TARGET,OPTIONS >&2 2>/dev/null || true
    case "$opts" in
        *emergency_ro*)
            die_code "$EXIT_CONFIG" "le superblock ext4 de $part est en emergency_ro (erreur d'E/S ou ancien montage). Redemarre le PC, puis relance ; ou tue les processus qui tiennent la carte : sudo fuser -km $part"
            ;;
    esac
    die_code "$EXIT_CONFIG" "$part reste en lecture seule : il est probablement encore monte par l'automontage. Fais 'sudo umount $part' (ou ferme le gestionnaire de fichiers), verifie 'findmnt $part', puis relance."
}

set_sshd_option() {
    local key=$1 value=$2 file="$MNT/etc/ssh/sshd_config"
    [ -f "$file" ] || return 0
    if grep -qE "^[#[:space:]]*$key([[:space:]]|$)" "$file"; then
        sed -i -E "s|^[#[:space:]]*$key([[:space:]].*)?$|$key $value|" "$file"
    else
        printf '%s %s\n' "$key" "$value" >>"$file"
    fi
}

link_default() { ln -sfn "/etc/init.d/$1" "$MNT/etc/runlevels/default/$1"; }
unlink_default() { rm -f "$MNT/etc/runlevels/default/$1"; }

generate_ssh_host_keys() {
    local type key
    command -v ssh-keygen >/dev/null 2>&1 || {
        say "ssh-keygen absent : cles d'hote generees au premier boot"
        return 0
    }
    for type in ed25519 rsa; do
        key="$MNT/etc/ssh/ssh_host_${type}_key"
        [ -s "$key" ] && continue
        ssh-keygen -q -t "$type" -N "" -f "$key" >/dev/null 2>&1 ||
            die_code "$EXIT_CONFIG" "generation de la cle $type impossible"
        chmod 600 "$key"
        chmod 644 "$key.pub"
    done
}

# --- configuration du rootfs ---------------------------------------------
a71_dg_echo "mount -t ext4 $PART <tmp> puis configuration"
if [ "$DRY_RUN" != 1 ]; then
    unmount_part "$PART"
    MNT=$(mktemp -d /tmp/a71-sd-mnt-XXXXXXXX) || die_code "$EXIT_CONFIG" "point de montage impossible"
    # shellcheck disable=SC2317,SC2329 # appelee par le trap EXIT
    cleanup_mnt() {
        umount "$MNT" 2>/dev/null || true
        rmdir "$MNT" 2>/dev/null || true
    }
    trap cleanup_mnt EXIT
    verify_card_fs "$PART" ||
        die_code "$EXIT_WRITE" "la carte ne restitue pas un systeme de fichiers sain (e2fsck). L'image source est saine : carte/lecteur defectueux, ou partition encore occupee. Change de carte/lecteur puis relance."
    mount_config_rw "$PART" "$MNT"

    BACKUP_DIR="$MNT/root/a71-backups/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BACKUP_DIR"
    for rel in etc/hostname etc/hosts etc/timezone etc/resolv.conf \
        etc/ssh/sshd_config etc/shadow etc/passwd etc/group \
        etc/a71-gadget.conf etc/a71-net.conf; do
        [ -e "$MNT/$rel" ] || continue
        mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
        cp -a "$MNT/$rel" "$BACKUP_DIR/$rel"
    done
    chmod -R go-rwx "$BACKUP_DIR" 2>/dev/null || true
    say "sauvegarde configuration : /root/a71-backups/$(basename "$BACKUP_DIR")"

    [ -f "$MNT/etc/alpine-release" ] || die_code "$EXIT_CONFIG" "rootfs inattendu (alpine-release absent)"
    [ -f "$MNT/boot/Image-embedded" ] || die_code "$EXIT_CONFIG" "/boot/Image-embedded absent"
    [ -f "$MNT/boot/a71-headless.dtb" ] || die_code "$EXIT_CONFIG" "/boot/a71-headless.dtb absent"

    printf '%s\n' "$HOSTNAME" >"$MNT/etc/hostname"
    if ! grep -qE "[[:space:]]$HOSTNAME([[:space:]]|$)" "$MNT/etc/hosts"; then
        printf '127.0.1.1\t%s\n' "$HOSTNAME" >>"$MNT/etc/hosts"
    fi

    if [ -e "$MNT/usr/share/zoneinfo/$TIMEZONE" ]; then
        printf '%s\n' "$TIMEZONE" >"$MNT/etc/timezone"
        ln -sfn "/usr/share/zoneinfo/$TIMEZONE" "$MNT/etc/localtime"
    else
        say "fuseau inconnu dans le rootfs : $TIMEZONE (UTC conserve)"
    fi

    if [ -n "$KEYMAP" ]; then
        if [ -d "$MNT/usr/share/bkeymaps" ]; then
            printf 'KEYMAP="/usr/share/bkeymaps/%s.bmap.gz"\n' "$KEYMAP" \
                >"$MNT/etc/conf.d/loadkmap"
            ln -sfn /etc/init.d/loadkmap "$MNT/etc/runlevels/boot/loadkmap"
            say "keymap : $KEYMAP"
        else
            say "keymap ignore (bkeymaps absent du rootfs) : $KEYMAP"
        fi
    fi

    if [ -n "$DNS_SERVERS" ]; then
        : >"$MNT/etc/resolv.conf"
        for ns in $DNS_SERVERS; do
            printf 'nameserver %s\n' "$ns" >>"$MNT/etc/resolv.conf"
        done
        chmod 644 "$MNT/etc/resolv.conf"
    fi

    if [ "$NTP" = 1 ]; then
        link_default chronyd
    else
        unlink_default chronyd
    fi

    mkdir -p "$MNT/etc"
    {
        printf 'USB_ECM=%s\n' "$USB_NET"
        printf 'USB_SERIAL=%s\n' "$SERIAL_CONSOLE"
        printf 'SERIAL_BAUD=%s\n' "$SERIAL_BAUD"
    } >"$MNT/etc/a71-gadget.conf"
    {
        printf 'USB_NET=%s\n' "$USB_NET"
        printf 'USB0_ADDR=%s\n' "$USB0_ADDR"
        printf 'USB_DHCP=1\n'
        printf 'USB_INTERNET=%s\n' "$USB_INTERNET"
    } >"$MNT/etc/a71-net.conf"
    chmod 644 "$MNT/etc/a71-gadget.conf" "$MNT/etc/a71-net.conf"

    if [ "$USB_NET" = 1 ]; then
        link_default a71-net
    else
        unlink_default a71-net
        unlink_default a71-route
    fi
    if [ "$USB_NET" = 1 ] && [ "$USB_INTERNET" = 1 ]; then
        link_default a71-route
    else
        unlink_default a71-route
    fi
    if [ "$SERIAL_CONSOLE" = 1 ]; then
        link_default a71-console
    else
        unlink_default a71-console
    fi
    if [ "$USB_NET" = 1 ] || [ "$SERIAL_CONSOLE" = 1 ]; then
        link_default a71-usb
    else
        unlink_default a71-usb
    fi

    if [ "$SSH_SERVER" = none ]; then
        unlink_default sshd
        say "SSH desactive (--ssh-server none)"
    else
        link_default sshd
        generate_ssh_host_keys
        set_sshd_option Port "$SSH_PORT"
        set_sshd_option PermitRootLogin "$SSH_ROOT_LOGIN"
        set_sshd_option PubkeyAuthentication yes
        set_sshd_option PermitEmptyPasswords no
        if [ "$PASSWORD_AUTH" = 1 ]; then
            set_sshd_option PasswordAuthentication yes
            say "attention : authentification SSH par mot de passe activee"
        else
            set_sshd_option PasswordAuthentication no
        fi

        if [ -n "$SSH_KEY" ] && [ -f "$SSH_KEY" ]; then
            key=$(tr -d '\r\n' <"$SSH_KEY")
            case "$key" in
                ssh-* | ecdsa-* | sk-ssh-* | sk-ecdsa-*) ;;
                *) die_code "$EXIT_CONFIG" "cle publique invalide : $SSH_KEY" ;;
            esac
            mkdir -p "$MNT/root/.ssh"
            chmod 700 "$MNT/root/.ssh"
            touch "$MNT/root/.ssh/authorized_keys"
            grep -qxF "$key" "$MNT/root/.ssh/authorized_keys" ||
                printf '%s\n' "$key" >>"$MNT/root/.ssh/authorized_keys"
            chmod 600 "$MNT/root/.ssh/authorized_keys"
            chown 0:0 "$MNT/root/.ssh" "$MNT/root/.ssh/authorized_keys"
            say "cle SSH root installee depuis $SSH_KEY"
        else
            say "aucune cle SSH fournie : SSH par cle restera inutilisable"
        fi
    fi

    ROOTPASS=""
    if [ -n "$ROOT_PASSWORD_FILE" ]; then
        IFS= read -r ROOTPASS <"$ROOT_PASSWORD_FILE" || true
    elif [ "$ROOT_PASSWORD" = 1 ]; then
        printf 'Mot de passe root : ' >&2
        IFS= read -rs ROOTPASS || die_code "$EXIT_CONFIG" "lecture du mot de passe impossible"
        printf '\n' >&2
    fi
    if [ -n "$ROOT_PASSWORD_FILE" ] || [ "$ROOT_PASSWORD" = 1 ]; then
        [ -n "$ROOTPASS" ] || die_code "$EXIT_CONFIG" "mot de passe root vide refuse"
        command -v openssl >/dev/null 2>&1 || die_code "$EXIT_CONFIG" "openssl requis pour le mot de passe"
        hash=$(printf '%s\n' "$ROOTPASS" | openssl passwd -6 -stdin)
        awk -v h="$hash" 'BEGIN{FS=OFS=":"} $1=="root"{$2=h} {print}' \
            "$MNT/etc/shadow" >"$MNT/etc/shadow.new"
        mv "$MNT/etc/shadow.new" "$MNT/etc/shadow"
        chmod 600 "$MNT/etc/shadow"
        unset ROOTPASS hash
        say "mot de passe root applique"
    fi

    if [ -n "$USER_NAME" ]; then
        user_args=(--root "$MNT" --name "$USER_NAME" --groups "$USER_GROUPS")
        if [ -n "$SSH_KEY" ] && [ -f "$SSH_KEY" ] && [ "$SSH_SERVER" = openssh ]; then
            user_args+=(--ssh-key "$SSH_KEY")
        fi
        if [ -n "$USER_PASSWORD_FILE" ]; then
            user_args+=(--password-file "$USER_PASSWORD_FILE")
        fi
        python3 "$REPO_ROOT/scripts/internal/setup-user.py" "${user_args[@]}" ||
            die_code "$EXIT_CONFIG" "creation de l'utilisateur $USER_NAME impossible"
    fi

    {
        printf 'mode=disk-image\n'
        printf 'image=%s\n' "$(basename "$IMAGE")"
        printf 'image_sha256=%s\n' "$IMAGE_SHA"
        printf 'device=%s\n' "$DEVICE"
        printf 'hostname=%s\n' "$HOSTNAME"
        printf 'timezone=%s\n' "$TIMEZONE"
        printf 'ssh_server=%s\n' "$SSH_SERVER"
        printf 'ssh_port=%s\n' "$SSH_PORT"
        printf 'serial_console=%s\n' "$SERIAL_CONSOLE"
        printf 'usb_net=%s\n' "$USB_NET"
        printf 'usb0_addr=%s\n' "$USB0_ADDR"
        printf 'user=%s\n' "${USER_NAME:-none}"
        printf 'date=%s\n' "$(date -Is)"
    } >"$MNT/etc/a71-install"
    chmod 644 "$MNT/etc/a71-install"

    sync
    umount "$MNT" || die_code "$EXIT_CONFIG" "demontage impossible"
    rmdir "$MNT"
    verify_card_fs "$PART" ||
        die_code "$EXIT_CONFIG" "les ecritures de configuration ne se relisent pas proprement sur la carte (e2fsck) : carte/lecteur defectueux. L'image source est saine."
    trap - EXIT
    say "configuration appliquee : $HOSTNAME / $TIMEZONE"
fi

# --- flash U-Boot sdboot --------------------------------------------------
if [ "$FLASH_SDBOOT" = 1 ]; then
    flash_args=()
    [ -n "$UBOOT_IMAGE" ] && flash_args+=(--image "$UBOOT_IMAGE")
    [ -n "$BOOT_BACKUP" ] && flash_args+=(--boot-backup "$BOOT_BACKUP")
    [ "$DRY_RUN" = 1 ] && flash_args+=(--dry-run)
    [ "$ASSUME_YES" = 1 ] && flash_args+=(--yes)
    say "flash U-Boot : delegation a flash-uboot.sh"
    A71_INSTALL_PROG=$PROG exec "$REPO_ROOT/scripts/internal/flash-uboot.sh" "${flash_args[@]}"
fi

say "installation terminee sur $DEVICE"
say "boot a froid : SD inseree, USB debranche au demarrage"
say "console : /dev/ttyACM0 115200 (login root), SSH : ssh root@172.16.42.1"
exit "$EXIT_OK"
