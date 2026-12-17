#!/usr/bin/env bash
# shellcheck shell=bash disable=SC2317,SC2329
#
# build.sh - reconstruit toute la chaine U-Boot/sdboot depuis zero.
#
#   ./build.sh                 # tout, en reutilisant l'existant
#   ./build.sh --force         # tout reconstruire
#   ./build.sh --from rootfs   # reprendre a une etape
#   ./build.sh --only sd       # une seule etape
#   ./build.sh --dry-run       # afficher les commandes
#   sudo ./build.sh --install-deps
#
# Etapes : deps fetch toolchain minirootfs apkbootstrap kernel base modules
#          rootfs initramfs image dtb uboot finalize ext4 sd
#
# Aucun flash, aucun montage, aucun sudo sauf --install-deps.

set -Eeuo pipefail

REPO_ROOT=$(cd "$(dirname "$0")" && pwd)
PROG=$(basename "$0")

EXIT_OK=0
EXIT_USAGE=2
EXIT_STEP=3

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - build complet A71 (noyau, U-Boot, rootfs, image SD)

Usage
  $PROG [options]

Options
  --from STEP       commencer a cette etape
  --only STEP       executer uniquement cette etape
  --force           reconstruire les sorties existantes
  --skip-existing   ne rien faire si la sortie de l'etape existe (defaut)
  --install-deps    installer les dependances hote (root/sudo)
  --local-deps      extraire fdisk/kmod dans build/tools/host (sans root)
  --no-deps         ne pas verifier les dependances
  --jobs N          parallelisme compilation (defaut nproc)
  --epoch N         SOURCE_DATE_EPOCH (defaut 1760369959)
  --dry-run         afficher les commandes sans executer
  -h, --help

Etapes
  deps fetch toolchain minirootfs apkbootstrap kernel base modules rootfs
  initramfs image dtb uboot finalize ext4 sd
EOF
}


# --- dependances hote ---------------------------------------------------
REQUIRED_TOOLS=(
    bash awk sed grep tar gzip xz git make gcc bison flex bc xxd cpio curl
    python3 perl file openssl sha256sum findmnt lsblk dd
    mke2fs debugfs e2fsck dumpe2fs resize2fs sfdisk blockdev depmod
)
missing_required() {
    local t
    for t in "${REQUIRED_TOOLS[@]}"; do
        command -v "$t" >/dev/null 2>&1 || printf '%s\n' "$t"
    done
}
pkg_manager() {
    if command -v apt-get >/dev/null 2>&1; then printf 'apt\n'
    elif command -v dnf >/dev/null 2>&1; then printf 'dnf\n'
    elif command -v pacman >/dev/null 2>&1; then printf 'pacman\n'
    else printf 'unknown\n'
    fi
}
run_as_root() {
    if [ "$(id -u)" = 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        die_code "$EXIT_STEP" "root ou sudo requis pour installer les paquets"
    fi
}
install_local_debian() {
    command -v apt-get >/dev/null 2>&1 ||
        die_code "$EXIT_STEP" "--local-deps exige apt-get (Debian/Ubuntu)"
    command -v dpkg-deb >/dev/null 2>&1 ||
        die_code "$EXIT_STEP" "--local-deps exige dpkg-deb"
    mkdir -p "$REPO_ROOT/build/tools/host/debs" "$REPO_ROOT/build/tools/host/localbin"
    (
        cd "$REPO_ROOT/build/tools/host/debs"
        apt-get download fdisk kmod libkmod2 >/dev/null 2>&1 ||
            die_code "$EXIT_STEP" "apt-get download fdisk/kmod impossible"
        for deb in fdisk_*.deb kmod_*.deb libkmod2_*.deb; do
            [ -f "$deb" ] || continue
            dpkg-deb -x "$deb" "$REPO_ROOT/build/tools/host"
        done
    )
    if [ -x "$REPO_ROOT/build/tools/host/bin/kmod" ]; then
        ln -sf ../bin/kmod "$REPO_ROOT/build/tools/host/localbin/depmod"
    elif [ -x "$REPO_ROOT/build/tools/host/usr/bin/kmod" ]; then
        ln -sf ../usr/bin/kmod "$REPO_ROOT/build/tools/host/localbin/depmod"
    fi
    say "outils locaux extraits dans build/tools/host"
}
check_deps() {
    local missing
    missing=$(missing_required)
    if [ -z "$missing" ]; then
        say "dependances hote : OK"
        return 0
    fi
    say "dependances hote manquantes :"
    printf '%s\n' "$missing" | while IFS= read -r t; do
        [ -n "$t" ] && printf '  %s\n' "$t" >&2
    done
    say "installe-les : sudo $PROG --install-deps"
    return 1
}
install_deps() {
    if [ "$LOCAL_DEPS" = 1 ]; then
        install_local_debian
        check_deps
        return
    fi
    local pm
    pm=$(pkg_manager)
    case "$pm" in
        apt)
            run_as_root apt-get update
            run_as_root apt-get install -y \
                build-essential git bison flex bc vim-common cpio gzip xz-utils \
                curl python3 perl file openssl e2fsprogs fdisk kmod rsync
            ;;
        dnf)
            run_as_root dnf install -y \
                gcc gcc-c++ make git bison flex bc vim-common cpio gzip xz \
                curl python3 perl file openssl e2fsprogs util-linux kmod rsync
            ;;
        pacman)
            run_as_root pacman -Sy --needed --noconfirm \
                base-devel git bison flex bc vim cpio gzip xz curl python \
                perl file openssl e2fsprogs util-linux kmod rsync
            ;;
        *)
            die_code "$EXIT_STEP" "gestionnaire de paquets inconnu ; utilise --local-deps ou installe les outils listes"
            ;;
    esac
    check_deps
}

STEPS=(
    deps fetch toolchain minirootfs apkbootstrap kernel base modules rootfs
    initramfs image dtb uboot finalize ext4 sd
)

FROM=""
ONLY=""
FORCE=0
SKIP_EXISTING=1
SKIP_EXPLICIT=0
INSTALL_DEPS=0
LOCAL_DEPS=0
CHECK_DEPS=1
JOBS=$(nproc 2>/dev/null || echo 4)
EPOCH=${SOURCE_DATE_EPOCH:-1760369959}
DRY_RUN=0

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --from) [ $# -ge 2 ] || usage_error "--from attend une etape"; FROM=$2; shift ;;
        --only) [ $# -ge 2 ] || usage_error "--only attend une etape"; ONLY=$2; shift ;;
        --force) FORCE=1 ;;
        --skip-existing) SKIP_EXISTING=1; SKIP_EXPLICIT=1 ;;
        --install-deps) INSTALL_DEPS=1 ;;
        --local-deps) LOCAL_DEPS=1 ;;
        --no-deps) CHECK_DEPS=0 ;;
        --jobs) [ $# -ge 2 ] || usage_error "--jobs attend un entier"; JOBS=$2; shift ;;
        --epoch) [ $# -ge 2 ] || usage_error "--epoch attend un entier"; EPOCH=$2; shift ;;
        --dry-run) DRY_RUN=1 ;;
        *) usage_error "option inconnue : $1" ;;
    esac
    shift
done
if [ -n "$ONLY" ] && [ "$SKIP_EXPLICIT" = 0 ]; then
    SKIP_EXISTING=0
fi
export SOURCE_DATE_EPOCH=$EPOCH
export A71_EXPECTED_MODULES=${A71_EXPECTED_MODULES:-581}
export PATH="$REPO_ROOT/build/tools/host/localbin:$REPO_ROOT/build/tools/host/sbin:$REPO_ROOT/build/tools/host/usr/sbin:$PATH"
export LD_LIBRARY_PATH="$REPO_ROOT/build/tools/host/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"

step_index() {
    local name=$1 i
    for i in "${!STEPS[@]}"; do
        [ "${STEPS[$i]}" = "$name" ] && { echo "$i"; return 0; }
    done
    return 1
}

if [ -n "$ONLY" ]; then step_index "$ONLY" >/dev/null || true; fi
if [ -n "$FROM" ]; then step_index "$FROM" >/dev/null || true; fi
if [ -n "$ONLY" ] && ! step_index "$ONLY" >/dev/null; then
    usage_error "etape inconnue : $ONLY"
fi
if [ -n "$FROM" ] && ! step_index "$FROM" >/dev/null; then
    usage_error "etape inconnue : $FROM"
fi

TC_NAME=aarch64--glibc--stable-2024.05-1
TC_BASE="$REPO_ROOT/toolchain/$TC_NAME"
TC_GCC="$TC_BASE/bin/aarch64-buildroot-linux-gnu-gcc"
CROSS_COMPILE="$TC_BASE/bin/aarch64-buildroot-linux-gnu-"
KERNEL_BUILD="$REPO_ROOT/work/kernel-build"
ROOTFS_BASE="$REPO_ROOT/work/rootfs/rootfs-base"
ROOTFS_MODULES="$REPO_ROOT/work/rootfs/rootfs-with-modules"
ROOTFS_FUNC="$REPO_ROOT/work/rootfs/rootfs-functional"
INITRAMFS_DIR="$REPO_ROOT/build/initramfs-root"

run() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '[dry-run] %s\n' "$*" >&2
    else
        "$@"
    fi
}

run_env() {
    local envs=$1
    shift
    if [ "$DRY_RUN" = 1 ]; then
        printf '[dry-run] env %s %s\n' "$envs" "$*" >&2
    else
        # shellcheck disable=SC2086
        env $envs "$@"
    fi
}

exists() { [ -e "$1" ]; }

step_deps() {
    if [ "$CHECK_DEPS" = 0 ]; then
        say "dependances : verification ignoree (--no-deps)"
        return 0
    fi
    if [ "$DRY_RUN" = 1 ]; then
        printf '[dry-run] verification/installation des dependances\n' >&2
        return 0
    fi
    if [ "$INSTALL_DEPS" = 1 ]; then
        install_deps
    else
        check_deps || die_code "$EXIT_STEP" "dependances manquantes"
    fi
}

step_fetch() {
    if [ -d "$REPO_ROOT/src/kernel/.git" ] && [ -d "$REPO_ROOT/build/uboot-src/.git" ]; then
        run "$REPO_ROOT/scripts/fetch-sources.sh" --check
    else
        run "$REPO_ROOT/scripts/fetch-sources.sh" --all
    fi
}

step_toolchain() {
    if exists "$TC_GCC"; then
        say "toolchain deja presente : $TC_BASE"
        return 0
    fi
    run "$REPO_ROOT/scripts/prepare-toolchain.sh" \
        --manifest "$REPO_ROOT/manifest.yaml" \
        --cache-dir "$REPO_ROOT/work/toolchain-cache" \
        --work-dir "$REPO_ROOT/work/toolchain-prep"
    if [ "$DRY_RUN" != 1 ]; then
        [ -x "$REPO_ROOT/work/toolchain-prep/toolchain/toolchain-root/bin/aarch64-buildroot-linux-gnu-gcc" ] ||
            die_code "$EXIT_STEP" "toolchain preparee introuvable"
        ln -sfn "$REPO_ROOT/work/toolchain-prep/toolchain/toolchain-root" "$TC_BASE"
    fi
}

step_minirootfs() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/prepare-rootfs.sh" \
        --manifest "$REPO_ROOT/manifest.yaml" \
        --cache-dir "$REPO_ROOT/work/rootfs-cache" \
        --work-dir "$REPO_ROOT/work" "${extra[@]}"
}

step_apkbootstrap() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/internal/prepare-apk-bootstrap.sh" --work-dir "$REPO_ROOT/work" "${extra[@]}"
}

step_kernel() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/kernel-build.sh" \
        --kernel-source "$REPO_ROOT/src/kernel" \
        --config "$REPO_ROOT/configs/a71-kernel.config" \
        --toolchain-root "$TC_BASE" \
        --output "$KERNEL_BUILD" \
        --jobs "$JOBS" "${extra[@]}"
}

step_base() {
    run "$REPO_ROOT/scripts/build-base.sh" "$REPO_ROOT/out/a71-base.tar.gz"
}

step_modules() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    local depmod
    depmod=$(command -v depmod 2>/dev/null || echo "$REPO_ROOT/build/tools/host/localbin/depmod")
    run "$REPO_ROOT/scripts/integrate-kernel-modules.sh" \
        --manifest "$REPO_ROOT/manifest.yaml" \
        --rootfs-base "$ROOTFS_BASE" \
        --kernel-build "$KERNEL_BUILD" \
        --output "$ROOTFS_MODULES" \
        --depmod "$depmod" "${extra[@]}"
}

step_rootfs() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/build-rootfs-functional.sh" \
        --manifest "$REPO_ROOT/manifest.yaml" \
        --rootfs-in "$ROOTFS_MODULES" \
        --apk-root "$REPO_ROOT/work/apk-bootstrap/root" \
        --output "$ROOTFS_FUNC" "${extra[@]}"
}

step_initramfs() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/build-initramfs.sh" \
        --rootfs "$ROOTFS_FUNC" \
        --kernel-config "$KERNEL_BUILD/kbuild/.config" \
        --kernel-release 6.18.0-rc1-a71+ \
        --output "$INITRAMFS_DIR" \
        --source-date-epoch "$EPOCH" "${extra[@]}"
}

step_image() {
    run_env "A71_MODULES=0 A71_INITRAMFS_DIR=$INITRAMFS_DIR" \
        "$REPO_ROOT/scripts/build-kernel.sh"
    if [ "$DRY_RUN" != 1 ]; then
        cp -f "$REPO_ROOT/out/Image" "$REPO_ROOT/out/Image-embedded" ||
            die_code "$EXIT_STEP" "copie out/Image -> out/Image-embedded impossible"
    fi
}

step_dtb() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run python3 "$REPO_ROOT/scripts/internal/make-headless-dtb.py" \
        "$REPO_ROOT/out/dtb" "$REPO_ROOT/out/a71-headless.dtb" "${extra[@]}"
}

step_uboot() {
    run_env "A71_UBOOT_VARIANT=sdboot CROSS_COMPILE=$CROSS_COMPILE" \
        "$REPO_ROOT/scripts/build-uboot.sh"
}

step_finalize() {
    run "$REPO_ROOT/scripts/internal/finalize-rootfs-boot.sh" \
        --rootfs "$ROOTFS_FUNC" \
        --image "$REPO_ROOT/out/Image-embedded" \
        --dtb "$REPO_ROOT/out/a71-headless.dtb"
}

step_ext4() {
    local extra=()
    if [ "$FORCE" = 1 ]; then
        extra+=(--force)
        rm -f "$REPO_ROOT/work/sdcard/A71ROOT.ext4.pre-h2"
    fi
    run "$REPO_ROOT/scripts/build-rootfs-image.sh" \
        --rootfs "$ROOTFS_FUNC" \
        --ownership-manifest "$ROOTFS_FUNC/reports/ownership-manifest.txt" \
        --output "$REPO_ROOT/work/sdcard/A71ROOT.ext4" \
        --source-date-epoch "$EPOCH" "${extra[@]}"
}

step_sd() {
    local extra=()
    if [ "$FORCE" = 1 ]; then
        extra+=(--force)
        rm -f "$REPO_ROOT/work/sdcard/a71-sd.img.pre-h3"
    fi
    run "$REPO_ROOT/scripts/build-sd-image.sh" \
        --rootfs-image "$REPO_ROOT/work/sdcard/A71ROOT.ext4" \
        --output "$REPO_ROOT/work/sdcard/a71-sd.img" "${extra[@]}"
}

step_output() {
    case "$1" in
        fetch) printf '%s\n' "$REPO_ROOT/src/kernel" ;;
        toolchain) printf '%s\n' "$TC_GCC" ;;
        minirootfs) printf '%s\n' "$ROOTFS_BASE/etc/alpine-release" ;;
        apkbootstrap) printf '%s\n' "$REPO_ROOT/work/apk-bootstrap/root/sbin/apk" ;;
        kernel) printf '%s\n' "$KERNEL_BUILD/build-summary.txt" ;;
        base) printf '%s\n' "$REPO_ROOT/out/a71-base.tar.gz" ;;
        modules) printf '%s\n' "$ROOTFS_MODULES/lib/modules" ;;
        rootfs) printf '%s\n' "$ROOTFS_FUNC/etc/alpine-release" ;;
        initramfs) printf '%s\n' "$INITRAMFS_DIR/init" ;;
        image) printf '%s\n' "$REPO_ROOT/out/Image-embedded" ;;
        dtb) printf '%s\n' "$REPO_ROOT/out/a71-headless.dtb" ;;
        uboot) printf '%s\n' "$REPO_ROOT/out/uboot/sdboot/boot-uboot-sdboot-UNTESTED.img" ;;
        finalize) printf '%s\n' "$ROOTFS_FUNC/boot/Image-embedded" ;;
        ext4) printf '%s\n' "$REPO_ROOT/work/sdcard/A71ROOT.ext4" ;;
        sd) printf '%s\n' "$REPO_ROOT/work/sdcard/a71-sd.img" ;;
        *) printf '\n' ;;
    esac
}

START=0
END=$((${#STEPS[@]} - 1))
if [ -n "$ONLY" ]; then
    START=$(step_index "$ONLY")
    END=$START
elif [ -n "$FROM" ]; then
    START=$(step_index "$FROM")
fi

for i in $(seq "$START" "$END"); do
    step=${STEPS[$i]}
    out=$(step_output "$step")
    if [ "$SKIP_EXISTING" = 1 ] && [ "$FORCE" != 1 ] && [ -n "$out" ] && exists "$out"; then
        say "[$((i + 1))/${#STEPS[@]}] $step : deja present ($out)"
        continue
    fi
    say "[$((i + 1))/${#STEPS[@]}] $step"
    "step_$step" || die_code "$EXIT_STEP" "etape en echec : $step"
done

say "build termine"
say "image SD : $REPO_ROOT/work/sdcard/a71-sd.img"
say "U-Boot   : $REPO_ROOT/out/uboot/sdboot/boot-uboot-sdboot-UNTESTED.img"
say "installation : sudo $REPO_ROOT/install.sh sd /dev/sdX"
exit "$EXIT_OK"
