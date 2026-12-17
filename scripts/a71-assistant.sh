#!/usr/bin/env bash
# shellcheck shell=bash
#
# a71-assistant.sh - point d'entree simple pour le chemin U-Boot/sdboot.
#
#   ./scripts/a71-assistant.sh                 menu
#   ./scripts/a71-assistant.sh build           reconstruire toute la chaine
#   ./scripts/a71-assistant.sh install         installer sur la carte SD
#   ./scripts/a71-assistant.sh flash           flasher U-Boot sdboot
#   ./scripts/a71-assistant.sh all             build puis install
#
# L'installation et le flash demandent root ; le script relance via sudo.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PROG=$(basename "$0")

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
die() { say "$*"; exit 1; }

usage() {
    cat <<EOF
$PROG - assistant A71 (U-Boot/sdboot)

Usage
  $PROG [menu|build|install|flash|all] [options]

Commandes
  menu       menu interactif (defaut)
  build      reconstruit noyau, U-Boot, rootfs et image SD
  install    installe l'image SD avec configuration
  flash      flashe U-Boot sdboot sur BOOT
  all        build puis install

Options transmises a build : --install-deps, --force, --jobs N
EOF
}

default_timezone() {
    if [ -f /etc/timezone ]; then
        tr -d '\r\n' </etc/timezone
    elif command -v timedatectl >/dev/null 2>&1; then
        timedatectl show -p Timezone --value 2>/dev/null || printf 'UTC\n'
    else
        printf 'UTC\n'
    fi
}

as_root() {
    if [ "$(id -u)" = 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        die "root ou sudo requis"
    fi
}

cmd_build() {
    local args=()
    local a
    for a in "$@"; do
        case "$a" in
            --install-deps | --force) args+=("$a") ;;
            --jobs) ;;
            --jobs=*) args+=("$a") ;;
            *) die "option build inconnue : $a" ;;
        esac
    done
    "$REPO_ROOT/scripts/build-all.sh" "${args[@]}"
}

cmd_install() {
    local host tz key
    local flash=0 password=0
    printf 'Nom d hote [a71] : ' >&2
    IFS= read -r host || host=""
    host=${host:-a71}
    tz=$(default_timezone)
    printf 'Fuseau [%s] : ' "$tz" >&2
    IFS= read -r ans || ans=""
    tz=${ans:-$tz}
    key=${A71_SSH_KEY:-$HOME/.ssh/id_ed25519.pub}
    if [ -f "$key" ]; then
        printf 'Cle SSH [%s] : ' "$key" >&2
    else
        printf 'Cle SSH (vide = aucune) : ' >&2
    fi
    IFS= read -r ans || ans=""
    key=${ans:-$key}
    printf 'Mot de passe root pour la console ? [o/N] ' >&2
    IFS= read -r ans || ans=""
    case "$ans" in o | O | y | Y) password=1 ;; esac
    printf 'Flasher U-Boot sdboot apres installation ? [o/N] ' >&2
    IFS= read -r ans || ans=""
    case "$ans" in o | O | y | Y) flash=1 ;; esac

    local args=(--hostname "$host" --timezone "$tz" --yes)
    [ -n "$key" ] && args+=(--ssh-key "$key")
    [ "$password" = 1 ] && args+=(--root-password)
    [ "$flash" = 1 ] && args+=(--flash-sdboot)
    as_root "$REPO_ROOT/scripts/a71-disk-install.sh" "${args[@]}"
}

cmd_flash() {
    as_root "$REPO_ROOT/scripts/flash-uboot.sh" "$@"
}

menu() {
    printf '\nA71 - assistant U-Boot/sdboot\n' >&2
    printf '  1) verifier les dependances hote\n' >&2
    printf '  2) tout reconstruire (noyau, U-Boot, rootfs, image SD)\n' >&2
    printf '  3) installer sur la carte SD\n' >&2
    printf '  4) flasher U-Boot sdboot\n' >&2
    printf '  5) quitter\n' >&2
    printf 'Choix : ' >&2
    local c
    IFS= read -r c || c=5
    case "$c" in
        1) "$REPO_ROOT/scripts/host-deps.sh" check ;;
        2) cmd_build ;;
        3) cmd_install ;;
        4) cmd_flash ;;
        5 | q | Q) exit 0 ;;
        *) die "choix invalide : $c" ;;
    esac
}

CMD=${1:-menu}
shift || true
case "$CMD" in
    -h | --help | help) usage ;;
    menu) menu ;;
    build) cmd_build "$@" ;;
    install) cmd_install "$@" ;;
    flash) cmd_flash "$@" ;;
    all)
        cmd_build "$@"
        cmd_install
        ;;
    *) die "commande inconnue : $CMD (menu|build|install|flash|all)" ;;
esac
