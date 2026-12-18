#!/usr/bin/env bash
# shellcheck shell=bash
#
# clean-clone-build.sh - prouve qu'un clone vierge suffit.
#
#   ./scripts/clean-clone-build.sh --quick   # base Alpine seulement
#   ./scripts/clean-clone-build.sh           # ./build.sh complet
#   ./scripts/clean-clone-build.sh --ref main
#
# Le clone est fait dans un repertoire temporaire, sans work/, out/,
# toolchain/ ni src/ preexistants. Les seules entrees viennent du depot et
# des telechargements verifies par manifeste.

set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PROG=$(basename "$0")
REF=${A71_CLEAN_REF:-main}
QUICK=0

usage() {
    cat <<EOF
$PROG - build depuis un clone vierge

Usage
  $PROG [--quick] [--ref BRANCHE]

Options
  --quick      ne construire que la base Alpine (rapide)
  --ref REF    branche a cloner (defaut : main)
  -h, --help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit 0 ;;
        --quick) QUICK=1 ;;
        --ref) [ $# -ge 2 ] || { echo "--ref attend une branche" >&2; exit 2; }; REF=$2; shift ;;
        *) echo "$PROG: option inconnue : $1" >&2; exit 2 ;;
    esac
    shift
done

REPO_URL=${A71_REPO_URL:-$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)}
[ -n "$REPO_URL" ] || { echo "$PROG: depot distant introuvable (A71_REPO_URL)" >&2; exit 2; }

TMP=$(mktemp -d) || { echo "temporaire impossible" >&2; exit 1; }
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT INT TERM

echo "$PROG: clone $REPO_URL ($REF) dans $TMP/repo" >&2
git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP/repo" >/dev/null 2>&1
cd "$TMP/repo"

if [ "$QUICK" = 1 ]; then
    # La base ne depend ni du noyau ni de dtc/rsync : ne pas exiger tous les
    # outils du build complet pour ce test rapide.
    ./build.sh --no-deps --only base
else
    ./build.sh
fi

IMG="$TMP/repo/work/sdcard/a71-sd.img"
if [ -f "$IMG" ]; then
    echo "$PROG: image SD : $IMG" >&2
    sha256sum "$IMG"
else
    echo "$PROG: pas d'image SD (mode --quick ou build partiel)" >&2
fi
