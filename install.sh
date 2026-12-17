#!/usr/bin/env bash
# shellcheck shell=bash
#
# install.sh - point d'entree unique pour installer le Galaxy A71.
#
#   ./install.sh                     menu
#   ./install.sh sd /dev/sdX         installer sur la carte SD
#   ./install.sh flash               flasher U-Boot sdboot
#   ./install.sh all                 construire puis installer
#
# Les options du mode sd sont celles de scripts/internal/install-disk.sh :
#   --hostname, --timezone, --ssh-key, --no-expand, --flash-sdboot,
#   --root-password, --password-auth, --verify-only, --dry-run, --yes.
#
# Les anciens drapeaux de l'installateur uniLoader (--check, --dry-run
# --profile, --version, ...) sont transmis a installer.py pour compatibilite.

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
  $PROG sd DEV [options]        installer sur une carte SD
  $PROG flash [options]         flasher U-Boot sdboot sur BOOT
  $PROG all [options build]     construire puis installer

Mode sd
  --device DEV          carte SD (ou positionnel : $PROG sd /dev/sdX)
  --image FILE          image disque (defaut work/sdcard/a71-sd.img)
  --hostname NAME       nom d'hote (defaut a71)
  --timezone TZ         fuseau (defaut UTC)
  --ssh-key FILE        cle publique root
  --root-password       demander un mot de passe root
  --password-auth       autoriser SSH par mot de passe
  --no-expand           ne pas etendre A71ROOT a toute la carte
  --flash-sdboot        flasher U-Boot apres installation
  --uboot-image FILE    image U-Boot a flasher
  --verify-only         verifications seules
  --dry-run             afficher sans ecrire
  --yes                 ne pas redemander le peripherique

Mode flash
  --image FILE          image U-Boot (defaut out/uboot/sdboot/...)
  --yes                 confirmation automatique
  --dry-run             afficher sans flasher

Construire l'image : ./build.sh
Ancien chemin uniLoader : $PROG --help-legacy
EOF
}

# Compatibilite avec les anciens tests : la fonction doit propager le code.
manifest_get_or_default() {
    local rc=0
    manifest_get "$1" "$2" || rc=$?
    return "$rc"
}

legacy() {
    exec python3 "$ROOT/installer.py" "$@"
}

menu() {
    printf '\nA71 - installateur U-Boot/sdboot\n' >&2
    printf '  1) construire l image SD (./build.sh)\n' >&2
    printf '  2) installer sur la carte SD\n' >&2
    printf '  3) flasher U-Boot sdboot\n' >&2
    printf '  4) construire puis installer\n' >&2
    printf '  5) quitter\n' >&2
    printf 'Choix : ' >&2
    local c
    IFS= read -r c || c=5
    case "$c" in
        1) exec "$ROOT/build.sh" ;;
        2) exec "$ROOT/install.sh" sd ;;
        3) exec "$ROOT/install.sh" flash ;;
        4) exec "$ROOT/install.sh" all ;;
        5 | q | Q) exit 0 ;;
        *) die "choix invalide : $c" ;;
    esac
}

CMD=${1:-}
case "$CMD" in
    -h | --help) usage; exit 0 ;;
    --help-legacy) legacy --help ;;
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
    flash)
        shift
        export A71_INSTALL_PROG=install.sh
        exec "$ROOT/scripts/internal/flash-uboot.sh" "$@"
        ;;
    all)
        shift
        "$ROOT/build.sh" "$@"
        exec "$ROOT/install.sh" sd
        ;;
    -*)
        # Ancien installateur I2 (uniLoader) : compatibilite des tests/CLI.
        legacy "$@"
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
