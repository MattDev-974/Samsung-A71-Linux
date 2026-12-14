#!/usr/bin/env bash
# run-tests.sh - tests hote du lecteur A71BOOT et de la SHA-256.
set -Eeuo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
TMP=$(mktemp -d) || { echo "temporaire impossible" >&2; exit 1; }
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT INT TERM

cd "$HERE"
make -s clean all

echo "1. SHA-256"
./a71boot-host --selftest

echo "2. image A71BOOT produite par le packer Python"
printf 'KERNEL%.0s' {1..1000} >"$TMP/Image"
printf 'DTB%.0s' {1..100} >"$TMP/dtb"
printf 'RAMDISK%.0s' {1..50} >"$TMP/initramfs.cpio.gz"
python3 "$ROOT/scripts/a71boot-pack.py" \
    --output "$TMP/a71boot.img" \
    --image "$TMP/Image" --dtb "$TMP/dtb" \
    --initramfs "$TMP/initramfs.cpio.gz" \
    --cmdline "console=tty0" >/dev/null
./a71boot-host --verify "$TMP/a71boot.img"

echo "3. corruption du payload refusee"
python3 - "$TMP/a71boot.img" <<'PY'
import sys
p=sys.argv[1]
d=bytearray(open(p,'rb').read())
d[4096] ^= 0xFF
open(p,'wb').write(d)
PY
if ./a71boot-host --verify "$TMP/a71boot.img" >/dev/null 2>&1; then
    echo "ECHEC : payload corrompu accepte" >&2
    exit 1
fi
echo "  refus OK"

echo "4. corruption de l'en-tete refusee"
python3 "$ROOT/scripts/a71boot-pack.py" \
    --output "$TMP/a71boot.img" \
    --image "$TMP/Image" --dtb "$TMP/dtb" \
    --initramfs "$TMP/initramfs.cpio.gz" >/dev/null
python3 - "$TMP/a71boot.img" <<'PY'
import sys
p=sys.argv[1]
d=bytearray(open(p,'rb').read())
d[24] ^= 0xFF
open(p,'wb').write(d)
PY
if ./a71boot-host --verify "$TMP/a71boot.img" >/dev/null 2>&1; then
    echo "ECHEC : en-tete corrompu accepte" >&2
    exit 1
fi
echo "  refus OK"

echo "Resultat chargeur A71BOOT : OK"
