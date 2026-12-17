#!/usr/bin/env bash
# shellcheck shell=bash
#
# finalize-rootfs-boot.sh - ajoute le noyau/DTB dans /boot du rootfs,
#                           regenere modules.dep et met a jour les manifestes.
#
#   ./scripts/finalize-rootfs-boot.sh \
#       --rootfs work/rootfs/rootfs-functional \
#       --image out/Image-embedded \
#       --dtb out/a71-headless.dtb
#
# Aucun montage, chroot, sudo. Le rootfs est modifie sur place (copie de
# travail) ; les rapports prives restent exclus de l'image ext4.
#
# Codes : 0 ok, 2 usage, 3 entree, 4 depmod, 5 manifeste.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
PROG=$(basename "$0")

EXIT_OK=0
EXIT_USAGE=2
EXIT_INPUT=3
EXIT_DEPMOD=4
EXIT_MANIFEST=5

say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
usage_error() { say "$1"; printf 'Utilise --help.\n' >&2; exit "$EXIT_USAGE"; }
die_code() { local c=$1; shift; say "$*"; exit "$c"; }

usage() {
    cat <<EOF
$PROG - finalisation /boot + modules.dep du rootfs

Usage
  $PROG --rootfs DIR --image FILE --dtb FILE [--depmod PATH]

Options
  --rootfs DIR   rootfs fonctionnel (modifie)
  --image FILE   Image noyau avec initramfs integre
  --dtb FILE     DTB headless
  --depmod PATH  depmod hote (defaut : PATH puis build/tools/host/localbin)
  -h, --help
EOF
}

ROOTFS=""
IMAGE=""
DTB=""
DEPMOD=""
SEEN=" "
mark_opt() { case "$SEEN" in *" $1 "*) usage_error "option repetee : --$1" ;; esac; SEEN="$SEEN$1 "; }

while [ $# -gt 0 ]; do
    case "$1" in
        -h | --help) usage; exit "$EXIT_OK" ;;
        --rootfs) mark_opt rootfs; [ $# -ge 2 ] || usage_error "--rootfs attend un repertoire"; ROOTFS=$2; shift ;;
        --image) mark_opt image; [ $# -ge 2 ] || usage_error "--image attend un fichier"; IMAGE=$2; shift ;;
        --dtb) mark_opt dtb; [ $# -ge 2 ] || usage_error "--dtb attend un fichier"; DTB=$2; shift ;;
        --depmod) mark_opt depmod; [ $# -ge 2 ] || usage_error "--depmod attend un chemin"; DEPMOD=$2; shift ;;
        *) usage_error "option inconnue : $1" ;;
    esac
    shift
done

[ -n "$ROOTFS" ] || usage_error "--rootfs est obligatoire"
[ -n "$IMAGE" ] || usage_error "--image est obligatoire"
[ -n "$DTB" ] || usage_error "--dtb est obligatoire"
[ -d "$ROOTFS" ] || die_code "$EXIT_INPUT" "rootfs absent : $ROOTFS"
[ -f "$IMAGE" ] || die_code "$EXIT_INPUT" "Image absente : $IMAGE"
[ -f "$DTB" ] || die_code "$EXIT_INPUT" "DTB absent : $DTB"
[ -f "$ROOTFS/etc/alpine-release" ] || die_code "$EXIT_INPUT" "rootfs inattendu (alpine-release absent)"

ROOTFS=$(cd "$ROOTFS" && pwd -P)
IMAGE=$(realpath -e -- "$IMAGE") || die_code "$EXIT_INPUT" "Image inaccessible"
DTB=$(realpath -e -- "$DTB") || die_code "$EXIT_INPUT" "DTB inaccessible"

MODROOT="$ROOTFS/lib/modules"
[ -d "$MODROOT" ] || die_code "$EXIT_INPUT" "lib/modules absent"
RELEASE=$(find "$MODROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')
[ -n "$RELEASE" ] || die_code "$EXIT_INPUT" "release de modules absente"
[ "$(printf '%s\n' "$RELEASE" | wc -l)" -eq 1 ] ||
    die_code "$EXIT_INPUT" "plusieurs releases de modules : $(printf '%s ' "$RELEASE")"

if [ -z "$DEPMOD" ]; then
    DEPMOD=$(command -v depmod 2>/dev/null || true)
fi
[ -n "$DEPMOD" ] || DEPMOD="$REPO_ROOT/build/tools/host/localbin/depmod"
[ -x "$DEPMOD" ] || die_code "$EXIT_DEPMOD" "depmod introuvable (installe kmod)"
export LD_LIBRARY_PATH="$REPO_ROOT/build/tools/host/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"

mkdir -p "$ROOTFS/boot"
install -m 0644 "$IMAGE" "$ROOTFS/boot/Image-embedded"
install -m 0644 "$DTB" "$ROOTFS/boot/a71-headless.dtb"
chmod 0755 "$ROOTFS/boot"

"$DEPMOD" -b "$ROOTFS" "$RELEASE" || die_code "$EXIT_DEPMOD" "depmod a echoue"
[ -s "$MODROOT/$RELEASE/modules.dep" ] || die_code "$EXIT_DEPMOD" "modules.dep vide"

python3 - "$ROOTFS" "$RELEASE" <<'PY' || die_code "$EXIT_MANIFEST" "mise a jour des manifestes impossible"
import hashlib
import sys
from pathlib import Path

root = Path(sys.argv[1])
release = sys.argv[2]
reports = root / "reports"
own = reports / "ownership-manifest.txt"
tree = reports / "tree-manifest.sha256"

target_modes = {
    "/boot": "0:0:0755:d:/boot",
    "/boot/Image-embedded": "0:0:0644:f:/boot/Image-embedded",
    "/boot/a71-headless.dtb": "0:0:0644:f:/boot/a71-headless.dtb",
}
mod_dir = root / "lib/modules" / release
for p in sorted(mod_dir.glob("modules.*")):
    if p.is_file():
        rel = "/" + str(p.relative_to(root))
        target_modes[rel] = "0:0:0644:f:" + rel

# ownership manifest: replace in place, append new entries.
lines = own.read_text().splitlines() if own.exists() else []
out = []
seen = set()
for line in lines:
    parts = line.split(":", 4)
    if len(parts) == 5:
        path = parts[4]
        if path in target_modes:
            out.append(target_modes[path])
            seen.add(path)
            continue
    out.append(line)
for path in sorted(target_modes):
    if path not in seen:
        out.append(target_modes[path])
own.write_text("\n".join(out).rstrip("\n") + "\n")
own.chmod(0o600)

# tree manifest: refresh hashes for /boot and modules.* only.
paths = set(target_modes)
tree_lines = []
if tree.exists():
    for line in tree.read_text().splitlines():
        parts = line.split("  ", 1)
        if len(parts) == 2 and "/" + parts[1].lstrip("./") in paths:
            continue
        tree_lines.append(line)
for path in sorted(paths):
    f = root / path.lstrip("/")
    if not f.is_file():
        continue
    h = hashlib.sha256(f.read_bytes()).hexdigest()
    tree_lines.append(f"{h}  {path.lstrip('/')}")
tree.write_text("\n".join(sorted(tree_lines)) + "\n")
tree.chmod(0o600)

print(f"finalize: {len(target_modes)} entrees /boot+modules, release {release}")
PY

say "rootfs finalise : $ROOTFS (release $RELEASE)"
say "/boot/Image-embedded + /boot/a71-headless.dtb installes"
exit "$EXIT_OK"
