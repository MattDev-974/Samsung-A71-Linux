#!/usr/bin/env bash
# shellcheck shell=bash
#
# make-isolation-images.sh - construit deux cartes de test pour isoler une
# regression entre le noyau et le rootfs.
#
#   image A : rootfs "propre" + noyau/DTB de la baseline
#   image B : rootfs de la baseline + noyau/DTB "propre"
#
# Les entrees sont des images de partition A71ROOT ext4 (pas des images SD).
# Chaque sortie est une image SD complete, ecrite avec build-sd-image.sh.
# Aucun montage, loop device, sudo ni peripherique reel.
#
# Usage :
#   tests/device/make-isolation-images.sh \
#     --baseline-image Image-81e503ff --baseline-dtb a71-headless-baseline.dtb \
#     --baseline-rootfs A71ROOT.ext4.pre-h2 \
#     --clean-image Image-embedded.regression \
#     --clean-dtb a71-headless.dtb \
#     --clean-rootfs A71ROOT.ext4.regression \
#     --outdir work/isolation [--force]
#
# Codes : 0 ok, 2 usage, 3 entree, 4 construction, 5 verification.

set -Eeuo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
PROG=$(basename "$0")

# Outils hote prepares par ./build.sh --install-deps --local-deps (sfdisk,
# depmod...) : meme priorite que build.sh.
export PATH="$ROOT/build/tools/host/localbin:$ROOT/build/tools/host/sbin:$ROOT/build/tools/host/usr/sbin:$PATH"
export LD_LIBRARY_PATH="$ROOT/build/tools/host/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"

EXIT_OK=0
EXIT_USAGE=2
EXIT_INPUT=3
EXIT_BUILD=4
EXIT_VERIFY=5

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - deux images SD pour isoler noyau/rootfs

Usage
  $PROG --baseline-image FILE --baseline-dtb FILE --baseline-rootfs FILE \\
        --clean-image FILE --clean-dtb FILE --clean-rootfs FILE \\
        --outdir DIR [--force]

Options
  --baseline-image FILE   Image-embedded de la baseline (fonctionne)
  --baseline-dtb FILE     DTB de la baseline
  --baseline-rootfs FILE  image ext4 A71ROOT de la baseline
  --clean-image FILE      Image-embedded du build propre (suspect)
  --clean-dtb FILE        DTB du build propre
  --clean-rootfs FILE     image ext4 A71ROOT du build propre
  --outdir DIR            repertoire des images A et B
  --force                 remplace les sorties existantes
  -h, --help
EOF
}

BASE_IMG=""; BASE_DTB=""; BASE_ROOT=""
CLEAN_IMG=""; CLEAN_DTB=""; CLEAN_ROOT=""
OUTDIR=""; FORCE=0

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --baseline-image) [ $# -ge 2 ] || usage_error "--baseline-image attend un fichier"; BASE_IMG=$2; shift ;;
        --baseline-dtb) [ $# -ge 2 ] || usage_error "--baseline-dtb attend un fichier"; BASE_DTB=$2; shift ;;
        --baseline-rootfs) [ $# -ge 2 ] || usage_error "--baseline-rootfs attend un fichier"; BASE_ROOT=$2; shift ;;
        --clean-image) [ $# -ge 2 ] || usage_error "--clean-image attend un fichier"; CLEAN_IMG=$2; shift ;;
        --clean-dtb) [ $# -ge 2 ] || usage_error "--clean-dtb attend un fichier"; CLEAN_DTB=$2; shift ;;
        --clean-rootfs) [ $# -ge 2 ] || usage_error "--clean-rootfs attend un fichier"; CLEAN_ROOT=$2; shift ;;
        --outdir) [ $# -ge 2 ] || usage_error "--outdir attend un repertoire"; OUTDIR=$2; shift ;;
        --force) FORCE=1 ;;
        *) usage_error "option inconnue : $1" ;;
    esac
    shift
done

for var in BASE_IMG BASE_DTB BASE_ROOT CLEAN_IMG CLEAN_DTB CLEAN_ROOT OUTDIR; do
    [ -n "${!var}" ] || usage_error "--$(printf '%s' "$var" | tr 'A-Z_' 'a-z-') est obligatoire"
done
for file in "$BASE_IMG" "$BASE_DTB" "$BASE_ROOT" "$CLEAN_IMG" "$CLEAN_DTB" "$CLEAN_ROOT"; do
    [ -f "$file" ] || die_code "$EXIT_INPUT" "fichier absent : $file"
    [ ! -L "$file" ] || die_code "$EXIT_INPUT" "lien symbolique refuse : $file"
done
for tool in debugfs e2fsck dumpe2fs sha256sum realpath; do
    command -v "$tool" >/dev/null 2>&1 || die_code "$EXIT_INPUT" "outil absent : $tool"
done

mkdir -p "$OUTDIR" || die_code "$EXIT_BUILD" "creation de $OUTDIR impossible"
OUTDIR=$(realpath -e -- "$OUTDIR") || die_code "$EXIT_BUILD" "outdir invalide"

replace_file() {
    local img=$1 src=$2 dst=$3
    debugfs -w -R "rm $dst" "$img" >/dev/null 2>&1 || true
    debugfs -w -R "write $src $dst" "$img" >/dev/null 2>&1 ||
        die_code "$EXIT_BUILD" "ecriture $dst impossible dans $img"
    debugfs -w -R "sif $dst mode 0100644" "$img" >/dev/null 2>&1 || true
    debugfs -w -R "sif $dst uid 0" "$img" >/dev/null 2>&1 || true
    debugfs -w -R "sif $dst gid 0" "$img" >/dev/null 2>&1 || true
}

verify_boot() {
    local img=$1 image=$2 dtb=$3 tmp
    tmp=$(mktemp -d) || die_code "$EXIT_VERIFY" "mktemp impossible"
    debugfs -R "dump /boot/Image-embedded $tmp/Image-embedded" "$img" >/dev/null 2>&1 ||
        die_code "$EXIT_VERIFY" "lecture /boot/Image-embedded impossible ($img)"
    debugfs -R "dump /boot/a71-headless.dtb $tmp/a71-headless.dtb" "$img" >/dev/null 2>&1 ||
        die_code "$EXIT_VERIFY" "lecture /boot/a71-headless.dtb impossible ($img)"
    cmp -s "$tmp/Image-embedded" "$image" ||
        die_code "$EXIT_VERIFY" "Image-embedded different apres ecriture ($img)"
    cmp -s "$tmp/a71-headless.dtb" "$dtb" ||
        die_code "$EXIT_VERIFY" "DTB different apres ecriture ($img)"
    rm -rf "$tmp"
}

make_image() {
    local label=$1 rootfs=$2 image=$3 dtb=$4
    local ext4="$OUTDIR/A71ROOT-$label.ext4"
    local sd="$OUTDIR/a71-sd-$label.img"
    local tmp
    [ "$FORCE" = 1 ] || { [ ! -e "$ext4" ] && [ ! -e "$sd" ]; } ||
        die_code "$EXIT_BUILD" "sortie existante pour $label (--force)"
    tmp=$(mktemp -d "$OUTDIR/.iso-$label-XXXXXXXX") ||
        die_code "$EXIT_BUILD" "mktemp impossible"
    cp -f "$rootfs" "$tmp/rootfs.ext4" || die_code "$EXIT_BUILD" "copie $label impossible"
    replace_file "$tmp/rootfs.ext4" "$image" /boot/Image-embedded
    replace_file "$tmp/rootfs.ext4" "$dtb" /boot/a71-headless.dtb
    verify_boot "$tmp/rootfs.ext4" "$image" "$dtb"
    e2fsck -fn "$tmp/rootfs.ext4" >"$tmp/e2fsck.log" 2>&1 ||
        die_code "$EXIT_VERIFY" "e2fsck -fn en echec pour $label (voir $tmp/e2fsck.log)"
    mv -f "$tmp/rootfs.ext4" "$ext4" || die_code "$EXIT_BUILD" "publication $ext4 impossible"
    "$ROOT/scripts/build-sd-image.sh" --rootfs-image "$ext4" --output "$sd" --force \
        >"$tmp/build-sd.log" 2>&1 ||
        die_code "$EXIT_BUILD" "build-sd-image en echec pour $label (voir $tmp/build-sd.log)"
    rm -rf "$tmp"
    printf '%s\n' "$ext4"
    printf '%s\n' "$sd"
}

A_EXT4=""; A_SD=""; B_EXT4=""; B_SD=""
A_OUT_STR=$(make_image A "$CLEAN_ROOT" "$BASE_IMG" "$BASE_DTB") ||
    die_code "$EXIT_BUILD" "image A impossible"
mapfile -t A_OUT <<<"$A_OUT_STR"
[ "${#A_OUT[@]}" -eq 2 ] || die_code "$EXIT_BUILD" "sorties A incompletes"
A_EXT4=${A_OUT[0]}; A_SD=${A_OUT[1]}
B_OUT_STR=$(make_image B "$BASE_ROOT" "$CLEAN_IMG" "$CLEAN_DTB") ||
    die_code "$EXIT_BUILD" "image B impossible"
mapfile -t B_OUT <<<"$B_OUT_STR"
[ "${#B_OUT[@]}" -eq 2 ] || die_code "$EXIT_BUILD" "sorties B incompletes"
B_EXT4=${B_OUT[0]}; B_SD=${B_OUT[1]}

say "image A (rootfs propre + noyau baseline)"
say "  ext4 : $A_EXT4"
say "  SD   : $A_SD"
say "image B (rootfs baseline + noyau propre)"
say "  ext4 : $B_EXT4"
say "  SD   : $B_SD"
sha256sum "$A_EXT4" "$A_SD" "$B_EXT4" "$B_SD"
