#!/usr/bin/env bash
# shellcheck shell=bash
#
# host-deps.sh - dependances hote pour construire et installer le chemin
#                U-Boot/sdboot du Galaxy A71.
#
#   ./scripts/host-deps.sh check
#   ./scripts/host-deps.sh install          # apt/dnf/pacman si root ou sudo
#   ./scripts/host-deps.sh install --local  # secours Debian sans root
#
# Le mode --local telecharge uniquement les outils d'image/manipulation de
# disque (fdisk/sfdisk, kmod/depmod) dans build/tools/host, comme le fait le
# reste du depot. Les compilateurs (gcc, make, bison, flex) ne sont jamais
# extraits localement : ils doivent venir du systeme.
#
# Codes : 0 ok, 2 usage, 3 outils manquants, 4 installation impossible.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PROG=$(basename "$0")

LOCAL_TOOLS="$REPO_ROOT/build/tools/host"
export PATH="$LOCAL_TOOLS/localbin:$LOCAL_TOOLS/sbin:$LOCAL_TOOLS/usr/sbin:$PATH"
export LD_LIBRARY_PATH="$LOCAL_TOOLS/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"

EXIT_OK=0
EXIT_USAGE=2
EXIT_MISSING=3
EXIT_INSTALL=4

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - dependances hote du projet A71

Usage
  $PROG check
  $PROG install [--local]

Options
  --local   sans root : extrait fdisk/sfdisk et kmod/depmod dans
            build/tools/host (Debian/Ubuntu uniquement)
  -h, --help

Outils bloquants : bash awk sed grep tar gzip xz git make gcc bison flex bc
  xxd cpio curl python3 openssl sha256sum findmnt lsblk dd mke2fs debugfs
  e2fsck dumpe2fs resize2fs sfdisk partprobe blockdev depmod
Optionnel : heimdall (flash), qemu-aarch64-static (legacy), rsync
EOF
}

# Outils requis pour le build + l'installation.
REQUIRED_TOOLS=(
    bash awk sed grep tar gzip xz git make gcc bison flex bc xxd cpio curl
    python3 perl file openssl sha256sum findmnt lsblk dd
    mke2fs debugfs e2fsck dumpe2fs resize2fs sfdisk blockdev depmod
)
OPTIONAL_TOOLS=(heimdall rsync)

missing_required() {
    local t
    for t in "${REQUIRED_TOOLS[@]}"; do
        command -v "$t" >/dev/null 2>&1 || printf '%s\n' "$t"
    done
}

missing_optional() {
    local t
    for t in "${OPTIONAL_TOOLS[@]}"; do
        command -v "$t" >/dev/null 2>&1 || printf '%s\n' "$t"
    done
}

cmd_check() {
    local missing
    missing=$(missing_required)
    if [ -z "$missing" ]; then
        say "tous les outils requis sont presents"
        local opt
        opt=$(missing_optional)
        if [ -n "$opt" ]; then
            say "optionnels absents : $(printf '%s\n' "$opt" | tr '\n' ' ')"
        fi
        return "$EXIT_OK"
    fi
    say "outils requis absents :"
    printf '%s\n' "$missing" | while IFS= read -r t; do
        [ -n "$t" ] && printf '  %s\n' "$t" >&2
    done
    say "lance : sudo $PROG install"
    return "$EXIT_MISSING"
}

pkg_manager() {
    if command -v apt-get >/dev/null 2>&1; then printf 'apt\n'
    elif command -v dnf >/dev/null 2>&1; then printf 'dnf\n'
    elif command -v pacman >/dev/null 2>&1; then printf 'pacman\n'
    else printf 'unknown\n'
    fi
}

run_root() {
    if [ "$(id -u)" = 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        die_code "$EXIT_INSTALL" "root ou sudo requis pour installer les paquets"
    fi
}

# Secours Debian sans root : uniquement les binaires d'image/disque.
install_local_debian() {
    command -v apt-get >/dev/null 2>&1 ||
        die_code "$EXIT_INSTALL" "--local exige apt-get (Debian/Ubuntu)"
    command -v dpkg-deb >/dev/null 2>&1 ||
        die_code "$EXIT_INSTALL" "--local exige dpkg-deb"
    mkdir -p "$LOCAL_TOOLS/debs" "$LOCAL_TOOLS/localbin"
    (
        cd "$LOCAL_TOOLS/debs"
        apt-get download fdisk kmod libkmod2 >/dev/null 2>&1 ||
            die_code "$EXIT_INSTALL" "apt-get download fdisk/kmod impossible"
        for deb in fdisk_*.deb kmod_*.deb libkmod2_*.deb; do
            [ -f "$deb" ] || continue
            dpkg-deb -x "$deb" "$LOCAL_TOOLS"
        done
    )
    # kmod est multi-applets : un lien nomme depmod est necessaire.
    if [ -x "$LOCAL_TOOLS/bin/kmod" ]; then
        ln -sf ../bin/kmod "$LOCAL_TOOLS/localbin/depmod"
    elif [ -x "$LOCAL_TOOLS/usr/bin/kmod" ]; then
        ln -sf ../usr/bin/kmod "$LOCAL_TOOLS/localbin/depmod"
    fi
    say "outils locaux extraits dans build/tools/host"
    say "ajoute au PATH : export PATH=$LOCAL_TOOLS/localbin:$LOCAL_TOOLS/sbin:$LOCAL_TOOLS/usr/sbin:\$PATH"
}

cmd_install() {
    local local_mode=0
    case "${1:-}" in
        --local) local_mode=1 ;;
        '') ;;
        -h | --help) usage; exit 0 ;;
        *) usage_error "option inconnue : $1" ;;
    esac

    if [ "$local_mode" = 1 ]; then
        install_local_debian
        cmd_check
        return
    fi

    local pm
    pm=$(pkg_manager)
    case "$pm" in
        apt)
            run_root apt-get update
            run_root apt-get install -y \
                build-essential git bison flex bc xxd cpio gzip xz-utils \
                curl python3 openssl e2fsprogs fdisk kmod rsync
            ;;
        dnf)
            run_root dnf install -y \
                gcc gcc-c++ make git bison flex bc vim-common cpio gzip xz \
                curl python3 openssl e2fsprogs util-linux kmod rsync
            ;;
        pacman)
            run_root pacman -Sy --needed --noconfirm \
                base-devel git bison flex bc xxd cpio gzip xz curl python \
                openssl e2fsprogs util-linux kmod rsync
            ;;
        *)
            die_code "$EXIT_INSTALL" "gestionnaire de paquets inconnu ; installe manuellement les outils listes par '$PROG check'"
            ;;
    esac
    cmd_check
}

MODE=${1:-check}
shift || true
case "$MODE" in
    check) cmd_check ;;
    install) cmd_install "$@" ;;
    -h | --help) usage ;;
    *) usage_error "commande inconnue : $MODE (check|install)" ;;
esac
