#!/usr/bin/env bash
# shellcheck shell=bash
#
# flash-uboot.sh - flashe U-Boot sdboot sur la partition BOOT du telephone.
#
#   sudo ./scripts/flash-uboot.sh
#   sudo ./scripts/flash-uboot.sh --image out/uboot/sdboot/boot-uboot-sdboot-UNTESTED.img
#
# Le telephone doit etre en Download mode (Volume Haut + Bas + USB).
# Aucune autre partition n'est touchee.
#
# Codes : 0 ok, 2 usage, 3 image, 4 materiel, 5 flash.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
PROG=${A71_INSTALL_PROG:-$(basename "$0")}

EXIT_OK=0
EXIT_USAGE=2
EXIT_IMAGE=3
EXIT_DEVICE=4
EXIT_FLASH=5

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - flasher U-Boot sdboot (partition BOOT)

Usage
  sudo $PROG [--image FILE] [--yes] [--dry-run]

Options
  --image FILE  image U-Boot (defaut out/uboot/sdboot/boot-uboot-sdboot-UNTESTED.img)
  --yes         confirmation automatique
  --dry-run     affiche la commande, ne flashe rien
  -h, --help
EOF
}

IMAGE=""
ASSUME_YES=0
DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --image) [ $# -ge 2 ] || usage_error "--image attend un fichier"; IMAGE=$2; shift ;;
        --yes) ASSUME_YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) usage_error "option inconnue : $1" ;;
    esac
    shift
done

IMAGE=${IMAGE:-"$REPO_ROOT/out/uboot/sdboot/boot-uboot-sdboot-UNTESTED.img"}
[ -f "$IMAGE" ] || die_code "$EXIT_IMAGE" "image U-Boot absente : $IMAGE (lance scripts/build-all.sh --only uboot)"
[ ! -L "$IMAGE" ] || die_code "$EXIT_IMAGE" "image est un lien symbolique : $IMAGE"

HEIMDALL=$(command -v heimdall 2>/dev/null || true)
if [ -z "$HEIMDALL" ] && [ -x "$REPO_ROOT/dist/heimdall" ]; then
    HEIMDALL="$REPO_ROOT/dist/heimdall"
fi
if [ -z "$HEIMDALL" ] || [ ! -x "$HEIMDALL" ]; then
    die_code "$EXIT_DEVICE" "heimdall introuvable (installe heimdall-flash ou utilise dist/heimdall)"
fi

say "image : $IMAGE"
say "taille : $(stat -c '%s' "$IMAGE") octets"
say "sha256 : $(sha256sum "$IMAGE" | awk '{print $1}')"

if [ "$DRY_RUN" = 1 ]; then
    say "[dry-run] $HEIMDALL flash --BOOT $IMAGE"
    exit "$EXIT_OK"
fi

[ "$(id -u)" = 0 ] || die_code "$EXIT_DEVICE" "root requis (relance avec sudo)"

say "branche le telephone en Download mode (Volume Haut + Bas + USB)"
i=0
while [ "$i" -lt 60 ]; do
    if lsusb 2>/dev/null | grep -q '04e8:685d'; then
        break
    fi
    i=$((i + 5))
    sleep 5
done
lsusb 2>/dev/null | grep -q '04e8:685d' ||
    die_code "$EXIT_DEVICE" "telephone non detecte en Download mode (04e8:685d)"

if [ "$ASSUME_YES" != 1 ]; then
    printf 'Pour confirmer le flash de BOOT, tape FLASH : ' >&2
    IFS= read -r answer || die_code "$EXIT_DEVICE" "confirmation impossible"
    [ "$answer" = "FLASH" ] || die_code "$EXIT_DEVICE" "confirmation refusee"
fi

"$HEIMDALL" flash --BOOT "$IMAGE" || die_code "$EXIT_FLASH" "heimdall a echoue"
say "flash termine ; debranche le cable et demarre"
exit "$EXIT_OK"
