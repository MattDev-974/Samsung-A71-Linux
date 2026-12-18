#!/usr/bin/env bash
# Cross-compile the mainline kernel pinned by manifest.yaml
# (WiiPlayer2/linux-sm7150, branche 2025-10-13-display) for the Galaxy A71
# and copy Image + DTB to out/.
#
# The kernel build system passes CROSS_COMPILE / source paths through
# unquoted shells, so paths must not contain spaces.  This workspace path does
# contain a space, therefore the script re-executes itself inside a private
# mount namespace where the workspace is also reachable as /mnt.
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

# shellcheck source=scripts/common.sh
. "$ROOT/scripts/common.sh"
# shellcheck source=configs/build-tools.lock
. "$ROOT/configs/build-tools.lock"

if [[ "$ROOT" == *" "* ]]; then
    # shellcheck disable=SC2016 # $1 est expanse par le bash interieur
    exec unshare -rm bash -c 'mount --bind "$1" /mnt && exec bash /mnt/scripts/build-kernel.sh' _ "$ROOT"
fi

BUILD="$ROOT/build"
KSRC="$ROOT/src/kernel"
KOUT="$ROOT/work/kernel-build/kbuild"
TC="$ROOT/toolchain/aarch64--glibc--stable-2024.05-1/bin/aarch64-buildroot-linux-gnu-"

mkdir -p "$BUILD" "$ROOT/out"

KERNEL_COMMIT=$(manifest_get "$MANIFEST" kernel.commit) || die "manifeste : kernel.commit absente"
if is_todo_value "$KERNEL_COMMIT"; then
    die "manifeste : kernel.commit non résolue ($KERNEL_COMMIT)"
fi

# Memes variables que scripts/kernel-build.sh : l'Image doit etre
# reproductible (pas d'horodatage ni d'utilisateur hote).
: "${SOURCE_DATE_EPOCH:=$(git -C "$KSRC" show -s --format=%ct "$KERNEL_COMMIT" 2>/dev/null || date +%s)}"
export SOURCE_DATE_EPOCH
KBUILD_BUILD_TIMESTAMP=$(LC_ALL=C TZ=UTC date -u -d "@$SOURCE_DATE_EPOCH" '+%Y-%m-%d %H:%M:%S UTC')
export KBUILD_BUILD_TIMESTAMP KBUILD_BUILD_USER=a71-builder KBUILD_BUILD_HOST=a71-build KBUILD_BUILD_VERSION=1
CONFIG_SHA=$(manifest_get "$MANIFEST" kernel_config.vendored_sha256) || die "manifeste : kernel_config.vendored_sha256 absente"
if is_todo_value "$CONFIG_SHA"; then
    die "manifeste : kernel_config.vendored_sha256 non résolue"
fi
A71_CONFIG_SHA=$(manifest_get "$MANIFEST" kernel_config.a71_sha256 2>/dev/null || true)

[ -x "${TC}gcc" ] ||
    die "toolchain absente : ${TC}gcc (lancer scripts/prepare-toolchain.sh)"
for _tool in git make gzip tar bison flex xxd sha256sum; do
    command -v "$_tool" >/dev/null 2>&1 ||
        die "outil hôte absent : $_tool (paquet build-essential/bison/flex/xxd)"
done

if [ ! -d "$KSRC/.git" ]; then
    info ">> sources noyau absentes : récupération depuis le manifeste"
    "$ROOT/scripts/fetch-sources.sh" --kernel
fi

[ -d "$KSRC" ] || die "sources noyau absentes : $KSRC (voir docs/BUILD.md)"
if [ -e "$KSRC/.git" ]; then
    ACTUAL_COMMIT=$(git -C "$KSRC" rev-parse HEAD 2>/dev/null || true)
    [ "$ACTUAL_COMMIT" = "$KERNEL_COMMIT" ] ||
        die "commit noyau $ACTUAL_COMMIT != $KERNEL_COMMIT (manifeste)"
else
    warn "src/kernel sans .git : commit noyau non vérifiable"
fi

# The kernel's timeconst generation needs `bc`, which is not installed
# everywhere.  Use a prebuilt binary unpacked under build/tools (x86_64 host).
if ! command -v bc >/dev/null 2>&1 && [ ! -x "$ROOT/build/tools/bcroot/usr/bin/bc" ]; then
    echo ">> fetching bc (kernel build dependency)"
    mkdir -p "$ROOT/build/tools/bcroot"
    tmp="$ROOT/build/tools/bc.pkg.tar.zst"
    curl --fail --show-error --location --silent --output "$tmp" "$BC_URL" ||
        die "téléchargement bc impossible"
    got=$(sha256sum "$tmp" | awk '{print $1}')
    [ "$got" = "$BC_SHA256" ] ||
        die "SHA-256 bc invalide (attendu $BC_SHA256, obtenu $got)"
    tar --zstd -xf "$tmp" -C "$ROOT/build/tools/bcroot"
fi

# Les chemins utilisateur sont relatifs au depot, pas a src/kernel.
if [ -n "${A71_KERNEL_CONFIG:-}" ]; then
    case "$A71_KERNEL_CONFIG" in
        /*) ;;
        *) A71_KERNEL_CONFIG="$ROOT/$A71_KERNEL_CONFIG" ;;
    esac
fi

cd "$KSRC"
export ARCH=arm64 CROSS_COMPILE="$TC"
command -v bc >/dev/null 2>&1 || export PATH="$ROOT/build/tools/bcroot/usr/bin:$PATH"

# Config par defaut : la config A71 connue bonne (ecran + USB/PHY en dur),
# extraite de l'ancien boot.img (tag v0.1-uniloader). A71_KERNEL_CONFIG permet d'en choisir une
# autre ; sans fichier A71, on retombe sur pmaports + a71-extra.
A71_CONFIG="$ROOT/configs/a71-kernel.config"
CONFIG_FILE=${A71_KERNEL_CONFIG:-$A71_CONFIG}
mkdir -p "$KOUT"
if [ -n "${A71_KERNEL_CONFIG:-}" ]; then
    [ -f "$CONFIG_FILE" ] || die "config noyau absente : $CONFIG_FILE"
    echo ">> config noyau imposée : $CONFIG_FILE"
    cp "$CONFIG_FILE" "$KOUT/.config"
    make -s O="$KOUT" olddefconfig
elif [ -f "$A71_CONFIG" ]; then
    [ -n "$A71_CONFIG_SHA" ] || die "manifeste : kernel_config.a71_sha256 absente"
    GOT_SHA=$(sha256sum "$A71_CONFIG" | awk '{print $1}')
    [ "$GOT_SHA" = "$A71_CONFIG_SHA" ] ||
        die "SHA-256 de $A71_CONFIG invalide (attendu $A71_CONFIG_SHA, obtenu $GOT_SHA)"
    echo ">> config A71 connue bonne : $A71_CONFIG"
    cp "$A71_CONFIG" "$KOUT/.config"
    make -s O="$KOUT" olddefconfig
else
    PMOS_CONFIG="$ROOT/configs/upstream/pmaports-sm7150.config"
    [ -f "$PMOS_CONFIG" ] || die "config pmaports vendoree absente : $PMOS_CONFIG"
    GOT_SHA=$(sha256sum "$PMOS_CONFIG" | awk '{print $1}')
    [ "$GOT_SHA" = "$CONFIG_SHA" ] ||
        die "SHA-256 de $PMOS_CONFIG invalide (attendu $CONFIG_SHA, obtenu $GOT_SHA)"
    echo ">> config pmaports vendoree + extras a71"
    cp "$PMOS_CONFIG" "$KOUT/.config"
    scripts/kconfig/merge_config.sh -m -O "$KOUT" "$KOUT/.config" \
        "$ROOT/configs/a71-extra.config" >/dev/null
    make -s O="$KOUT" olddefconfig
fi

if [ -n "${A71_INITRAMFS_DIR:-}" ]; then
    case "$A71_INITRAMFS_DIR" in
        /*) INITRD_ABS=$A71_INITRAMFS_DIR ;;
        *) INITRD_ABS="$ROOT/$A71_INITRAMFS_DIR" ;;
    esac
    [ -d "$INITRD_ABS" ] || die "initramfs absent : $INITRD_ABS"
    INITRD_ABS=$(realpath -e -- "$INITRD_ABS") ||
        die "chemin initramfs invalide : $INITRD_ABS"
    scripts/config --file "$KOUT/.config" --set-str INITRAMFS_SOURCE "$INITRD_ABS"
    make -s O="$KOUT" olddefconfig
    # build-initramfs.sh fixe les mtimes a SOURCE_DATE_EPOCH (souvent plus
    # ancien que le cpio deja genere) : sans suppression explicite, make
    # reutilise l'ancien initramfs integre.
    rm -f "$KOUT/usr/initramfs_data.cpio" "$KOUT/usr/initramfs_data.cpio.gz" \
        "$KOUT/usr/.initramfs_data.cpio.d"
    echo ">> initramfs integre au noyau : $INITRD_ABS"
fi

echo ">> building Image + dtbs (-j$(nproc))"
make -j"$(nproc)" O="$KOUT" Image qcom/sm7150-samsung-a715f.dtb

# Optional: build the module set too (needed for Wi-Fi/ath10k, panel, etc.).
if [ "${A71_MODULES:-0}" = "1" ]; then
    echo ">> building modules"
    make -j"$(nproc)" O="$KOUT" modules
    rm -rf "$ROOT/build/modroot"
    make -s O="$KOUT" modules_install \
        INSTALL_MOD_PATH="$ROOT/build/modroot" INSTALL_MOD_STRIP=1
    depmod -b "$ROOT/build/modroot" 2>/dev/null || true
    echo ">> modules installed in build/modroot"
fi

cp "$KOUT/arch/arm64/boot/Image" "$ROOT/out/Image"
cp "$KOUT/arch/arm64/boot/dts/qcom/sm7150-samsung-a715f.dtb" "$ROOT/out/dtb"
cp "$KOUT/.config" "$ROOT/out/kernel.config"

# Le binaire livre doit contenir le vrai initramfs (avec /init), pas le
# repertoire de publication de build-initramfs.sh (build-a/, build-b/, ...).
if [ -n "${A71_INITRAMFS_DIR:-}" ]; then
    python3 "$ROOT/scripts/check-embedded-initramfs.py" \
        --image "$ROOT/out/Image" --staging "$A71_INITRAMFS_DIR" ||
        die "initramfs integre invalide : $A71_INITRAMFS_DIR"
fi

# Bake the console/misc kernel command line into the device tree as well: the
# DTB embarquee est la source de verite pour la console du noyau.
export PATH="$KOUT/scripts/dtc:$PATH"
python3 "$ROOT/scripts/dtb-bootargs.py" "$ROOT/out/dtb" \
    "console=tty0 console=ttyMSM0,115200n8 consoleblank=0 loglevel=7"
echo ">> done: out/Image out/dtb"
