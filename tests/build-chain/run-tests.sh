#!/usr/bin/env bash
# shellcheck shell=bash
#
# run-tests.sh - lance les etapes 1 a 9 de build.sh sur un work/ vierge.
#
#   ./tests/build-chain/run-tests.sh                  # clone/archive propre
#   ./tests/build-chain/run-tests.sh --reuse-sources  # src/toolchain deja la
#   ./tests/build-chain/run-tests.sh --from-worktree  # test du worktree local
#   ./tests/build-chain/run-tests.sh --keep
#
# Le repertoire de test est un arbre separe : work/, out/ et build/ sont
# vierges. Les etapes executees sont deps fetch toolchain minirootfs
# apkbootstrap kernel base modules rootfs (1 a 9).
#
# Prerequis : bison flex xxd make gcc python3, depmod (ou build/tools/host
# prepare par ./build.sh --install-deps --local-deps), reseau pour fetch et
# toolchain si --reuse-sources n'est pas utilise.
set -Eeuo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
PROG=$(basename "$0")
RELEASE=6.18.0-rc1-a71+
EXPECTED_MODULES=581

REUSE=0
FROM_WORKTREE=0
KEEP=0

usage() {
    cat <<EOF
$PROG - test de la chaine de build, etapes 1 a 9, work/ vierge

Usage
  $PROG [--reuse-sources] [--from-worktree] [--keep]

Options
  --reuse-sources  symlink src/ et toolchain/ du depot courant
  --from-worktree  copier l'arbre de travail (pas git archive HEAD)
  --keep           conserver le repertoire temporaire
  -h, --help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit 0 ;;
        --reuse-sources) REUSE=1 ;;
        --from-worktree) FROM_WORKTREE=1 ;;
        --keep) KEEP=1 ;;
        *) echo "$PROG: option inconnue : $1" >&2; exit 2 ;;
    esac
    shift
done

for tool in git tar make gcc python3 bison flex xxd rsync dtc; do
    command -v "$tool" >/dev/null 2>&1 ||
        { echo "$PROG: outil absent : $tool (sudo ./build.sh --install-deps)" >&2; exit 2; }
done
if ! command -v depmod >/dev/null 2>&1 &&
    [ ! -x "$ROOT/build/tools/host/localbin/depmod" ]; then
    echo "$PROG: depmod absent (sudo ./build.sh --install-deps, ou ./build.sh --install-deps --local-deps)" >&2
    exit 2
fi

TMP=$(mktemp -d /tmp/a71-build-chain-XXXXXXXX) || { echo "mktemp impossible" >&2; exit 1; }
cleanup() {
    if [ "$KEEP" = 1 ]; then
        echo "$PROG: arbre conserve : $TMP/repo" >&2
    else
        rm -rf "$TMP"
    fi
}
trap cleanup EXIT INT TERM

REPO="$TMP/repo"
mkdir -p "$REPO"

echo "$PROG: preparation de l'arbre ($([ "$FROM_WORKTREE" = 1 ] && echo worktree || echo git archive))" >&2
if [ "$FROM_WORKTREE" = 1 ]; then
    tar -C "$ROOT" \
        --exclude=./.git --exclude=./work --exclude=./out --exclude=./build \
        --exclude=./src --exclude=./toolchain --exclude=./rootfs-cache \
        -cf - . | tar -C "$REPO" -xf -
else
    git -C "$ROOT" archive HEAD | tar -C "$REPO" -xf -
fi

if [ "$REUSE" = 1 ]; then
    [ -d "$ROOT/src" ] && ln -s "$ROOT/src" "$REPO/src"
    [ -d "$ROOT/toolchain" ] && ln -s "$ROOT/toolchain" "$REPO/toolchain"
    if [ -d "$ROOT/build/uboot-src" ]; then
        mkdir -p "$REPO/build"
        ln -s "$ROOT/build/uboot-src" "$REPO/build/uboot-src"
    fi
fi
if [ -d "$ROOT/build/tools" ]; then
    mkdir -p "$REPO/build"
    cp -a "$ROOT/build/tools" "$REPO/build/tools"
fi

# Verite : aucun work/ ni out/ copie.
[ ! -e "$REPO/work" ] || { echo "$PROG: work/ non vierge" >&2; exit 1; }
[ ! -e "$REPO/out" ] || { echo "$PROG: out/ non vierge" >&2; exit 1; }

echo "$PROG: build.sh --to rootfs (etapes 1 a 9)" >&2
cd "$REPO"
./build.sh --to rootfs

MODDIR="$REPO/work/rootfs/rootfs-with-modules/lib/modules/$RELEASE"
FUNCDIR="$REPO/work/rootfs/rootfs-functional"
[ -d "$MODDIR" ] || { echo "$PROG: modules absents : $MODDIR" >&2; exit 1; }
COUNT=$(find "$MODDIR" -name '*.ko' | wc -l)
[ "$COUNT" = "$EXPECTED_MODULES" ] ||
    { echo "$PROG: $COUNT modules, attendu $EXPECTED_MODULES" >&2; exit 1; }
[ -f "$FUNCDIR/etc/alpine-release" ] ||
    { echo "$PROG: rootfs fonctionnel absent" >&2; exit 1; }
[ -f "$FUNCDIR/lib/modules/$RELEASE/modules.dep" ] ||
    { echo "$PROG: modules.dep absent" >&2; exit 1; }
[ -f "$REPO/out/a71-base.tar.gz" ] ||
    { echo "$PROG: base absente" >&2; exit 1; }
[ ! -e "$REPO/work/sdcard/A71ROOT.ext4" ] ||
    { echo "$PROG: l'etape ext4 ne devait pas tourner" >&2; exit 1; }

KO=$(find "$MODDIR" -name '*.ko' -print -quit)
VERMAGIC=$(grep -a -o 'vermagic=[^[:space:]]*' "$KO" | head -n 1 | cut -d= -f2)
[ "$VERMAGIC" = "$RELEASE" ] ||
    { echo "$PROG: vermagic $VERMAGIC != $RELEASE" >&2; exit 1; }

echo "$PROG: OK - 1..9, $COUNT modules, vermagic $VERMAGIC, rootfs fonctionnel"
