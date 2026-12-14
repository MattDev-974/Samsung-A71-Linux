#!/usr/bin/env bash
# build-uboot.sh - construit U-Boot pour le Galaxy A71 et assemble un boot.img
#                 candidat UNTESTED, sans flasher.
#
# Contrat conservé :
#   kernel = u-boot.bin (U-Boot + DTB mainline A71 en fin de binaire)
#   ramdisk = cpio.gz vide
#   dtb = artifacts/android.dtb (Android, pour sboot)
#   header v2, page 4096, 64 Mio, PAS d'AVB.
#
# Variantes (A71_UBOOT_VARIANT) :
#   base  : DTB mainline brut, aucun patch (référence)
#   debug : USB peripheral seulement (console USB minimale)
#   safe  : mémoire + SD + USB (recommandé pour le premier test)
#
# Sortie par défaut : out/uboot/$VARIANT/boot-uboot-$VARIANT-UNTESTED.img
# Prérequis hôte : git make gzip curl python3 bison flex xxd truncate
#                  + toolchain Bootlin épinglée (ou CROSS_COMPILE).
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/common.sh
. "$ROOT/scripts/common.sh"

UBOOT_REPO=${UBOOT_REPO:-https://github.com/u-boot/u-boot}
UBOOT_COMMIT=${UBOOT_COMMIT:-496cb67596cf83a0c75a9ccf138c6fb4069c730f}
LINUX_COMMIT=$(manifest_get "$MANIFEST" kernel.commit) || die "manifeste : kernel.commit absente"
is_todo_value "$LINUX_COMMIT" && die "manifeste : kernel.commit non résolue"

CROSS_COMPILE=${CROSS_COMPILE:-$ROOT/toolchain/aarch64--glibc--stable-2024.05-1/bin/aarch64-buildroot-linux-gnu-}
VARIANT=${A71_UBOOT_VARIANT:-safe}
case "$VARIANT" in
    base | debug | safe) ;;
    *) die "A71_UBOOT_VARIANT invalide : $VARIANT (base|debug|safe)" ;;
esac
SRC="$ROOT/build/uboot-src"
BUILD="$ROOT/build/uboot-build"
OUTDIR=${A71_UBOOT_OUT:-$ROOT/out/uboot/$VARIANT}
IMG="$OUTDIR/boot-uboot-$VARIANT-UNTESTED.img"

for _tool in git make gzip curl python3 bison flex xxd truncate sha256sum; do
    command -v "$_tool" >/dev/null 2>&1 ||
        die "outil hôte absent : $_tool (bison/flex/xxd requis par U-Boot)"
done
[ -x "${CROSS_COMPILE}gcc" ] ||
    die "toolchain absente : ${CROSS_COMPILE}gcc (voir docs/REPRODUCIBILITY.md)"
[ -f "$ROOT/artifacts/android.dtb" ] ||
    die "DTB Android absent : artifacts/android.dtb (obligatoire pour sboot)"

info ">> récupération de U-Boot $UBOOT_COMMIT"
if [ ! -d "$SRC/.git" ]; then
    mkdir -p "$SRC"
    git -C "$SRC" init -q
    git -C "$SRC" remote add origin "$UBOOT_REPO"
fi
git -C "$SRC" fetch -q --depth 1 origin "$UBOOT_COMMIT"
git -C "$SRC" checkout -q --detach FETCH_HEAD
[ "$(git -C "$SRC" rev-parse HEAD)" = "$UBOOT_COMMIT" ] ||
    die "commit U-Boot inattendu dans $SRC"

info ">> récupération des DTS mainline A71 ($LINUX_COMMIT)"
DTS_DIR="$ROOT/build/uboot-dts"
mkdir -p "$DTS_DIR" "$SRC/dts/upstream/src/arm64/qcom"
for f in sm7150.dtsi sm7150-samsung-a715f.dts pm6150.dtsi pm6150l.dtsi; do
    url="https://raw.githubusercontent.com/WiiPlayer2/linux-sm7150/$LINUX_COMMIT/arch/arm64/boot/dts/qcom/$f"
    curl --fail --show-error --location --silent --output "$DTS_DIR/$f" "$url" ||
        die "téléchargement DTS impossible : $url"
    cp "$DTS_DIR/$f" "$SRC/dts/upstream/src/arm64/qcom/$f"
done
grep -q 'samsung,a715f' "$DTS_DIR/sm7150-samsung-a715f.dts" ||
    die "DTS A71 inattendu : compatible samsung,a715f absent"
# Correctifs selon la variante. Le DTB mainline seul est la référence
# « base » ; « debug » ajoute la console USB ; « safe » ajoute mémoire + SD.
case "$VARIANT" in
    base) : ;;
    debug) cat "$ROOT/uboot/dts/a71-uboot-debug.dtsi" >>"$DTS_DIR/sm7150-samsung-a715f.dts" ;;
    safe)
        cat "$ROOT/uboot/dts/a71-uboot-debug.dtsi" >>"$DTS_DIR/sm7150-samsung-a715f.dts"
        cat "$ROOT/uboot/dts/a71-uboot-safe.dtsi" >>"$DTS_DIR/sm7150-samsung-a715f.dts"
        ;;
esac
cp "$DTS_DIR/sm7150-samsung-a715f.dts" "$SRC/dts/upstream/src/arm64/qcom/sm7150-samsung-a715f.dts"
cp "$ROOT/uboot/configs/a71.config" "$SRC/configs/a71.config"

info ">> configuration U-Boot (qcom_defconfig + qcom-phone + a71)"
rm -rf "$BUILD"
make -s -C "$SRC" O="$BUILD" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" \
    qcom_defconfig qcom-phone.config a71.config >/dev/null

info ">> compilation U-Boot"
make -s -C "$SRC" O="$BUILD" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" \
    -j"$(nproc)" >/dev/null
[ -f "$BUILD/u-boot.bin" ] || die "u-boot.bin absent après compilation"

info ">> assemblage du boot.img (ramdisk vide, DTB Android d'en-tête)"
mkdir -p "$OUTDIR" "$OUTDIR/empty"
python3 "$ROOT/scripts/mkcpio.py" create --root "$OUTDIR/empty" \
    --output "$OUTDIR/empty.cpio" --epoch 0 >/dev/null
gzip -9n -c "$OUTDIR/empty.cpio" >"$OUTDIR/empty.cpio.gz"

python3 "$ROOT/scripts/mkbootimg.py" \
    --kernel "$BUILD/u-boot.bin" \
    --ramdisk "$OUTDIR/empty.cpio.gz" \
    --dtb "$ROOT/artifacts/android.dtb" \
    --output "$IMG" \
    --header-version 2 \
    --cmdline "console=tty0" \
    --name "a71" \
    --kernel-addr 0x8000 \
    --ramdisk-addr 0x1000000 \
    --tags-addr 0x100 \
    --dtb-addr 0x1f00000 \
    --page-size 4096 >/dev/null
truncate -s 67108864 "$IMG"

python3 "$ROOT/scripts/android_boot.py" --input "$IMG" --output "$OUTDIR/analysis" --force >/dev/null
grep -E '^(header_version|page_size|kernel_size|ramdisk_size|dtb_size|cmdline)=' \
    "$OUTDIR/analysis/stock-boot-analysis.txt" >"$OUTDIR/header.txt"

sha256sum "$IMG" "$BUILD/u-boot.bin" >"$OUTDIR/SHA256SUMS"
cat >"$OUTDIR/UNTESTED.txt" <<EOF
UNTESTED / NOT_FLASHABLE
Image candidate U-Boot pour Galaxy A71.
Variante : ${VARIANT} (base|debug|safe)
Aucun test appareil, aucun flash.
U-Boot ${UBOOT_COMMIT}
Kernel Linux ${LINUX_COMMIT}
DTB Android : artifacts/android.dtb (en-tête, obligatoire pour sboot)
DTB U-Boot  : sm7150-samsung-a715f.dtb (ajouté à u-boot.bin)
Rollback    : garder dist/boot.img ou un boot.img Android d'origine.
EOF

info "variante : $VARIANT"
info "image candidate : $IMG"
cat "$OUTDIR/header.txt"
cat "$OUTDIR/SHA256SUMS"
info "NON TESTÉ : ne pas flasher sans procédure de rollback."
