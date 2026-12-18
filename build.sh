#!/usr/bin/env bash
# shellcheck shell=bash disable=SC2317,SC2329
#
# build.sh - reconstruit toute la chaine U-Boot/sdboot depuis zero.
#
#   ./build.sh                 # tout, en reutilisant l'existant
#   ./build.sh --force         # tout reconstruire
#   ./build.sh --from rootfs   # reprendre a une etape
#   ./build.sh --to rootfs     # s'arreter apres une etape
#   ./build.sh --only sd       # une seule etape
#   ./build.sh kernel          # noyau seulement (deps/fetch/toolchain/kernel)
#   ./build.sh uboot           # U-Boot seulement (deps/fetch/toolchain/uboot)
#   ./build.sh image           # chaine complete jusqu'a l'image SD
#   ./build.sh all             # tout
#   ./build.sh --dry-run       # afficher les commandes
#   sudo ./build.sh --install-deps
#
# Etapes : deps fetch toolchain minirootfs apkbootstrap kernel base modules
#          rootfs initramfs image dtb uboot heimdall finalize ext4 sd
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
  $PROG [kernel|uboot|image|all|deps|fetch] [options]
  $PROG [options]

Raccourcis
  kernel            noyau + modules (deps, fetch, toolchain, kernel)
  uboot             U-Boot sdboot (deps, fetch, toolchain, uboot)
  image             chaine complete jusqu'a l'image SD
  all               tout (defaut)
  deps              verification des dependances hote
  fetch             sources epinglees + toolchain

Options
  --from STEP       commencer a cette etape
  --to STEP         s'arreter apres cette etape
  --only STEP       executer uniquement cette etape
  --force           reconstruire les sorties existantes
  --clean           alias de --force
  --kernel-config FILE  configuration noyau (defaut configs/a71-kernel.config)
  --uboot-variant NAME  variante U-Boot (defaut sdboot)
  --skip-existing   ne rien faire si la sortie de l'etape existe (defaut)
  --install-deps    installer les dependances hote (root/sudo)
  --local-deps      extraire fdisk/kmod dans build/tools/host (sans root)
  --no-deps         ne pas verifier les dependances
  --jobs N          parallelisme compilation (defaut nproc)
  --epoch N         SOURCE_DATE_EPOCH (defaut 1760369959)
  --dry-run         afficher les commandes sans executer
  -h, --help

Sorties
  out/BUILDINFO.txt       informations de build + hashes
  out/a71-build.json      manifeste utilise par setup.sh et flash-uboot.sh

Etapes
  deps fetch toolchain minirootfs apkbootstrap kernel base modules rootfs
  initramfs image dtb uboot heimdall finalize ext4 sd
EOF
}


# --- dependances hote ---------------------------------------------------
REQUIRED_TOOLS=(
    bash awk sed grep tar gzip xz git make gcc g++ bison flex bc xxd cpio curl
    python3 perl file openssl sha256sum findmnt lsblk dd
    mke2fs debugfs e2fsck dumpe2fs resize2fs sfdisk blockdev depmod
    cmake pkg-config rsync dtc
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
                curl python3 perl file openssl e2fsprogs fdisk kmod rsync \
                cmake pkg-config libusb-1.0-0-dev zlib1g-dev device-tree-compiler
            ;;
        dnf)
            run_as_root dnf install -y \
                gcc gcc-c++ make git bison flex bc vim-common cpio gzip xz \
                curl python3 perl file openssl e2fsprogs util-linux kmod rsync \
                cmake pkgconf-pkg-config libusb1-devel zlib-devel dtc
            ;;
        pacman)
            # Pas de -y (mise a jour partielle non supportee sur Arch) et pas de
            # "zlib" en dur : sur Arch/CachyOS il est fourni par zlib-ng-compat et
            # l'installer provoque un conflit. "pacman -T" ne renvoie que les
            # dependances reellement non satisfaites (providers inclus).
            local want=(
                base-devel git bison flex bc vim cpio gzip xz curl python
                perl file openssl e2fsprogs util-linux kmod rsync
                cmake pkgconf libusb zlib
            )
            local missing=()
            mapfile -t missing < <(pacman -T "${want[@]}" || true)
            if [ "${#missing[@]}" -gt 0 ]; then
                run_as_root pacman -S --needed --noconfirm "${missing[@]}"
            else
                say "dependances deja satisfaites"
            fi
            ;;
        *)
            die_code "$EXIT_STEP" "gestionnaire de paquets inconnu ; utilise --local-deps ou installe les outils listes"
            ;;
    esac
    check_deps
}

STEPS=(
    deps fetch toolchain minirootfs apkbootstrap kernel base modules rootfs
    initramfs image dtb uboot heimdall finalize ext4 sd
)

SUBCMD=""
FROM=""
ONLY=""
TO=""
FORCE=0
SKIP_EXISTING=1
SKIP_EXPLICIT=0
INSTALL_DEPS=0
LOCAL_DEPS=0
CHECK_DEPS=1
JOBS=$(nproc 2>/dev/null || echo 4)
EPOCH=${SOURCE_DATE_EPOCH:-1760369959}
KERNEL_CONFIG=${A71_KERNEL_CONFIG:-$REPO_ROOT/configs/a71-kernel.config}
UBOOT_VARIANT=${A71_UBOOT_VARIANT:-sdboot}
DRY_RUN=0

if [ $# -gt 0 ]; then
    case "$1" in
        kernel | uboot | image | all | deps | fetch)
            SUBCMD=$1
            shift
            ;;
    esac
fi

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --from) [ $# -ge 2 ] || usage_error "--from attend une etape"; FROM=$2; shift ;;
        --only) [ $# -ge 2 ] || usage_error "--only attend une etape"; ONLY=$2; shift ;;
        --to) [ $# -ge 2 ] || usage_error "--to attend une etape"; TO=$2; shift ;;
        --force | --clean) FORCE=1 ;;
        --kernel-config) [ $# -ge 2 ] || usage_error "--kernel-config attend un fichier"; KERNEL_CONFIG=$2; shift ;;
        --uboot-variant) [ $# -ge 2 ] || usage_error "--uboot-variant attend un nom"; UBOOT_VARIANT=$2; shift ;;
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
if [ -n "$SUBCMD" ] && [ -n "$ONLY$FROM$TO" ]; then
    usage_error "le raccourci $SUBCMD est exclusif avec --only/--from/--to"
fi
if [ -n "$ONLY" ] && [ -n "$TO" ]; then
    usage_error "--only et --to sont exclusifs"
fi
if [ -n "$ONLY" ] && [ "$SKIP_EXPLICIT" = 0 ]; then
    SKIP_EXISTING=0
fi
export SOURCE_DATE_EPOCH=$EPOCH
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
if [ -n "$TO" ] && ! step_index "$TO" >/dev/null; then
    usage_error "etape inconnue : $TO"
fi

RUN_STEPS=()
if [ -n "$SUBCMD" ]; then
    case "$SUBCMD" in
        deps) RUN_STEPS=(deps) ;;
        fetch) RUN_STEPS=(deps fetch toolchain) ;;
        kernel) RUN_STEPS=(deps fetch toolchain kernel) ;;
        uboot) RUN_STEPS=(deps fetch toolchain uboot) ;;
        image | all) RUN_STEPS=("${STEPS[@]}") ;;
        *) usage_error "raccourci inconnu : $SUBCMD" ;;
    esac
else
    START=0
    END=$((${#STEPS[@]} - 1))
    if [ -n "$ONLY" ]; then
        START=$(step_index "$ONLY")
        END=$START
    elif [ -n "$FROM" ]; then
        START=$(step_index "$FROM")
    fi
    if [ -n "$TO" ]; then
        END=$(step_index "$TO")
    fi
    if [ "$START" -gt "$END" ]; then
        usage_error "--from ($START) est apres --to ($END)"
    fi
    for i in $(seq "$START" "$END"); do
        RUN_STEPS+=("${STEPS[$i]}")
    done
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

# --- marqueurs d'entree (R3) --------------------------------------------
MARKER_DIR="$REPO_ROOT/work/markers"
EXPECTED_RELEASE=${EXPECTED_RELEASE:-6.18.0-rc1-a71+}

step_inputs() {
    local f
    case "$1" in
        deps) printf '%s\n' "$REPO_ROOT/build.sh" ;;
        fetch) printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/fetch-sources.sh" ;;
        toolchain) printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/prepare-toolchain.sh" ;;
        minirootfs) printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/prepare-rootfs.sh" ;;
        apkbootstrap) printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/internal/prepare-apk-bootstrap.sh" ;;
        kernel)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/configs/a71-kernel.config" \
                "$REPO_ROOT/scripts/kernel-build.sh" "$REPO_ROOT/scripts/build-kernel.sh" \
                "$REPO_ROOT/scripts/common.sh" "$REPO_ROOT/scripts/merge-kernel-config.sh"
            ;;
        base)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/build-base.sh" \
                "$REPO_ROOT/configs/alpine-packages.lock" "$REPO_ROOT/configs/alpine-tools.lock"
            find "$REPO_ROOT/base" -type f 2>/dev/null
            ;;
        modules) printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/integrate-kernel-modules.sh" ;;
        rootfs)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/build-rootfs-functional.sh" \
                "$REPO_ROOT/configs/rootfs-mode-policy.txt" "$REPO_ROOT/scripts/rootfs-modes.py"
            find "$REPO_ROOT/base" -type f 2>/dev/null
            ;;
        initramfs)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/build-initramfs.sh" "$REPO_ROOT/scripts/mkcpio.py"
            find "$REPO_ROOT/initramfs" -type f 2>/dev/null
            ;;
        image) printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/build-kernel.sh" "$REPO_ROOT/scripts/kernel-build.sh" "$REPO_ROOT/scripts/dtb-bootargs.py" ;;
        dtb)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/internal/make-headless-dtb.py"
            find "$REPO_ROOT/uboot/dts" -type f 2>/dev/null
            ;;
        uboot)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/build-uboot.sh" \
                "$REPO_ROOT/scripts/mkbootimg.py" "$REPO_ROOT/scripts/mkcpio.py" \
                "$REPO_ROOT/scripts/android_boot.py" "$REPO_ROOT/artifacts/android.dtb"
            find "$REPO_ROOT/uboot" -type f 2>/dev/null
            ;;
        heimdall)
            printf '%s\n' "$REPO_ROOT/manifest.yaml" "$REPO_ROOT/scripts/build-heimdall.sh"
            find "$REPO_ROOT/tools/heimdall/patches" -type f 2>/dev/null
            ;;
        finalize) printf '%s\n' "$REPO_ROOT/scripts/internal/finalize-rootfs-boot.sh" "$REPO_ROOT/configs/rootfs-mode-policy.txt" ;;
        ext4) printf '%s\n' "$REPO_ROOT/scripts/build-rootfs-image.sh" "$REPO_ROOT/scripts/ext4-manifest.py" ;;
        sd) printf '%s\n' "$REPO_ROOT/scripts/build-sd-image.sh" ;;
        *) : ;;
    esac | while IFS= read -r f; do
        [ -n "$f" ] && [ -f "$f" ] && sha256sum "$f"
    done
}

step_hash() {
    step_inputs "$1" | sha256sum | awk '{print $1}'
}

marker_matches() {
    local step=$1 marker="$MARKER_DIR/$1.sha256" current
    [ -f "$marker" ] || return 1
    current=$(step_hash "$step")
    [ "$(cat "$marker")" = "$current" ]
}

write_marker() {
    local step=$1
    [ "$DRY_RUN" = 1 ] && return 0
    mkdir -p "$MARKER_DIR"
    step_hash "$step" >"$MARKER_DIR/$step.sha256"
}

# R4 : le vermagic de CHAQUE module doit correspondre au noyau construit.
module_vermagic() {
    local ko=$1
    if command -v modinfo >/dev/null 2>&1; then
        modinfo -F vermagic "$ko" 2>/dev/null | awk '{print $1}'
    else
        # .modinfo contient "vermagic=<release> SMP ..." en clair.
        grep -a -o 'vermagic=[^[:space:]]*' "$ko" 2>/dev/null |
            head -n 1 | cut -d= -f2
    fi
}

check_modules_vermagic() {
    [ "$DRY_RUN" = 1 ] && return 0
    local root=$1 modules_dir ko vermagic count=0 bad=0
    [ -n "$root" ] || die_code "$EXIT_STEP" "vermagic : repertoire absent"
    modules_dir="$root/lib/modules/$EXPECTED_RELEASE"
    [ -d "$modules_dir" ] || die_code "$EXIT_STEP" "vermagic : modules absents ($modules_dir)"
    while IFS= read -r -d '' ko; do
        count=$((count + 1))
        vermagic=$(module_vermagic "$ko")
        if [ "$vermagic" != "$EXPECTED_RELEASE" ]; then
            say "vermagic KO : ${vermagic:-absent} != $EXPECTED_RELEASE ($ko)"
            bad=1
        fi
    done < <(find "$modules_dir" -name '*.ko' -print0)
    [ "$count" -gt 0 ] || die_code "$EXIT_STEP" "vermagic : aucun module .ko"
    [ "$bad" = 0 ] || die_code "$EXIT_STEP" "vermagic : modules incompatibles avec $EXPECTED_RELEASE"
    say "vermagic OK : $count modules ($EXPECTED_RELEASE)"
}

write_buildinfo() {
    [ "$DRY_RUN" = 1 ] && return 0
    local out="$REPO_ROOT/out/BUILDINFO.txt"
    {
        printf 'build_date=%s\n' "$(date -Is)"
        printf 'source_date_epoch=%s\n' "$EPOCH"
        printf 'host=%s\n' "$(uname -a)"
        printf 'jobs=%s\n' "$JOBS"
        if git -C "$REPO_ROOT" rev-parse HEAD >/dev/null 2>&1; then
            printf 'git_head=%s\n' "$(git -C "$REPO_ROOT" rev-parse HEAD)"
            printf 'git_dirty=%s\n' "$(git -C "$REPO_ROOT" status --porcelain | wc -l)"
        fi
        printf 'kernel_commit=%s\n' "$(awk '/^kernel:/{f=1} f&&/^  commit:/{print $2; exit}' "$REPO_ROOT/manifest.yaml")"
        printf 'uboot_commit=%s\n' "$(awk '/^uboot:/{f=1} f&&/^  commit:/{print $2; exit}' "$REPO_ROOT/manifest.yaml")"
        printf 'alpine_version=%s\n' "$(awk '/^distribution:/{f=1} f&&/^  version:/{print $2; exit}' "$REPO_ROOT/manifest.yaml")"
        printf 'toolchain=%s\n' "$(awk '/^toolchain:/{f=1} f&&/^  version:/{print $2; exit}' "$REPO_ROOT/manifest.yaml")"
        printf 'gcc=%s\n' "$(gcc --version 2>/dev/null | head -n 1)"
        printf 'python=%s\n' "$(python3 --version 2>&1)"
        printf 'e2fsprogs=%s\n' "$(mke2fs -V 2>&1 | head -n 1)"
        printf 'openssl=%s\n' "$(openssl version 2>/dev/null | head -n 1)"
        printf 'kmod=%s\n' "$(depmod --version 2>/dev/null | head -n 1)"
        for f in out/Image-embedded out/a71-headless.dtb \
            out/uboot/sdboot/boot-uboot-sdboot.img \
            work/sdcard/A71ROOT.ext4 work/sdcard/a71-sd.img; do
            [ -f "$REPO_ROOT/$f" ] && printf 'sha256 %s  %s\n' "$(sha256sum "$REPO_ROOT/$f" | awk '{print $1}')" "$f"
        done
    } >"$out"
    say "BUILDINFO : $out"
}

write_build_manifest() {
    [ "$DRY_RUN" = 1 ] && return 0
    python3 - "$REPO_ROOT" "$EPOCH" "$SUBCMD" <<'PY'
import hashlib
import json
import os
import subprocess
import sys

repo = sys.argv[1]
epoch = int(sys.argv[2])
subcmd = sys.argv[3] or "all"

def git_commit(path):
    try:
        out = subprocess.check_output(
            ["git", "-C", os.path.join(repo, path), "rev-parse", "HEAD"],
            stderr=subprocess.DEVNULL, text=True,
        )
        return out.strip()
    except (OSError, subprocess.SubprocessError):
        return None

def artifact(rel, key):
    path = os.path.join(repo, rel)
    if not os.path.isfile(path):
        return None
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(block)
    return key, {
        "path": rel,
        "sha256": h.hexdigest(),
        "size": os.path.getsize(path),
    }

items = {}
for rel, key in (
    ("out/Image-embedded", "image_embedded"),
    ("out/a71-headless.dtb", "dtb"),
    ("out/uboot/sdboot/boot-uboot-sdboot.img", "uboot_sdboot"),
    ("work/sdcard/A71ROOT.ext4", "rootfs_ext4"),
    ("work/sdcard/a71-sd.img", "sd_image"),
):
    got = artifact(rel, key)
    if got:
        items[got[0]] = got[1]

data = {
    "format": 1,
    "subcommand": subcmd,
    "epoch": epoch,
    "git_head": git_commit("."),
    "kernel_commit": git_commit("src/kernel"),
    "uboot_commit": git_commit("build/uboot-src"),
    "artifacts": items,
}
out = os.path.join(repo, "out", "a71-build.json")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2, sort_keys=True)
    fh.write("\n")
print("a71-build.json : %s" % out)
PY
    say "manifeste : $REPO_ROOT/out/a71-build.json"
}

# OpenSSL 4 a supprime l'API ENGINE ; le patch 0003 desactive son usage dans
# les outils hote U-Boot (jamais dans u-boot.bin). Controle explicite a l'etape 1.
check_openssl_version() {
    local line ver major
    line=$(openssl version 2>/dev/null || true)
    [ -n "$line" ] ||
        { say "OpenSSL : 'openssl version' a echoue (binaire ou bibliotheques absentes)"; return 1; }
    case "$line" in
        OpenSSL*) ;;
        *) say "OpenSSL : version non reconnue ($line)" ; return 0 ;;
    esac
    ver=$(printf '%s\n' "$line" | awk '{print $2}')
    major=${ver%%.*}
    case "$major" in
        '' | *[!0-9]*) say "OpenSSL : version illisible ($line)" ; return 0 ;;
    esac
    if [ "$major" -ge 4 ]; then
        [ -f "$REPO_ROOT/uboot/patches/0003-openssl4-host-tools-no-engine.patch" ] ||
            { say "OpenSSL $ver : API ENGINE supprimee, patch 0003 absent"; return 1; }
        say "OpenSSL $ver : API ENGINE supprimee ; outils hote U-Boot sans ENGINE (patch 0003), u-boot.bin inchange"
    else
        say "OpenSSL $ver : API ENGINE disponible (patch 0003 sans effet)"
    fi
    return 0
}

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
    check_openssl_version || die_code "$EXIT_STEP" "controle OpenSSL en echec"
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
        # toolchain/ est ignore par git : absent d'un clone vierge.
        mkdir -p "$(dirname "$TC_BASE")"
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
        --config "$KERNEL_CONFIG" \
        --toolchain-root "$(cd "$TC_BASE" && pwd -P)" \
        --output "$KERNEL_BUILD" \
        --jobs "$JOBS" "${extra[@]}"
}

step_base() {
    run "$REPO_ROOT/scripts/build-base.sh" "$REPO_ROOT/out/a71-base.tar.gz"
}

step_modules() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    local depmod summary count
    summary="$KERNEL_BUILD/build-summary.txt"
    count=$(sed -n 's/^module_count=//p' "$summary" 2>/dev/null | head -n 1)
    [ -n "$count" ] ||
        die_code "$EXIT_STEP" "module_count absent de $summary"
    export A71_EXPECTED_MODULES=$count
    say "module_count source (build-summary) : $count"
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
    if [ "$FORCE" = 1 ]; then
        extra+=(--force)
        rm -rf "$ROOTFS_FUNC.pre-d1"
    fi
    run "$REPO_ROOT/scripts/build-rootfs-functional.sh" \
        --manifest "$REPO_ROOT/manifest.yaml" \
        --rootfs-in "$ROOTFS_MODULES" \
        --apk-root "$REPO_ROOT/work/apk-bootstrap/root" \
        --output "$ROOTFS_FUNC" "${extra[@]}"
}

step_initramfs() {
    local extra=()
    if [ "$FORCE" = 1 ]; then
        extra+=(--force)
        rm -rf "$INITRAMFS_DIR.pre-f1"
    fi
    run "$REPO_ROOT/scripts/build-initramfs.sh" \
        --rootfs "$ROOTFS_FUNC" \
        --kernel-build "$KERNEL_BUILD" \
        --kernel-config "$KERNEL_BUILD/kbuild/.config" \
        --kernel-release 6.18.0-rc1-a71+ \
        --output "$INITRAMFS_DIR" \
        --source-date-epoch "$EPOCH" "${extra[@]}"
}

step_image() {
    # CONFIG_INITRAMFS_SOURCE exige la RACINE du rootfs initramfs, pas le
    # repertoire de publication de build-initramfs.sh. Ce dernier contient
    # build-a/, build-b/, initramfs-*.img et les rapports : l'utiliser comme
    # source produit un initramfs sans /init (regression 2026-12-18).
    local initrd_root="$INITRAMFS_DIR/build-a"
    if [ "$DRY_RUN" != 1 ]; then
        [ -d "$initrd_root" ] ||
            die_code "$EXIT_STEP" "initramfs staging absent : $initrd_root (etape initramfs)"
        if [ ! -f "$initrd_root/init" ] || [ ! -f "$initrd_root/bin/busybox" ]; then
            die_code "$EXIT_STEP" "initramfs staging incomplet : $initrd_root"
        fi
    fi
    run_env "A71_MODULES=0 A71_INITRAMFS_DIR=$initrd_root" \
        "$REPO_ROOT/scripts/build-kernel.sh"
    if [ "$DRY_RUN" != 1 ]; then
        cp -f "$REPO_ROOT/out/Image" "$REPO_ROOT/out/Image-embedded" ||
            die_code "$EXIT_STEP" "copie out/Image -> out/Image-embedded impossible"
        # Controle a posteriori du binaire livre : l'initramfs integre doit
        # contenir /init et BusyBox, jamais les repertoires de build.
        run python3 "$REPO_ROOT/scripts/check-embedded-initramfs.py" \
            --image "$REPO_ROOT/out/Image-embedded" \
            --staging "$initrd_root"
    fi
}

step_dtb() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run python3 "$REPO_ROOT/scripts/internal/make-headless-dtb.py" \
        "$REPO_ROOT/out/dtb" "$REPO_ROOT/out/a71-headless.dtb" "${extra[@]}"
}

step_uboot() {
    run_env "A71_UBOOT_VARIANT=$UBOOT_VARIANT CROSS_COMPILE=$CROSS_COMPILE" \
        "$REPO_ROOT/scripts/build-uboot.sh"
}

step_heimdall() {
    local extra=()
    [ "$FORCE" = 1 ] && extra+=(--force)
    run "$REPO_ROOT/scripts/build-heimdall.sh" "${extra[@]}"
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
        uboot) printf '%s\n' "$REPO_ROOT/out/uboot/sdboot/boot-uboot-sdboot.img" ;;
        heimdall) printf '%s\n' "$REPO_ROOT/build/tools/heimdall/bin/heimdall" ;;
        finalize) printf '%s\n' "$ROOTFS_FUNC/boot/Image-embedded" ;;
        ext4) printf '%s\n' "$REPO_ROOT/work/sdcard/A71ROOT.ext4" ;;
        sd) printf '%s\n' "$REPO_ROOT/work/sdcard/a71-sd.img" ;;
        *) printf '\n' ;;
    esac
}

for step in "${RUN_STEPS[@]}"; do
    i=$(step_index "$step")
    out=$(step_output "$step")
    if [ "$SKIP_EXISTING" = 1 ] && [ "$FORCE" != 1 ] && [ -n "$out" ] && exists "$out"; then
        if marker_matches "$step"; then
            say "[$((i + 1))/${#STEPS[@]}] $step : deja present, entrees inchangees ($out)"
            continue
        fi
        # Entrees modifiees : forcer cette etape et les suivantes, sinon un
        # script peut reutiliser sa sortie existante sans la reconstruire.
        FORCE=1
        say "[$((i + 1))/${#STEPS[@]}] $step : entrees modifiees, reconstruction forcee"
    fi
    say "[$((i + 1))/${#STEPS[@]}] $step"
    # Sous-shell autonome avec set -e : un appel dans une condition (if, ||)
    # desactive errexit dans toute la fonction et masque un echec
    # intermediaire (ex. step_image). On capture le code explicitement.
    set +e
    ( set -e; "step_$step" )
    step_rc=$?
    set -e
    if [ "$step_rc" -ne 0 ]; then
        die_code "$EXIT_STEP" "etape en echec : $step"
    fi
    write_marker "$step"
    case "$step" in
        modules) check_modules_vermagic "$ROOTFS_MODULES" ;;
        rootfs | finalize) check_modules_vermagic "$ROOTFS_FUNC" ;;
    esac
done

write_buildinfo
write_build_manifest
say "build termine"
say "image SD : $REPO_ROOT/work/sdcard/a71-sd.img"
say "U-Boot   : $REPO_ROOT/out/uboot/sdboot/boot-uboot-sdboot.img"
say "installation : sudo $REPO_ROOT/install.sh sd /dev/sdX"
exit "$EXIT_OK"
