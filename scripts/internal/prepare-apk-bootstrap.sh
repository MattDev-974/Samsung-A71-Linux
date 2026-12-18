#!/usr/bin/env bash
# shellcheck shell=bash disable=SC2317,SC2329
#
# prepare-apk-bootstrap.sh - minirootfs Alpine x86_64 utilise par apk pour
#                            installer les paquets aarch64 sans chroot.
#
#   ./scripts/prepare-apk-bootstrap.sh
#   ./scripts/prepare-apk-bootstrap.sh --force
#
# Sortie : work/apk-bootstrap/root (sbin/apk + chargeur musl x86_64).
# Aucun privilege root, aucune execution de binaire aarch64.
#
# Codes : 0 ok, 2 usage, 3 manifeste, 4 telechargement/checksum, 5 extraction.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
PROG=$(basename "$0")

EXIT_OK=0
EXIT_USAGE=2
EXIT_MANIFEST=3
EXIT_DOWNLOAD=4
EXIT_EXTRACT=5

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - bootstrap apk x86_64 (minirootfs Alpine)

Usage
  $PROG [--work-dir DIR] [--force]

Options
  --work-dir DIR  repertoire de travail (defaut work)
  --force         remplace work/apk-bootstrap/root
  -h, --help
EOF
}

BOOTSTRAP_WORK="$REPO_ROOT/work"
FORCE=0
while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --work-dir) [ $# -ge 2 ] || usage_error "--work-dir attend un repertoire"; BOOTSTRAP_WORK=$2; shift ;;
        --force) FORCE=1 ;;
        *) usage_error "option inconnue : $1" ;;
    esac
    shift
done

# shellcheck source=scripts/common.sh
. "$SCRIPT_DIR/../common.sh"
MANIFEST="$REPO_ROOT/manifest.yaml"
[ -f "$MANIFEST" ] || die_code "$EXIT_MANIFEST" "manifeste absent : $MANIFEST"

VERSION=$(manifest_get "$MANIFEST" distribution.version)
SERIES=$(manifest_get "$MANIFEST" distribution.series)
MIRROR=$(manifest_get "$MANIFEST" distribution.mirror)
if [ -z "$VERSION" ] || [ -z "$SERIES" ] || [ -z "$MIRROR" ]; then
    die_code "$EXIT_MANIFEST" "version/series/mirror absents du manifeste"
fi

ARCH=x86_64
NAME="alpine-minirootfs-$VERSION-$ARCH.tar.gz"
URL="$MIRROR/$SERIES/releases/$ARCH/$NAME"
SUM_URL="$URL.sha256"
TAR_WARN=()
if tar --version 2>/dev/null | grep -q 'GNU tar'; then
    TAR_WARN=(--warning=no-unknown-keyword)
fi

DEST="$BOOTSTRAP_WORK/apk-bootstrap/root"
CACHE="$BOOTSTRAP_WORK/rootfs-cache/downloads/apk-bootstrap"
ARCHIVE="$CACHE/$NAME"

mkdir -p "$CACHE" "$(dirname "$DEST")"
chmod 700 "$CACHE" 2>/dev/null || true

if [ ! -f "$ARCHIVE" ] || [ "$FORCE" = 1 ]; then
    say "telechargement : $URL"
    tmp=$(mktemp "$CACHE/.download-XXXXXXXX") || die_code "$EXIT_DOWNLOAD" "temporaire impossible"
    curl --fail --show-error --location --silent --output "$tmp" "$URL" ||
        { rm -f "$tmp"; die_code "$EXIT_DOWNLOAD" "telechargement impossible : $URL"; }
    mv "$tmp" "$ARCHIVE"
    curl --fail --show-error --location --silent --output "$ARCHIVE.sha256" "$SUM_URL" ||
        say "checksum publie indisponible : $SUM_URL"
fi

if [ -s "$ARCHIVE.sha256" ]; then
    EXPECTED=$(awk 'NR==1 {print $1}' "$ARCHIVE.sha256")
    ACTUAL=$(sha256sum "$ARCHIVE" | awk '{print $1}')
    [ "$EXPECTED" = "$ACTUAL" ] ||
        die_code "$EXIT_DOWNLOAD" "SHA-256 different : $ACTUAL != $EXPECTED"
    say "archive verifiee : $(basename "$ARCHIVE")"
else
    say "avertissement : pas de checksum publie, archive non verifiee"
fi

if [ -e "$DEST" ]; then
    [ "$FORCE" = 1 ] || die_code "$EXIT_USAGE" "sortie deja presente (utilise --force) : $DEST"
    rm -rf "$DEST"
fi
mkdir -p "$DEST"

TMP=$(mktemp -d "$BOOTSTRAP_WORK/.a71-apk-bootstrap-XXXXXXXX") || die_code "$EXIT_EXTRACT" "temporaire impossible"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

tar "${TAR_WARN[@]}" -xzf "$ARCHIVE" -C "$TMP" || die_code "$EXIT_EXTRACT" "extraction impossible"
# L'archive Alpine contient un prefixe ./ ; on copie le contenu.
cp -a "$TMP/." "$DEST/" || die_code "$EXIT_EXTRACT" "copie impossible"

[ -f "$DEST/sbin/apk" ] || die_code "$EXIT_EXTRACT" "sbin/apk absent"
[ -x "$DEST/lib/ld-musl-$ARCH.so.1" ] || die_code "$EXIT_EXTRACT" "chargeur musl x86_64 absent"

say "apk bootstrap pret : $DEST"
exit "$EXIT_OK"
