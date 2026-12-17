#!/usr/bin/env bash
# fetch-sources.sh - récupère les sources amont épinglées (kernel, U-Boot).
#
# Les sources ne sont PAS versionnées dans ce dépôt : seuls les scripts,
# configs, patches et DTS d'intégration le sont. Ce script clone/fetch les
# commits exacts de manifest.yaml dans des répertoires ignorés par git :
#
#   src/kernel        noyau WiiPlayer2/linux-sm7150
#   build/uboot-src   U-Boot upstream
#
# Usage :
#   scripts/fetch-sources.sh [--kernel] [--uboot] [--all] [--check]
#
# --check vérifie seulement que les répertoires sont au bon commit.

set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/common.sh
. "$ROOT/scripts/common.sh"

PROG=$(basename "$0")
DO_KERNEL=0
DO_UBOOT=0
CHECK_ONLY=0

usage() {
    cat <<EOF
$PROG - récupère les sources amont épinglées

Usage
  $PROG [--kernel] [--uboot] [--all] [--check]

Sans option : --all.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit 0 ;;
        --kernel) DO_KERNEL=1 ;;
        --uboot) DO_UBOOT=1 ;;
        --all) DO_KERNEL=1; DO_UBOOT=1 ;;
        --check) CHECK_ONLY=1 ;;
        *) die "option inconnue : $1 (voir --help)" ;;
    esac
    shift
done

if [ "$DO_KERNEL" = 0 ] && [ "$DO_UBOOT" = 0 ]; then
    DO_KERNEL=1
    DO_UBOOT=1
fi

command -v git >/dev/null 2>&1 || die "git absent"

manifest_value() {
    local key=$1 fallback=$2 value
    if value=$(manifest_get "$MANIFEST" "$key" 2>/dev/null) && [ -n "$value" ]; then
        printf '%s\n' "$value"
    else
        printf '%s\n' "$fallback"
    fi
}

fetch_source() {
    local label=$1 repo=$2 commit=$3 dir=$4
    if [ "$CHECK_ONLY" = 1 ]; then
        [ -d "$dir/.git" ] || die "$label : sources absentes ($dir)"
        [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" = "$commit" ] ||
            die "$label : commit différent de $commit"
        info "$label : OK ($commit)"
        return 0
    fi
    mkdir -p "$dir"
    if [ ! -d "$dir/.git" ]; then
        git -C "$dir" init -q
    fi
    git -C "$dir" remote remove origin 2>/dev/null || true
    git -C "$dir" remote add origin "$repo"
    info ">> $label : fetch $repo @ $commit"
    git -C "$dir" fetch -q --depth 1 origin "$commit" ||
        die "$label : fetch impossible ($repo @ $commit)"
    git -C "$dir" checkout -q -f --detach FETCH_HEAD
    [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] ||
        die "$label : commit inattendu après checkout"
    info "$label : prêt ($commit)"
}

KERNEL_REPO=$(manifest_value kernel.repository "https://github.com/WiiPlayer2/linux-sm7150")
KERNEL_COMMIT=$(manifest_value kernel.commit "")
UBOOT_REPO=$(manifest_value uboot.repository "https://github.com/u-boot/u-boot")
UBOOT_COMMIT=$(manifest_value uboot.commit "496cb67596cf83a0c75a9ccf138c6fb4069c730f")

if [ "$DO_KERNEL" = 1 ]; then
    [ -n "$KERNEL_COMMIT" ] || die "manifeste : kernel.commit absente"
    is_todo_value "$KERNEL_COMMIT" && die "manifeste : kernel.commit non résolue"
    fetch_source "kernel" "$KERNEL_REPO" "$KERNEL_COMMIT" "$ROOT/src/kernel"
fi

if [ "$DO_UBOOT" = 1 ]; then
    is_todo_value "$UBOOT_COMMIT" && die "manifeste : uboot.commit non résolue"
    fetch_source "u-boot" "$UBOOT_REPO" "$UBOOT_COMMIT" "$ROOT/build/uboot-src"
fi
