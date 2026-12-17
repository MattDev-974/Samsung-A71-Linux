#!/usr/bin/env bash
# uboot-diag.sh - collecte les diagnostics U-Boot A71 via fastboot USB.
#
# A utiliser quand l'appareil est en fastboot U-Boot (variantes debug/safe) :
#   * sauvegarde `fastboot getvar all` ;
#   * vide le buffer de console (CONFIG_CONSOLE_RECORD + oem console) ;
#   * lance une serie de commandes U-Boot en lecture seule via `oem run`
#     et recupere leur sortie dans la console.
#
# Aucun flash, aucune ecriture sur l'appareil. Les commandes jugees
# destructrices sont refusees.
#
# Usage :
#   scripts/uboot-diag.sh [--out DIR] [--serial SERIAL] [--dry-run]
#                         [--command "une commande"] [--no-default-commands]

set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/common.sh
. "$ROOT/scripts/common.sh"

PROG=$(basename "$0")

OUT=""
SERIAL=""
DRY_RUN=0
DEFAULT_COMMANDS=1
EXTRA_COMMANDS=()

usage() {
    cat <<EOF
$PROG - diagnostics U-Boot A71 via fastboot USB (lecture seule)

Usage
  $PROG [--out DIR] [--serial SERIAL] [--dry-run]
        [--command "commande U-Boot"]... [--no-default-commands]

Sorties : DIR/getvar.txt, DIR/console.log, DIR/commands.log
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit 0 ;;
        --out) [ $# -ge 2 ] || die "--out attend un repertoire"; OUT=$2; shift ;;
        --serial) [ $# -ge 2 ] || die "--serial attend une valeur"; SERIAL=$2; shift ;;
        --dry-run) DRY_RUN=1 ;;
        --command) [ $# -ge 2 ] || die "--command attend une commande"; EXTRA_COMMANDS+=("$2"); shift ;;
        --no-default-commands) DEFAULT_COMMANDS=0 ;;
        *) die "option inconnue : $1 (voir --help)" ;;
    esac
    shift
done

command -v date >/dev/null 2>&1 || die "date absent"
if [ "$DRY_RUN" = 0 ]; then
    command -v fastboot >/dev/null 2>&1 ||
        die "fastboot absent (paquet android-tools-fastboot)"
fi
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT=${OUT:-$ROOT/out/uboot/diag-$STAMP}
mkdir -p "$OUT"
GETVAR="$OUT/getvar.txt"
CONSOLE="$OUT/console.log"
COMMANDS="$OUT/commands.log"
: >"$CONSOLE"
: >"$COMMANDS"

FB=(fastboot)
if [ -n "$SERIAL" ]; then
    FB+=(-s "$SERIAL")
fi

fb() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '[dry-run] %s\n' "${FB[*]} $*"
        return 0
    fi
    timeout 60 "${FB[@]}" "$@"
}

check_device() {
    local devices
    if [ "$DRY_RUN" = 1 ]; then
        info "[dry-run] vérification de fastboot devices"
        return 0
    fi
    devices=$(timeout 20 "${FB[@]}" devices | awk 'NF {print $1}')
    [ -n "$devices" ] ||
        die "aucun appareil fastboot (U-Boot démarré ? câble ? droits USB ? essayer sudo)"
    info "appareil(s) fastboot : $(printf '%s' "$devices" | tr '\n' ' ')"
}

# Refuse les commandes qui ecrivent ou redemarrent l'appareil.
is_safe_command() {
    local cmd lower
    cmd=$1
    lower=$(printf '%s' "$cmd" | tr '[:upper:]' '[:lower:]')
    case " $lower " in
        *" flash "* | *" erase "* | *" write "* | *" reset "* | \
            *" poweroff "* | *" saveenv "* | *" fastboot "* | *" ums "*)
            return 1
            ;;
    esac
    return 0
}

# Vide la console U-Boot (multiresponse : le client fastboot enchaine les
# lignes jusqu'a OKAY). Le contenu est ajoute a console.log.
drain_console() {
    local label=$1 output
    printf '\n===== console apres : %s =====\n' "$label" >>"$CONSOLE"
    if [ "$DRY_RUN" = 1 ]; then
        printf '[dry-run] %s oem console\n' "${FB[*]}" >>"$CONSOLE"
        return 0
    fi
    output=$(timeout 60 "${FB[@]}" oem console 2>&1 || true)
    printf '%s\n' "$output" >>"$CONSOLE"
    printf '%s\n' "$output"
}

run_command() {
    local cmd=$1
    if ! is_safe_command "$cmd"; then
        warn "commande refusee (destructrice) : $cmd"
        printf 'REFUSEE : %s\n' "$cmd" >>"$COMMANDS"
        return 0
    fi
    printf '%s oem run:%q\n' "${FB[*]}" "$cmd" >>"$COMMANDS"
    info "oem run : $cmd"
    # Fastboot attend deux arguments : "oem" puis "run:<commande>".
    # Un seul argument "oem run:<commande>" n'exécute rien.
    fb oem "run:$cmd" >/dev/null 2>&1 || warn "échec de oem run : $cmd"
    sleep 1
    drain_console "$cmd" >/dev/null
}

check_device

info "sortie : $OUT"
if [ "$DRY_RUN" = 0 ]; then
    fb getvar all >"$GETVAR" 2>&1 || warn "getvar all incomplet (voir $GETVAR)"
fi
drain_console "demarrage"

if [ "$DEFAULT_COMMANDS" = 1 ]; then
    while IFS= read -r cmd; do
        [ -n "$cmd" ] || continue
        run_command "$cmd"
    done <<'EOF'
version
bdinfo
mmc list
mmc rescan
mmc dev 2
mmc info
part list mmc 2
regulator list
fdt addr $fdtcontroladdr
fdt print /memory
fdt print /chosen
fdt print /soc@0/mmc@8804000
fdt print /soc@0/usb@a6f8800
EOF
fi

for cmd in "${EXTRA_COMMANDS[@]}"; do
    run_command "$cmd"
done

drain_console "fin"
info "getvar   : $GETVAR"
info "console  : $CONSOLE"
info "commandes: $COMMANDS"
info "aucune écriture effectuée"
