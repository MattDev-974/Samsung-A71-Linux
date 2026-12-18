#!/usr/bin/env bash
# build-uboot.sh - construit U-Boot pour le Galaxy A71 et assemble un boot.img
#                 une image candidate (statut dans STATUS.txt), sans flasher.
#
# Contrat conservé :
#   kernel = u-boot.bin (U-Boot + DTB mainline A71 en fin de binaire)
#   ramdisk = cpio.gz vide
#   dtb = artifacts/android.dtb (Android, pour sboot)
#   header v2, page 4096, 64 Mio, PAS d'AVB.
#
# Variantes (A71_UBOOT_VARIANT) :
#   base  : DTB mainline brut, aucun patch (référence)
#   debug : USB peripheral seulement ; /memory vide -> SMEM
#   safe  : mémoire uniLoader (deux banques) + USB + carte SD
#   sdboot: comme safe, mais boot automatique depuis la SD + fallback fastboot
#
# safe reprend les deux banques du DTB uniLoader (~5,95 Gio, carte 6 Gio) ;
# debug laisse /memory vide et laisse U-Boot lire SMEM. debug/safe démarrent
# en fastboot USB (a71-fastboot.env) ; sdboot charge /boot/Image-embedded et
# le DTB depuis la SD, avec fastboot en secours.
#
# Sortie par défaut : out/uboot/$VARIANT/boot-uboot-$VARIANT.img
# Prérequis hôte : git make gzip curl python3 bison flex xxd truncate
#                  + toolchain Bootlin épinglée (ou CROSS_COMPILE).
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/common.sh
. "$ROOT/scripts/common.sh"

UBOOT_REPO=${UBOOT_REPO:-$(manifest_get "$MANIFEST" uboot.repository 2>/dev/null || true)}
[ -n "$UBOOT_REPO" ] || UBOOT_REPO=https://github.com/u-boot/u-boot
UBOOT_COMMIT=${UBOOT_COMMIT:-$(manifest_get "$MANIFEST" uboot.commit 2>/dev/null || true)}
[ -n "$UBOOT_COMMIT" ] || UBOOT_COMMIT=496cb67596cf83a0c75a9ccf138c6fb4069c730f
LINUX_COMMIT=$(manifest_get "$MANIFEST" kernel.commit) || die "manifeste : kernel.commit absente"
is_todo_value "$LINUX_COMMIT" && die "manifeste : kernel.commit non résolue"

CROSS_COMPILE=${CROSS_COMPILE:-$ROOT/toolchain/aarch64--glibc--stable-2024.05-1/bin/aarch64-buildroot-linux-gnu-}
VARIANT=${A71_UBOOT_VARIANT:-safe}
case "$VARIANT" in
    base | debug | safe | sdboot) ;;
    *) die "A71_UBOOT_VARIANT invalide : $VARIANT (base|debug|safe|sdboot)" ;;
esac
SRC="$ROOT/build/uboot-src"
BUILD="$ROOT/build/uboot-build"
OUTDIR=${A71_UBOOT_OUT:-$ROOT/out/uboot/$VARIANT}
IMG="$OUTDIR/boot-uboot-$VARIANT.img"

for _tool in git make gzip curl python3 bison flex xxd truncate sha256sum; do
    command -v "$_tool" >/dev/null 2>&1 ||
        die "outil hôte absent : $_tool (bison/flex/xxd requis par U-Boot)"
done
[ -x "${CROSS_COMPILE}gcc" ] ||
    die "toolchain absente : ${CROSS_COMPILE}gcc (voir docs/REPRODUCIBILITY.md)"
[ -f "$ROOT/artifacts/android.dtb" ] ||
    die "DTB Android absent : artifacts/android.dtb (obligatoire pour sboot)"

OPENSSL_VER=$(openssl version 2>/dev/null | awk '{print $2}')
OPENSSL_MAJOR=${OPENSSL_VER%%.*}
if [ -n "$OPENSSL_MAJOR" ] && [ "$OPENSSL_MAJOR" -ge 4 ] 2>/dev/null; then
    [ -f "$ROOT/uboot/patches/0003-openssl4-host-tools-no-engine.patch" ] ||
        die "OpenSSL $OPENSSL_VER sans patch 0003 (outils hote U-Boot)"
    info "OpenSSL $OPENSSL_VER : API ENGINE supprimee, outils hote sans ENGINE (patch 0003)"
fi

info ">> récupération de U-Boot $UBOOT_COMMIT"

if [ ! -d "$SRC/.git" ]; then
    mkdir -p "$SRC"
    git -C "$SRC" init -q
    git -C "$SRC" remote add origin "$UBOOT_REPO"
fi
git -C "$SRC" fetch -q --depth 1 origin "$UBOOT_COMMIT"
git -C "$SRC" checkout -q -f --detach FETCH_HEAD
# Les patches precedents peuvent laisser des fichiers non suivis (ex.
# include/u-boot/openssl-engine.h) : les retirer avant de reappliquer.
git -C "$SRC" clean -fdq
[ "$(git -C "$SRC" rev-parse HEAD)" = "$UBOOT_COMMIT" ] ||
    die "commit U-Boot inattendu dans $SRC"

info ">> application des patches U-Boot"
shopt -s nullglob
for p in "$ROOT"/uboot/patches/*.patch; do
    git -C "$SRC" apply --check "$p" ||
        die "patch U-Boot non applicable : $p"
    git -C "$SRC" apply "$p"
    info "patch appliqué : $(basename "$p")"
done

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
# « base » ; « debug » ajoute la console USB ; « safe » ajoute la carte SD.
case "$VARIANT" in
    base) : ;;
    debug) cat "$ROOT/uboot/dts/a71-uboot-debug.dtsi" >>"$DTS_DIR/sm7150-samsung-a715f.dts" ;;
    safe | sdboot)
        cat "$ROOT/uboot/dts/a71-uboot-debug.dtsi" >>"$DTS_DIR/sm7150-samsung-a715f.dts"
        cat "$ROOT/uboot/dts/a71-uboot-safe.dtsi" >>"$DTS_DIR/sm7150-samsung-a715f.dts"
        ;;
esac
cp "$DTS_DIR/sm7150-samsung-a715f.dts" "$SRC/dts/upstream/src/arm64/qcom/sm7150-samsung-a715f.dts"
cp "$ROOT/uboot/configs/a71.config" "$SRC/configs/a71.config"

# Environnement par défaut : le contact initial passe par fastboot USB pour
# que "fastboot oem console" puisse remonter les logs malgré l'écran cassé.
# base garde l'environnement qcom-phone d'origine (référence).
if [ "$VARIANT" = "sdboot" ]; then
    cp "$ROOT/uboot/env/a71-sdboot.env" "$SRC/board/qualcomm/a71-sdboot.env"
    printf 'CONFIG_ENV_DEFAULT_ENV_TEXT_FILE="board/qualcomm/a71-sdboot.env"\n' \
        >>"$SRC/configs/a71.config"
elif [ "$VARIANT" != "base" ]; then
    cp "$ROOT/uboot/env/a71-fastboot.env" "$SRC/board/qualcomm/a71-fastboot.env"
    printf 'CONFIG_ENV_DEFAULT_ENV_TEXT_FILE="board/qualcomm/a71-fastboot.env"\n' \
        >>"$SRC/configs/a71.config"
fi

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

python3 "$ROOT/scripts/check-uboot-image.py" --image "$IMG" --variant "$VARIANT" \
    >"$OUTDIR/check.txt" || die "image non conforme : voir $OUTDIR/check.txt"
cat "$OUTDIR/check.txt"

sha256sum "$IMG" "$BUILD/u-boot.bin" >"$OUTDIR/SHA256SUMS"
if [ "$VARIANT" = "base" ]; then
    ENV_DESC="qcom-phone (référence)"
elif [ "$VARIANT" = "sdboot" ]; then
    ENV_DESC="boot SD automatique + fallback fastboot"
else
    ENV_DESC="fastboot USB au démarrage"
fi
if [ "$VARIANT" = "safe" ] || [ "$VARIANT" = "sdboot" ]; then
    MEM_DESC="deux banques uniLoader (~5,95 Gio)"
else
    MEM_DESC="SMEM (carte réelle)"
fi
if [ "$VARIANT" = "sdboot" ]; then
    STATUS_LINE="VALIDE APPAREIL le 2026-12-17 (SM-A715F) — voir docs/BASELINE-2026-12-17.md"
    FLASH_LINE="Flasher avec : sudo ./install.sh flash --boot-backup FILE"
else
    STATUS_LINE="NON TESTE / NE PAS FLASHER sans procedure de rollback"
    FLASH_LINE="Flasher uniquement apres validation sur appareil et sauvegarde de BOOT."
fi
cat >"$OUTDIR/STATUS.txt" <<EOF
${STATUS_LINE}
Image U-Boot pour Galaxy A71.
Variante : ${VARIANT} (base|debug|safe|sdboot)
U-Boot ${UBOOT_COMMIT}
Kernel Linux ${LINUX_COMMIT}
DTB Android : artifacts/android.dtb (en-tête, obligatoire pour sboot)
DTB U-Boot  : sm7150-samsung-a715f.dtb (ajouté à u-boot.bin)
Mémoire     : ${MEM_DESC}
Environnement : ${ENV_DESC}
Rollback    : garder un boot.img Android d'origine (docs/FLASH-AND-ROLLBACK.md).
${FLASH_LINE}
Procédure   : docs/UBOOT-FIRST-FLASH.md
EOF

info "variante : $VARIANT"
info "image candidate : $IMG"
cat "$OUTDIR/header.txt"
cat "$OUTDIR/SHA256SUMS"
info "statut : $STATUS_LINE"
