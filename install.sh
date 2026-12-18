#!/usr/bin/env bash
# shellcheck shell=bash
#
# install.sh - point d'entree unique pour installer le Galaxy A71.
#
#   ./install.sh                     menu
#   ./install.sh build               compiler (build.sh)
#   ./install.sh setup               assistant setup Alpine (setup.sh)
#   ./install.sh flash               flasher U-Boot (flash-uboot.sh)
#   ./install.sh all                 compiler puis installer
#   ./install.sh sd /dev/sdX         ancien chemin non interactif
#
# Les options du mode sd sont celles de scripts/internal/install-disk.sh :
#   --hostname, --timezone, --ssh-key, --root-password, --root-password-file,
#   --no-expand, --flash-sdboot, --password-auth, --verify-only, --dry-run,
#   --yes.
#
# Les options du mode flash sont celles de scripts/internal/flash-uboot.sh :
#   --image, --boot-backup, --yes, --dry-run.

set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
PROG=$(basename "$0")

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
die() { say "$*"; exit 1; }

usage() {
    cat <<EOF
$PROG - installateur Galaxy A71 (U-Boot/sdboot)

Usage
  $PROG                         menu interactif
  $PROG build [options]         compiler avec build.sh
  $PROG setup [options]         assistant setup Alpine (setup.sh)
  $PROG flash [options]         flasher U-Boot sdboot (flash-uboot.sh)
  $PROG all [options build]     compiler puis assistant setup
  $PROG sd DEV [options]        ancien chemin non interactif

Mode sd
  --device DEV          carte SD (ou positionnel : $PROG sd /dev/sdX)
  --image FILE          image disque (defaut work/sdcard/a71-sd.img)
  --hostname NAME       nom d'hote (defaut a71)
  --timezone TZ         fuseau (defaut UTC)
  --ssh-key FILE        cle publique root
  --root-password       demander un mot de passe root
  --root-password-file FILE  mot de passe root depuis un fichier
  --password-auth       autoriser SSH par mot de passe
  --no-expand           ne pas etendre A71ROOT a toute la carte
  --flash-sdboot        flasher U-Boot apres installation
  --uboot-image FILE    image U-Boot a flasher
  --boot-backup FILE    sauvegarde de BOOT exigee pour le flash
  --verify-only         verifications seules
  --dry-run             afficher sans ecrire
  --yes                 ne pas redemander le peripherique

Options supplementaires (setup.sh interactif)
  --keymap, --dns, --ntp, --user, --user-groups, --ssh-server,
  --ssh-port, --ssh-root-login, --serial-console, --usb-net,
  --usb-internet, --usb0-addr

Mode flash
  --image FILE          image U-Boot (defaut out/uboot/sdboot/...)
  --boot-backup FILE    sauvegarde de BOOT existante
  --yes                 confirmation automatique
  --dry-run             afficher sans flasher

Construire l'image : ./build.sh
EOF
}

usage_error() {
    say "$*"
    printf 'Utilise --help.\n' >&2
    exit 2
}

menu() {
    printf '\nA71 - installateur U-Boot/sdboot\n' >&2
    printf '  1) compiler le noyau, U-Boot et/ou l image (./build.sh)\n' >&2
    printf '  2) installer/configurer une carte (./setup.sh)\n' >&2
    printf '  3) flasher U-Boot sdboot (./flash-uboot.sh)\n' >&2
    printf '  4) compiler puis installer\n' >&2
    printf '  5) quitter\n' >&2
    printf 'Choix : ' >&2
    local c
    IFS= read -r c || c=5
    case "$c" in
        1) exec "$ROOT/build.sh" ;;
        2) exec "$ROOT/setup.sh" ;;
        3) exec "$ROOT/flash-uboot.sh" ;;
        4) "$ROOT/build.sh" && exec "$ROOT/setup.sh" ;;
        5 | q | Q) exit 0 ;;
        *) die "choix invalide : $c" ;;
    esac
}

CMD=${1:-}
case "$CMD" in
    -h | --help) usage; exit 0 ;;
    "" | menu) menu ;;
    sd)
        shift
        args=()
        if [ "$#" -ge 1 ] && [ "${1#-}" = "$1" ]; then
            args+=(--device "$1")
            shift
        fi
        export A71_INSTALL_PROG=install.sh
        if [ "${#args[@]}" -gt 0 ]; then
            exec "$ROOT/scripts/internal/install-disk.sh" "${args[@]}" "$@"
        fi
        exec "$ROOT/scripts/internal/install-disk.sh" "$@"
        ;;
    build)
        shift
        exec "$ROOT/build.sh" "$@"
        ;;
    setup)
        shift
        exec "$ROOT/setup.sh" "$@"
        ;;
    flash)
        shift
        exec "$ROOT/flash-uboot.sh" "$@"
        ;;
    all)
        shift
        "$ROOT/build.sh" "$@"
        exec "$ROOT/setup.sh"
        ;;
    -*)
        usage_error "option inconnue : $CMD"
        ;;
    *)
        usage_error "commande inconnue : $CMD"
        ;;
esac
