#!/usr/bin/env bash
# make-sd-ext4.sh - prepare an SD card as a *direct* ext4 root filesystem
# for the Galaxy A71.
#
# Run on the PC with root:
#
#   sudo ./scripts/make-sd-ext4.sh /dev/sdX rootfs.tar.gz
#   sudo ./scripts/make-sd-ext4.sh --dry-run /dev/sdX rootfs.tar.gz
#
# The whole card becomes one ext4 filesystem: the selector in the initramfs
# detects it and boots straight from it (no loop device, full capacity).
#
# La cible doit être un disque amovible (RM=1), non monté, et différente du
# disque système. Le script refuse tout le reste.
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib/disk-guard.sh
. "$ROOT/scripts/lib/disk-guard.sh"

DEV=
TAR=
DRY=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1; A71_DRY_RUN=1 ;;
        -h | --help)
            sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        -*) a71_dg_die "option inconnue : $1" ;;
        *)
            if [ -z "$DEV" ]; then
                DEV=$1
            elif [ -z "$TAR" ]; then
                TAR=$1
            else
                a71_dg_die "argument inattendu : $1"
            fi
            ;;
    esac
    shift
done

[ -n "$DEV" ] || a71_dg_die "usage: make-sd-ext4.sh [--dry-run] <device> <rootfs.tar.gz>"
[ -n "$TAR" ] || a71_dg_die "usage: make-sd-ext4.sh [--dry-run] <device> <rootfs.tar.gz>"
[ -f "$TAR" ] || a71_dg_die "archive absente : $TAR"

a71_dg_require_tools lsblk findmnt tar mktemp
a71_dg_guard_disk "$DEV"
a71_dg_summary "$DEV"

if ! tar -tzf "$TAR" 2>/dev/null | grep -qE '^\.?/?etc/passwd$'; then
    a71_dg_die "archive inattendue (etc/passwd absent) : $TAR"
fi
if tar -tzf "$TAR" 2>/dev/null | grep -qE '(^/|(^|/)\.\./)'; then
    a71_dg_die "archive refusée : chemin absolu ou '..' dans $TAR"
fi

if [ "$DRY" = 1 ]; then
    a71_dg_info "[dry-run] cible validée : $DEV (aucune écriture)"
    a71_dg_echo "wipefs -a $DEV"
    a71_dg_echo "mkfs.ext4 -q -F -L a71root $DEV"
    a71_dg_echo "mount $DEV <point-de-montage-temporaire>"
    a71_dg_echo "tar -xzf $TAR -C <point-de-montage-temporaire>"
    exit 0
fi

[ "$(id -u)" = 0 ] || a71_dg_die "root requis (relance avec sudo)"
a71_dg_require_tools wipefs mkfs.ext4 mount umount
a71_dg_warn "TOUT sera effacé sur $DEV (ext4, label a71root)."
a71_dg_confirm "$DEV"

MNT=$(mktemp -d)
cleanup() {
    local rc=$?
    trap - EXIT
    if mountpoint -q "$MNT" 2>/dev/null; then
        umount "$MNT" 2>/dev/null || true
    fi
    rmdir "$MNT" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo ">> suppression des signatures"
wipefs -a "$DEV"
echo ">> formatage ext4"
mkfs.ext4 -q -F -L a71root "$DEV"

echo ">> montage et extraction du rootfs"
mount "$DEV" "$MNT"
tar -xzf "$TAR" -C "$MNT"
sync
umount "$MNT"
rmdir "$MNT"
MNT=""
echo ">> done: $DEV is ready (ext4, label a71root)"
