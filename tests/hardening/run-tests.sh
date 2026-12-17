#!/usr/bin/env bash
# shellcheck shell=bash
#
# run-tests.sh - tests hermetiques des garde-fous d'ecriture (2026-12).
#
# Aucun peripherique bloc n'est ouvert : lsblk/findmnt sont bouchonnes et la
# cible est un fichier temporaire (A71_DG_TEST_MODE=1). Les commandes
# destructives (mkfs, wipefs, mount, dd, sfdisk) sont des bouchons qui
# n'ecrivent rien et journalisent leurs arguments.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TMP=$(mktemp -d) || { echo "temporaire impossible" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT INT TERM

BIN="$TMP/bin"
mkdir -p "$BIN"
PASS=0
FAIL=0

check() {
    local desc=$1 expected=$2 actual=$3
    if [ "$expected" = "$actual" ]; then
        PASS=$((PASS + 1)); printf '  ok    %s\n' "$desc"
    else
        FAIL=$((FAIL + 1)); printf '  ECHEC %s (attendu [%s], obtenu [%s])\n' "$desc" "$expected" "$actual"
    fi
}

# --- bouchons -------------------------------------------------------------
# Tous les champs sont renvoyes pour toute requete -P : a71_dg_field filtre.
cat >"$BIN/lsblk" <<'EOF'
#!/bin/sh
[ "${STUB_LSBLK_FAIL:-0}" = 1 ] && exit 1
case " $* " in
  *" -P "*)
    printf 'NAME="%s" RM="%s" RO="%s" TYPE="disk" SIZE="31000000000" MODEL="TestCard" TRAN="usb"\n' \
      "${STUB_NAME:-sdz}" "${STUB_RM:-1}" "${STUB_RO:-0}" ;;
  *" PKNAME "*)
    printf '%s\n' "${STUB_NAME:-sdz}" ;;
  *" -o NAME "*)
    printf '%s\n%s1\n' "${STUB_NAME:-sdz}" "${STUB_NAME:-sdz}" ;;
  *" -o TARGET "*)
    printf '%s\n' "${STUB_ROOT_SRC:-}" ;;
  *" -o SIZE "*)
    printf '31000000000\n' ;;
  *" -o NAME,RM,TRAN,SIZE,MODEL,TYPE "*)
    printf '%s 1 usb 30G TestCard disk\n' "${STUB_NAME:-sdz}" ;;
  *) printf '%s %s %s %s %s %s\n' "${STUB_NAME:-sdz}" 1 usb 30G TestCard disk ;;
esac
EOF
cat >"$BIN/findmnt" <<'EOF'
#!/bin/sh
case " $* " in
  *" -o SOURCE "*) [ -n "${STUB_ROOT_SRC:-}" ] && printf '%s\n' "$STUB_ROOT_SRC" && exit 0; exit 1 ;;
  *" -o TARGET "*) [ -n "${STUB_CHILD_MOUNT:-}" ] && printf '%s\n' "$STUB_CHILD_MOUNT" && exit 0; exit 1 ;;
esac
exit 1
EOF
cat >"$BIN/sfdisk" <<'EOF'
#!/bin/sh
printf 'sfdisk %s\n' "$*" >>"${A71_STUB_LOG:-/dev/null}"
case " $* " in
  *" -d "*) printf 'label: dos\n%s1 : start=2048, size=2097152, type=83\n' "${STUB_DEV:-${STUB_NAME:-sdz}}"; exit 0 ;;
esac
exit 0
EOF
cat >"$BIN/blockdev" <<'EOF'
#!/bin/sh
case " $* " in
  *--getsz*) printf '%s\n' "${STUB_SECTORS:-6291456}" ;;
  *--rereadpt*) : ;;
esac
exit 0
EOF
for name in mkfs.ext4 wipefs mount umount dd resize2fs e2fsck partprobe; do
    cat >"$BIN/$name" <<EOF
#!/bin/sh
printf '%s %s\n' "$name" "\$*" >>"\${A71_STUB_LOG:-/dev/null}"
exit 0
EOF
done
cat >"$BIN/debugfs" <<'EOF'
#!/bin/sh
printf 'debugfs %s\n' "$*" >>"${A71_STUB_LOG:-/dev/null}"
[ "${STUB_DEBUGFS_BAD:-0}" = 1 ] && exit 0
case " $* " in
  *show_super_stats*) printf 'Filesystem volume name:   A71ROOT\n' ;;
  *) printf 'Inode: 1   Type: regular\n' ;;
esac
exit 0
EOF
cat >"$BIN/lsusb" <<'EOF'
#!/bin/sh
printf '%s\n' "${STUB_LSUSB:-Bus 001 Device 002: ID 04e8:685d Samsung Download}"
EOF
cat >"$BIN/heimdall" <<'EOF'
#!/bin/sh
printf 'heimdall %s\n' "$*" >>"${A71_STUB_LOG:-/dev/null}"
exit 0
EOF
chmod 755 "$BIN"/*

FAKE="$TMP/sdz"
truncate -s 1M "$FAKE"
FAKE_IMG="$TMP/a71-sd.img"
truncate -s 1M "$FAKE_IMG"
sha256sum "$FAKE_IMG" | awk '{print $1}' >"$FAKE_IMG.sha256"

GOOD_TAR="$TMP/good.tar.gz"
mkdir -p "$TMP/good/etc"
printf 'root:x:0:0:root:/root:/bin/sh\n' >"$TMP/good/etc/passwd"
printf 'root:*:0:0:::::\n' >"$TMP/good/etc/shadow"
printf 'root:x:0:\n' >"$TMP/good/etc/group"
tar -czf "$GOOD_TAR" -C "$TMP/good" .

LOG="$TMP/stub.log"
run_install() {
    : >"$LOG"
    env PATH="$BIN:/usr/bin:/bin" \
        A71_DG_TEST_MODE=1 A71_INSTALL_NO_HOST_PATH=1 \
        A71_STUB_LOG="$LOG" STUB_DEV="$FAKE" \
        "$ROOT/install.sh" sd "$FAKE" --image "$FAKE_IMG" "$@" \
        >"$TMP/out" 2>"$TMP/err"
    local rc=$?
    [ "${A71_DEBUG:-0}" = 1 ] && cat "$TMP/err" >&2
    echo "$rc"
}
run_make() {
    : >"$LOG"
    env PATH="$BIN:/usr/bin:/bin" A71_DG_TEST_MODE=1 A71_STUB_LOG="$LOG" \
        "$ROOT/scripts/make-sd-ext4.sh" "$@" >"$TMP/out" 2>"$TMP/err"
    echo $?
}

printf '\nGarde-fous disque (install.sh sd)\n'
check "aide install.sh" 0 "$("$ROOT/install.sh" --help >/dev/null 2>&1; echo $?)"
check "aide install.sh sd" 0 "$("$ROOT/install.sh" sd --help >/dev/null 2>&1; echo $?)"
check "option --dry-run documentee" 0 "$(grep -q -- '--dry-run' "$ROOT/scripts/internal/install-disk.sh" && echo 0 || echo 1)"

check "dry-run carte valide" 0 "$(run_install --dry-run)"
check "dry-run: aucune commande destructive" 0 "$(grep -cE '^(mkfs.ext4|wipefs|mount|umount|dd) |^sfdisk .*--force' "$LOG" || true)"
check "dry-run: message explicite" 0 "$([ "$(grep -c 'dry-run' "$TMP/err" || true)" -ge 1 ] && echo 0 || echo 1)"
check "verify-only sans ecriture" 0 "$(run_install --verify-only)"
check "verify-only: aucune commande destructive" 0 "$(grep -cE '^(mkfs.ext4|wipefs|mount|umount|dd) |^sfdisk .*--force' "$LOG" || true)"

check "carte non amovible refusee" 1 "$(STUB_RM=0 run_install --dry-run)"
check "carte RO refusee" 1 "$(STUB_RO=1 run_install --dry-run)"
check "partition montee refusee" 1 "$(STUB_CHILD_MOUNT=/mnt run_install --dry-run)"
check "disque systeme refuse" 1 "$(STUB_ROOT_SRC="$FAKE"1 run_install --dry-run)"
check "image absente refusee" 4 "$(env PATH="$BIN:/usr/bin:/bin" A71_DG_TEST_MODE=1 A71_INSTALL_NO_HOST_PATH=1 \
    "$ROOT/install.sh" sd "$FAKE" --image "$TMP/absente.img" --dry-run >/dev/null 2>&1; echo $?)"
check "hash d'image faux refuse" 4 "$(printf '%064d\n' 0 >"$FAKE_IMG.sha256.bad"; mv "$FAKE_IMG.sha256" "$FAKE_IMG.sha256.good"; mv "$FAKE_IMG.sha256.bad" "$FAKE_IMG.sha256"; \
    run_install --dry-run; mv "$FAKE_IMG.sha256.good" "$FAKE_IMG.sha256")"
check "image sans /boot/Image-embedded refusee" 4 "$(STUB_DEBUGFS_BAD=1 run_install --dry-run)"
check "mot de passe root obligatoire" 6 "$(run_install --yes)"
check "fichier mot de passe absent refuse" 6 "$(run_install --dry-run --root-password-file "$TMP/absent.pass")"
check "cle SSH par defaut hors /root" 0 "$(grep -q 'getent passwd' "$ROOT/scripts/internal/install-disk.sh" && grep -q 'SUDO_USER' "$ROOT/scripts/internal/install-disk.sh" && echo 0 || echo 1)"
check "nom d'hote invalide refuse" 2 "$(run_install --dry-run --hostname 'a71 bad')"
check "fuseau invalide refuse" 2 "$(run_install --dry-run --timezone '../etc/passwd')"
check "argument inconnu refuse" 2 "$("$ROOT/install.sh" sd "$FAKE" --inexistant >/dev/null 2>&1; echo $?)"

check "make-sd-ext4 dry-run" 0 "$(run_make --dry-run "$FAKE" "$GOOD_TAR")"
check "make-sd-ext4: aucune ecriture" 0 "$(grep -cE '^(mkfs.ext4|wipefs|mount|umount|dd) |^sfdisk .*--force' "$LOG" || true)"

printf '\nDetection de blobs\n'
check "depot sans blob" 0 "$("$ROOT/scripts/check-no-blobs.sh" >/dev/null 2>&1; echo $?)"
mkdir -p "$TMP/blobs"
printf 'firmware' >"$TMP/blobs/a615_zap.mbn"
printf 'firmware' >"$TMP/blobs/image.mdt"
check "blob .mbn refuse" 1 "$("$ROOT/scripts/check-no-blobs.sh" --path "$TMP/blobs" >/dev/null 2>&1; echo $?)"
rm -f "$TMP/blobs/a615_zap.mbn"
check "blob .mdt refuse" 1 "$("$ROOT/scripts/check-no-blobs.sh" --path "$TMP/blobs" >/dev/null 2>&1; echo $?)"

printf '\nCoherence image SD / U-Boot\n'
if command -v mke2fs >/dev/null 2>&1 && command -v debugfs >/dev/null 2>&1; then
    SD_IMG="$TMP/sd.img"
    truncate -s 16M "$SD_IMG"
    python3 - "$SD_IMG" <<'PY'
import struct, sys
with open(sys.argv[1], "r+b") as fh:
    entry = bytearray(16)
    entry[4] = 0x83
    struct.pack_into("<II", entry, 8, 2048, 8192)
    fh.seek(446); fh.write(entry)
    fh.seek(510); fh.write(b"\x55\xaa")
PY
    mke2fs -q -F -L A71ROOT -E offset=1048576 "$SD_IMG" 8M
    printf 'kernel' >"$TMP/k"; printf 'dtb' >"$TMP/d"; printf '3.22.8\n' >"$TMP/rel"
    debugfs -w -R 'mkdir /boot' "$SD_IMG?offset=1048576" >/dev/null 2>&1
    debugfs -w -R 'mkdir /etc' "$SD_IMG?offset=1048576" >/dev/null 2>&1
    debugfs -w -R "write $TMP/k /boot/Image-embedded" "$SD_IMG?offset=1048576" >/dev/null 2>&1
    debugfs -w -R "write $TMP/d /boot/a71-headless.dtb" "$SD_IMG?offset=1048576" >/dev/null 2>&1
    debugfs -w -R "write $TMP/rel /etc/alpine-release" "$SD_IMG?offset=1048576" >/dev/null 2>&1
    check "image SD coherente avec mmc 2:1" 0 "$(python3 "$ROOT/scripts/check-sd-image.py" --image "$SD_IMG" >/dev/null 2>&1; echo $?)"
    printf '%s\n' "sdboot=ext4load mmc 2:2 \${kernel_addr_r} /boot/Image-embedded" >"$TMP/bad.env"
    check "partition U-Boot incoherente refusee" 1 "$(python3 "$ROOT/scripts/check-sd-image.py" --image "$SD_IMG" --env "$TMP/bad.env" >/dev/null 2>&1; echo $?)"
else
    printf '  (ignore) mke2fs/debugfs absents\n'
fi

printf '\n---------------------------------------------\n'
printf 'Resultat garde-fous : %d reussite(s), %d echec(s)\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
