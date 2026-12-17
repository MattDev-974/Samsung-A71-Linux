#!/usr/bin/env bash
# shellcheck shell=bash disable=SC2317,SC2329
#
# build-all.sh - reconstruit toute la chaine U-Boot/sdboot depuis zero.
#
#   ./scripts/build-all.sh                 # tout, en reutilisant l'existant
#   ./scripts/build-all.sh --force         # tout reconstruire
#   ./scripts/build-all.sh --from rootfs   # reprendre a une etape
#   ./scripts/build-all.sh --only sd       # une seule etape
#   ./scripts/build-all.sh --dry-run       # afficher les commandes
#   sudo ./scripts/build-all.sh --install-deps
#
# Etapes : deps fetch toolchain minirootfs apkbootstrap kernel base modules
#          rootfs initramfs image dtb uboot finalize ext4 sd
#
# Aucun flash, aucun montage, aucun sudo sauf --install-deps.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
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
    if [ "$INSTALL_DEPS" = 1 ]; then
        run "$REPO_ROOT/scripts/host-deps.sh" install
    else
        run "$REPO_ROOT/scripts/host-deps.sh" check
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
    run "$REPO_ROOT/scripts/prepare-apk-bootstrap.sh" --work-dir "$REPO_ROOT/work" "${extra[@]}"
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
    run python3 "$REPO_ROOT/scripts/make-headless-dtb.py" \
        "$REPO_ROOT/out/dtb" "$REPO_ROOT/out/a71-headless.dtb" "${extra[@]}"
}

step_uboot() {
    run_env "A71_UBOOT_VARIANT=sdboot CROSS_COMPILE=$CROSS_COMPILE" \
        "$REPO_ROOT/scripts/build-uboot.sh"
}

step_finalize() {
    run "$REPO_ROOT/scripts/finalize-rootfs-boot.sh" \
        --rootfs "$ROOTFS_FUNC" \
        --image "$REPO_ROOT/out/Image-embedded" \
        --dtb "$REPO_ROOT/out/a71-headless.dtb"
}

step_ext4() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/build-rootfs-image.sh" \
        --rootfs "$ROOTFS_FUNC" \
        --ownership-manifest "$ROOTFS_FUNC/reports/ownership-manifest.txt" \
        --output "$REPO_ROOT/work/sdcard/A71ROOT.ext4" \
        --source-date-epoch "$EPOCH" "${extra[@]}"
}

step_sd() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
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
say "installation : sudo $REPO_ROOT/scripts/a71-disk-install.sh --device /dev/sdX"
exit "$EXIT_OK"
