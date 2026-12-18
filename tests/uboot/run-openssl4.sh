#!/usr/bin/env bash
# shellcheck shell=bash
#
# run-openssl4.sh - compile les outils hote U-Boot avec OpenSSL 4+.
#
# A executer dans un conteneur Arch/Fedora recent (OpenSSL 4.x) :
#   docker run --rm -v "$PWD:/work" -w /work archlinux:latest \
#       bash tests/uboot/run-openssl4.sh
#
# Le test applique les patches U-Boot (dont 0003, qui desactive l'API ENGINE
# pour les outils hote quand OpenSSL ne la fournit plus), construit uniquement
# les outils hote et verifie mkimage/fdt_add_pubkey. Il ne construit pas
# l'image U-Boot cible : le correctif ne doit pas changer u-boot.bin.

set -Eeuo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
PROG=$(basename "$0")
UBOOT_COMMIT=$(awk '/^uboot:/{f=1} f&&/^  commit:/{print $2; exit}' "$ROOT/manifest.yaml")
[ -n "$UBOOT_COMMIT" ] || { echo "$PROG: uboot.commit absent" >&2; exit 2; }

ver=$(openssl version 2>/dev/null | awk '{print $2}')
major=${ver%%.*}
case "$major" in
    '' | *[!0-9]*) echo "$PROG: OpenSSL non reconnu : $(openssl version 2>&1)" >&2; exit 2 ;;
esac
[ "$major" -ge 4 ] ||
    { echo "$PROG: OpenSSL $ver (<4) : conteneur non pertinent, test ignore" >&2; exit 0; }

if command -v pacman >/dev/null 2>&1; then
    pacman -Syu --noconfirm --needed base-devel git bison flex bc python \
        dtc openssl swig python-pyelftools >/dev/null
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y gcc gcc-c++ make git bison flex bc python3 dtc openssl-devel swig >/dev/null
fi

SRC=/tmp/u-boot-openssl4
rm -rf "$SRC"
git init -q "$SRC"
git -C "$SRC" remote add origin https://github.com/u-boot/u-boot
git -C "$SRC" fetch -q --depth 1 origin "$UBOOT_COMMIT"
git -C "$SRC" checkout -q --detach FETCH_HEAD
[ "$(git -C "$SRC" rev-parse HEAD)" = "$UBOOT_COMMIT" ] ||
    { echo "$PROG: commit U-Boot inattendu" >&2; exit 1; }

for p in "$ROOT"/uboot/patches/*.patch; do
    git -C "$SRC" apply --check "$p" ||
        { echo "$PROG: patch non applicable : $p" >&2; exit 1; }
    git -C "$SRC" apply "$p"
done
cp "$ROOT/uboot/configs/a71.config" "$SRC/configs/a71.config"

echo "$PROG: OpenSSL $ver ; compilation des outils hote U-Boot" >&2
make -s -C "$SRC" ARCH=arm qcom_defconfig qcom-phone.config a71.config >/dev/null
make -s -C "$SRC" ARCH=arm -j"$(nproc)" tools >/dev/null ||
    { echo "$PROG: compilation des outils hote echouee" >&2; exit 1; }
for tool in mkimage fdt_add_pubkey dumpimage; do
    [ -x "$SRC/tools/$tool" ] ||
        { echo "$PROG: outil absent : tools/$tool" >&2; exit 1; }
done
echo "$PROG: OK - outils hote U-Boot compiles avec OpenSSL $ver" >&2
