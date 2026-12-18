#!/usr/bin/env bash
# shellcheck shell=bash
#
# build-heimdall.sh - compile Heimdall depuis les sources epinglees.
#
#   ./scripts/build-heimdall.sh
#   ./scripts/build-heimdall.sh --force
#   ./scripts/build-heimdall.sh --dry-run
#
# Sortie : build/tools/heimdall/bin/heimdall
#
# Le commit est lu dans manifest.yaml (heimdall.commit). Les deux patchs
# versionnes sous tools/heimdall/patches/ sont appliques dans l'ordre :
#   0001 reset USB avant le handshake (PR #478, non fusionnee amont) ;
#   0002 handshake porte a 5 s (1000 -> 5000 ms).
# Ils ont ete reconstruits pour ce projet, pas recuperes d'un binaire.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PROG=$(basename "$0")

EXIT_OK=0
EXIT_USAGE=2
EXIT_SOURCE=3
EXIT_BUILD=4
EXIT_VERIFY=5

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - compiler Heimdall (sources epinglees + patchs versionnes)

Usage
  $PROG [--force] [--dry-run]

Options
  --force     recompiler meme si le binaire existe
  --dry-run   afficher les commandes
  -h, --help

Prerequis : git cmake make g++ pkg-config libusb-1.0 (devel).
EOF
}

FORCE=0
DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --force) FORCE=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) die_code "$EXIT_USAGE" "option inconnue : $1" ;;
    esac
    shift
done

run() {
    if [ "$DRY_RUN" = 1 ]; then printf '[dry-run] %s\n' "$*" >&2; else "$@"; fi
}

manifest_get() {
    awk -v key="$1" '
        /^heimdall:/{in_s=1; next}
        in_s && /^[^ ]/{in_s=0}
        in_s && $1 == key":" {sub(/^[^:]+:[[:space:]]*/, ""); print; exit}
    ' "$REPO_ROOT/manifest.yaml"
}

HEIMDALL_REPO=$(manifest_get repository)
HEIMDALL_COMMIT=$(manifest_get commit)
HEIMDALL_VERSION=$(manifest_get version)
[ -n "$HEIMDALL_REPO" ] || die_code "$EXIT_SOURCE" "manifest : heimdall.repository absente"
[ -n "$HEIMDALL_COMMIT" ] || die_code "$EXIT_SOURCE" "manifest : heimdall.commit absente"

SRC="$REPO_ROOT/build/heimdall-src"
BUILD="$REPO_ROOT/build/heimdall-build"
DEST="$REPO_ROOT/build/tools/heimdall"
BIN="$DEST/bin/heimdall"
PATCH_DIR="$REPO_ROOT/tools/heimdall/patches"

if [ -x "$BIN" ] && [ "$FORCE" != 1 ]; then
    say "heimdall deja compile : $BIN ($("$BIN" version 2>/dev/null | head -n 1 || true))"
    exit "$EXIT_OK"
fi

for tool in git cmake make g++ pkg-config; do
    command -v "$tool" >/dev/null 2>&1 ||
        die_code "$EXIT_SOURCE" "outil absent : $tool (lance ./build.sh --install-deps)"
done
pkg-config --exists libusb-1.0 2>/dev/null ||
    die_code "$EXIT_SOURCE" "libusb-1.0 devel absent (libusb-1.0-0-dev / libusb1-devel)"

[ -d "$PATCH_DIR" ] || die_code "$EXIT_SOURCE" "patchs absents : $PATCH_DIR"

if [ ! -d "$SRC/.git" ]; then
    run mkdir -p "$(dirname "$SRC")"
    run git clone --filter=blob:none "$HEIMDALL_REPO" "$SRC"
fi
run git -C "$SRC" fetch --tags origin
run git -C "$SRC" checkout --force "$HEIMDALL_COMMIT"
actual=$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)
[ "$actual" = "$HEIMDALL_COMMIT" ] ||
    die_code "$EXIT_SOURCE" "commit Heimdall $actual != $HEIMDALL_COMMIT"

# Repartir d'un arbre propre (les patchs sont reappliques a chaque build).
run git -C "$SRC" reset --hard "$HEIMDALL_COMMIT"
run git -C "$SRC" clean -fdx

shopt -s nullglob
patches=("$PATCH_DIR"/*.patch)
shopt -u nullglob
[ "${#patches[@]}" -gt 0 ] || die_code "$EXIT_SOURCE" "aucun patch dans $PATCH_DIR"
for patch in "${patches[@]}"; do
    git -C "$SRC" apply --check "$patch" ||
        die_code "$EXIT_SOURCE" "patch non applicable : $patch"
    run git -C "$SRC" apply "$patch"
done

# Heimdall 1.4.2 declare cmake_minimum_required(2.8.4) : CMake >= 4 le refuse sans
# CMAKE_POLICY_VERSION_MINIMUM (sans effet sur CMake 3.x).
run rm -rf "$BUILD"
run cmake -S "$SRC" -B "$BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DDISABLE_FRONTEND=ON \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_INSTALL_PREFIX="$DEST"
run cmake --build "$BUILD" --parallel "$(nproc 2>/dev/null || echo 2)"

[ "$DRY_RUN" = 1 ] && { say "[dry-run] build Heimdall termine"; exit "$EXIT_OK"; }
[ -x "$BUILD/bin/heimdall" ] || die_code "$EXIT_BUILD" "binaire Heimdall absent : $BUILD/bin/heimdall"
mkdir -p "$DEST/bin"
cp -f "$BUILD/bin/heimdall" "$BIN"
chmod 755 "$BIN"
"$BIN" version >/dev/null 2>&1 ||
    die_code "$EXIT_VERIFY" "heimdall version a echoue"
say "heimdall compile : $BIN ($HEIMDALL_VERSION, $("$BIN" version | head -n 1))"
exit "$EXIT_OK"
