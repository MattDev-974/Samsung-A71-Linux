#!/usr/bin/env bash
# shellcheck shell=bash
#
# flash-uboot.sh - flashe U-Boot sdboot sur la partition BOOT du telephone.
#
#   sudo ./install.sh flash
#   sudo ./install.sh flash --boot-backup ~/boot-backup.img
#   sudo ./install.sh flash --image out/uboot/sdboot/boot-uboot-sdboot.img
#
# Le telephone doit etre en Download mode (Volume Haut + Bas + USB).
# Aucune autre partition n'est touchee.
#
# Codes : 0 ok, 2 usage, 3 image, 4 materiel, 5 flash, 7 sauvegarde absente.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
PROG=${A71_INSTALL_PROG:-$(basename "$0")}

EXIT_OK=0
EXIT_USAGE=2
EXIT_IMAGE=3
EXIT_DEVICE=4
EXIT_FLASH=5
EXIT_BACKUP=7

BOOT_PARTITION_SIZE=67108864

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
warn() { printf '\033[1;33m%s: %s\033[0m\n' "$PROG" "$*" >&2; }
err() { printf '\033[1;31m%s: %s\033[0m\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - flasher U-Boot sur la partition BOOT

Usage
  sudo ./install.sh flash [--image FILE] [--boot-backup FILE]
                          [--variant NAME] [--yes] [--dry-run]

Options
  --image FILE       image U-Boot (defaut out/uboot/sdboot/boot-uboot-sdboot.img)
  --variant NAME     variante attendue : base|debug|safe|sdboot (defaut sdboot)
  --boot-backup FILE sauvegarde de BOOT existante (hash affiche)
  --yes              ne pas redemander FLASH (la sauvegarde reste exigee)
  --dry-run          affiche la commande, ne flashe rien
  -h, --help

Sans --boot-backup, il faut taper SANS-SAUVEGARDE en plus de FLASH.
EOF
}

IMAGE=""
VARIANT=sdboot
BOOT_BACKUP=""
ASSUME_YES=0
DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --image) [ $# -ge 2 ] || usage_error "--image attend un fichier"; IMAGE=$2; shift ;;
        --variant) [ $# -ge 2 ] || usage_error "--variant attend un nom"; VARIANT=$2; shift ;;
        --boot-backup) [ $# -ge 2 ] || usage_error "--boot-backup attend un fichier"; BOOT_BACKUP=$2; shift ;;
        --yes) ASSUME_YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) usage_error "option inconnue : $1" ;;
    esac
    shift
done

case "$VARIANT" in
    base | debug | safe | sdboot) ;;
    *) usage_error "variante inconnue : $VARIANT" ;;
esac

IMAGE=${IMAGE:-"$REPO_ROOT/out/uboot/sdboot/boot-uboot-sdboot.img"}
[ -f "$IMAGE" ] || die_code "$EXIT_IMAGE" "image U-Boot absente : $IMAGE (lance ./build.sh --only uboot)"
[ ! -L "$IMAGE" ] || die_code "$EXIT_IMAGE" "image est un lien symbolique : $IMAGE"

# Validation du contrat boot.img AVANT tout appel a heimdall.
CHECK="$REPO_ROOT/scripts/check-uboot-image.py"
[ -f "$CHECK" ] || die_code "$EXIT_IMAGE" "validateur absent : $CHECK"
python3 "$CHECK" --image "$IMAGE" --variant "$VARIANT" ||
    die_code "$EXIT_IMAGE" "image U-Boot refusee par le validateur (variante $VARIANT)"

HEIMDALL=${A71_HEIMDALL:-}
if [ -z "$HEIMDALL" ]; then
    for candidate in \
        "$REPO_ROOT/build/tools/heimdall/bin/heimdall" \
        "$REPO_ROOT/build/tools/heimdall/heimdall" \
        "$REPO_ROOT/dist/heimdall"; do
        if [ -x "$candidate" ]; then
            HEIMDALL=$candidate
            break
        fi
    done
fi
SYSTEM_HEIMDALL=0
if [ -z "$HEIMDALL" ]; then
    HEIMDALL=$(command -v heimdall 2>/dev/null || true)
    SYSTEM_HEIMDALL=1
fi
if [ -z "$HEIMDALL" ] || [ ! -x "$HEIMDALL" ]; then
    die_code "$EXIT_DEVICE" "heimdall introuvable (lance ./build.sh --only heimdall ou installe heimdall-flash)"
fi
if [ "$SYSTEM_HEIMDALL" = 1 ]; then
    warn "heimdall du systeme utilise : $HEIMDALL (compile-le avec ./build.sh --only heimdall)"
elif [ "$HEIMDALL" = "$REPO_ROOT/dist/heimdall" ]; then
    warn "binaire dist/heimdall deprecie : prefere build/tools/heimdall/bin/heimdall"
fi

say "image : $IMAGE"
say "taille : $(stat -c '%s' "$IMAGE") octets"
say "sha256 : $(sha256sum "$IMAGE" | awk '{print $1}')"
say "variante : $VARIANT"
say "heimdall : $HEIMDALL"

if [ -n "$BOOT_BACKUP" ]; then
    [ -f "$BOOT_BACKUP" ] || die_code "$EXIT_BACKUP" "sauvegarde de BOOT absente : $BOOT_BACKUP"
    [ -s "$BOOT_BACKUP" ] || die_code "$EXIT_BACKUP" "sauvegarde de BOOT vide : $BOOT_BACKUP"
    backup_size=$(stat -c '%s' "$BOOT_BACKUP")
    say "sauvegarde BOOT : $BOOT_BACKUP"
    say "  taille : $backup_size octets"
    say "  sha256 : $(sha256sum "$BOOT_BACKUP" | awk '{print $1}')"
    if [ "$backup_size" != "$BOOT_PARTITION_SIZE" ]; then
        warn "taille differente de $BOOT_PARTITION_SIZE octets (partition BOOT attendue)"
    fi
else
    err "AUCUNE SAUVEGARDE DE BOOT FOURNIE."
    err "Heimdall ne sait pas relire une partition : sans sauvegarde, le retour"
    err "a Android depend d'une image conservee ailleurs."
    err "Procedure : docs/FLASH-AND-ROLLBACK.md"
fi

if [ "$DRY_RUN" = 1 ]; then
    say "[dry-run] $HEIMDALL flash --BOOT $IMAGE"
    [ -z "$BOOT_BACKUP" ] && say "[dry-run] confirmation SANS-SAUVEGARDE exigee"
    exit "$EXIT_OK"
fi

[ "$(id -u)" = 0 ] || die_code "$EXIT_DEVICE" "root requis (relance avec sudo)"
command -v lsusb >/dev/null 2>&1 || die_code "$EXIT_DEVICE" "lsusb requis pour detecter le Download mode"

if [ -z "$BOOT_BACKUP" ]; then
    printf '\nPour continuer SANS sauvegarde de BOOT, tape exactement SANS-SAUVEGARDE puis Entree : ' >&2
    IFS= read -r answer || die_code "$EXIT_BACKUP" "confirmation impossible (entree standard fermee)"
    [ "$answer" = "SANS-SAUVEGARDE" ] ||
        die_code "$EXIT_BACKUP" "flash refuse : aucune sauvegarde de BOOT"
fi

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
