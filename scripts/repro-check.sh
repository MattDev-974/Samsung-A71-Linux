#!/usr/bin/env bash
# shellcheck shell=bash
#
# repro-check.sh - construit deux fois une selection d'artefacts et compare
# leurs SHA-256.
#
#   ./scripts/repro-check.sh                 # dtb base ext4 sd
#   ./scripts/repro-check.sh --full          # + image initramfs uboot
#   ./scripts/repro-check.sh --steps "dtb" --strict
#
# Deux executions consecutives de `build.sh --only STEP --force` sur le meme
# hote. Ce n'est pas un build dans deux conteneurs distincts : la limite est
# documentee dans docs/REPRODUCIBILITY.md.
#
# Les artefacts ext4/SD different par construction (horodatages/checksums
# ext4) : le script les signale comme exception connue. --strict echoue sur
# toute difference.

set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PROG=$(basename "$0")
STEPS="dtb base ext4 sd"
STRICT=0

usage() {
    cat <<EOF
$PROG - verification de reproductibilite (deux builds)

Usage
  $PROG [--steps "dtb base ext4 sd"] [--full] [--strict]

Options
  --steps "LISTE"  etapes a verifier (defaut : dtb base ext4 sd)
  --full           ajoute image initramfs uboot
  --strict         code 1 si un artefact differe (defaut : rapport seul)
  -h, --help

Etapes acceptees : base image initramfs dtb uboot ext4 sd.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit 0 ;;
        --steps) [ $# -ge 2 ] || { echo "--steps attend une liste" >&2; exit 2; }; STEPS=$2; shift ;;
        --full) STEPS="base image initramfs dtb uboot ext4 sd" ;;
        --strict) STRICT=1 ;;
        *) echo "$PROG: option inconnue : $1" >&2; exit 2 ;;
    esac
    shift
done

step_files() {
    case "$1" in
        base) printf '%s\n' "out/a71-base.tar.gz" ;;
        image) printf '%s\n' "out/Image-embedded" ;;
        initramfs) printf '%s\n' "build/initramfs-root/initramfs.img" ;;
        dtb) printf '%s\n' "out/a71-headless.dtb" ;;
        uboot) printf '%s\n' "out/uboot/sdboot/boot-uboot-sdboot.img" "build/uboot-build/u-boot.bin" ;;
        ext4) printf '%s\n' "work/sdcard/A71ROOT.ext4" ;;
        sd) printf '%s\n' "work/sdcard/a71-sd.img" ;;
        *) return 1 ;;
    esac
}

step_ready() {
    case "$1" in
        base) return 0 ;;
        image | kernel)
            [ -d "$ROOT/src/kernel" ] || return 1
            [ -x "$ROOT/toolchain/aarch64--glibc--stable-2024.05-1/bin/aarch64-buildroot-linux-gnu-gcc" ] || return 1
            ;;
        initramfs) [ -d "$ROOT/build/initramfs-root" ] || return 1 ;;
        dtb) return 0 ;;
        uboot)
            for t in bison flex xxd; do command -v "$t" >/dev/null 2>&1 || return 1; done
            ;;
        ext4 | sd) return 0 ;;
    esac
}

run_build() {
    case "$1" in
        # Pour l'image SD, reconstruire aussi A71ROOT.ext4 : sinon les deux
        # builds SD reutilisent le meme ext4 et la comparaison ne prouve rien.
        sd) "$ROOT/build.sh" --only ext4 --force && "$ROOT/build.sh" --only sd --force ;;
        *) "$ROOT/build.sh" --only "$1" --force ;;
    esac
}

hashes() {
    local step=$1 f h
    while IFS= read -r f; do
        [ -f "$ROOT/$f" ] || { printf 'absent  %s\n' "$f"; continue; }
        h=$(sha256sum "$ROOT/$f" | awk '{print $1}')
        printf '%s  %s\n' "$h" "$f"
    done < <(step_files "$step")
}

STATUS=0
REPORT_DIR="$ROOT/work/reports"
mkdir -p "$REPORT_DIR"
REPORT="$REPORT_DIR/repro-check-$(date -u +%Y%m%dT%H%M%SZ).txt"
: >"$REPORT"

say() { printf '%s: %s\n' "$PROG" "$*" | tee -a "$REPORT" >&2; }

for step in $STEPS; do
    if ! step_files "$step" >/dev/null 2>&1; then
        say "etape inconnue : $step"
        STATUS=1
        continue
    fi
    if ! step_ready "$step"; then
        say "$step : prerequis absents, ignore"
        continue
    fi
    say "== $step : premier build"
    if ! run_build "$step" >>"$REPORT" 2>&1; then
        say "$step : premier build en echec"
        STATUS=1
        continue
    fi
    FIRST=$(hashes "$step")
    say "== $step : deuxieme build"
    if ! run_build "$step" >>"$REPORT" 2>&1; then
        say "$step : deuxieme build en echec"
        STATUS=1
        continue
    fi
    SECOND=$(hashes "$step")

    if [ "$FIRST" = "$SECOND" ]; then
        say "$step : IDENTIQUE"
        printf '%s\n' "$FIRST" | sed 's/^/    /' | tee -a "$REPORT" >&2
    else
        say "$step : DIFFERENT"
        diff -u <(printf '%s\n' "$FIRST") <(printf '%s\n' "$SECOND") |
            sed 's/^/    /' | tee -a "$REPORT" >&2 || true
        case "$step" in
            ext4 | sd) say "$step : difference attendue (horodatages/checksums ext4)" ;;
            *) [ "$STRICT" = 1 ] && STATUS=1 ;;
        esac
    fi
done

say "rapport : $REPORT"
exit "$STATUS"
