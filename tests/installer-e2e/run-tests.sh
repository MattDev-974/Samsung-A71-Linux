#!/usr/bin/env bash
# shellcheck shell=bash
#
# run-tests.sh - tests e2e de install.sh sur un peripherique loop.
#
# Aucun disque reel, aucun flash reel. Cree une mini-image SD (32 Mio,
# partition 1 ext4 A71ROOT) et une cible loop de 128 Mio, puis execute
# install.sh sd pour de vrai (dd, sfdisk, e2fsck, resize2fs, mount).
#
# Prerequis : root ou sudo sans mot de passe, losetup avec --partscan,
# mke2fs, debugfs, sfdisk, util-linux. Sans ces prerequis, le script
# s'arrete avec un message et le code 0 (tests ignores).
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TMP=$(mktemp -d) || { echo "temporaire impossible" >&2; exit 1; }
PASS=0
FAIL=0
SKIP=0
MNT=""
LOOPS=()
TRACE=""

ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$*"; }
ko() { FAIL=$((FAIL + 1)); printf '  ECHEC %s\n' "$*"; }
skip() { SKIP=$((SKIP + 1)); printf '  skip  %s\n' "$*"; }
check() {
    local desc=$1 expected=$2 actual=$3
    if [ "$expected" = "$actual" ]; then ok "$desc"; else ko "$desc (attendu [$expected], obtenu [$actual])"; fi
}

cleanup() {
    set +e
    if [ -n "$MNT" ] && mountpoint -q "$MNT" 2>/dev/null; then
        "${SUDO[@]}" umount "$MNT" 2>/dev/null
    fi
    for loop in "${LOOPS[@]}"; do
        "${SUDO[@]}" losetup -d "$loop" 2>/dev/null
    done
    rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

SUDO=()
if [ "$(id -u)" != 0 ]; then
    if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        SUDO=(sudo -n)
    else
        printf 'installer-e2e : root ou sudo sans mot de passe requis ; tests ignores\n'
        exit 0
    fi
fi
run_root() { "${SUDO[@]}" "$@"; }
run_root_env() { "${SUDO[@]}" env "$@"; }

for tool in losetup mke2fs debugfs sfdisk blockdev sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || { printf 'installer-e2e : %s absent ; tests ignores\n' "$tool"; exit 0; }
done
if ! run_root losetup -f >/dev/null 2>&1; then
    printf 'installer-e2e : aucun peripherique loop disponible ; tests ignores\n'
    exit 0
fi

attach() {
    local img=$1 loop
    loop=$(run_root losetup --find --show --partscan "$img") || return 1
    LOOPS+=("$loop")
    printf '%s\n' "$loop"
}

# --- mini-image source ----------------------------------------------------
SRC="$TMP/src.img"
SRC_DIR="$TMP/root"
mkdir -p "$SRC_DIR"/{etc/ssh,etc/runlevels/default,etc/init.d,boot,usr/share/zoneinfo,root/.ssh}
printf '3.22.8\n' >"$SRC_DIR/etc/alpine-release"
printf 'root:*:0:0:::::\n' >"$SRC_DIR/etc/shadow"
printf '127.0.0.1 localhost\n' >"$SRC_DIR/etc/hosts"
printf 'PasswordAuthentication no\n' >"$SRC_DIR/etc/ssh/sshd_config"
printf '#!/bin/sh\n' >"$SRC_DIR/etc/init.d/sshd"
printf 'UTC\n' >"$SRC_DIR/usr/share/zoneinfo/UTC"
printf 'kernel' >"$SRC_DIR/boot/Image-embedded"
printf 'dtb' >"$SRC_DIR/boot/a71-headless.dtb"
printf 'root:x:0:0:root:/root:/bin/sh\n' >"$SRC_DIR/etc/passwd"
printf 'root:x:0:\n' >"$SRC_DIR/etc/group"
truncate -s 32M "$SRC"
python3 - "$SRC" <<'PY'
import struct, sys
with open(sys.argv[1], "r+b") as fh:
    entry = bytearray(16)
    entry[4] = 0x83
    struct.pack_into("<II", entry, 8, 2048, 16384)
    fh.seek(446); fh.write(entry)
    fh.seek(510); fh.write(b"\x55\xaa")
PY
mke2fs -q -F -L A71ROOT -E offset=1048576 -d "$SRC_DIR" "$SRC" 8M ||
    { echo "mke2fs a echoue" >&2; exit 1; }
sha256sum "$SRC" | awk '{print $1}' >"$SRC.sha256"

PASSFILE="$TMP/pass"
printf 'correct horse battery staple\n' >"$PASSFILE"
chmod 600 "$PASSFILE"

KEY="$TMP/key"
if command -v ssh-keygen >/dev/null 2>&1; then
    ssh-keygen -q -t ed25519 -N '' -f "$KEY" >/dev/null
    PUBKEY="$KEY.pub"
else
    PUBKEY="$TMP/key.pub"
    printf '%s\n' 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE2e2eTestKeyOnlyNotSecret' >"$PUBKEY"
fi
KEYLINE=$(tr -d '\r\n' <"$PUBKEY")

fresh_target() {
    local target=$1
    truncate -s 128M "$target"
}

install() {
    local loop=$1
    shift
    run_root_env A71_DG_TEST_MODE=1 A71_INSTALL_PROG=install.sh \
        "$ROOT/install.sh" sd "$loop" --image "$SRC" --yes "$@"
}

printf '\nInstallation nominale\n'
TARGET="$TMP/target1.img"
fresh_target "$TARGET"
LOOP=$(attach "$TARGET") || { echo "losetup a echoue" >&2; exit 1; }
PART="${LOOP}p1"
install "$LOOP" --hostname e2e --timezone UTC --ssh-key "$PUBKEY" \
    --root-password-file "$PASSFILE" >"$TMP/install1.log" 2>&1
check "install.sh sd code 0" 0 "$?"
if [ -b "$PART" ]; then
    ok "partition ${PART} presente"
    TRACE=$(run_root debugfs -R 'cat /etc/a71-install' "$PART" 2>/dev/null || true)
    check "hostname applique" 0 "$(printf '%s' "$TRACE" | grep -q '^hostname=e2e$' && echo 0 || echo 1)"
    SHADOW=$(run_root debugfs -R 'cat /etc/shadow' "$PART" 2>/dev/null || true)
    check "mot de passe root hache" 0 "$(printf '%s' "$SHADOW" | grep -qF "root:\$6\$" && echo 0 || echo 1)"
    AUTH=$(run_root debugfs -R 'cat /root/.ssh/authorized_keys' "$PART" 2>/dev/null || true)
    check "cle SSH installee" 0 "$(printf '%s' "$AUTH" | grep -qF "$KEYLINE" && echo 0 || echo 1)"
else
    ko "partition ${PART} presente"
fi

printf '\nIdempotence\n'
install "$LOOP" --hostname e2e --timezone UTC --ssh-key "$PUBKEY" \
    --root-password-file "$PASSFILE" >"$TMP/install2.log" 2>&1
check "deuxieme installation code 0" 0 "$?"
if [ -b "$PART" ]; then
    AUTH2=$(run_root debugfs -R 'cat /root/.ssh/authorized_keys' "$PART" 2>/dev/null || true)
    check "authorized_keys sans doublon" 1 "$(printf '%s\n' "$AUTH2" | grep -cF "$KEYLINE")"
    TRACE2=$(run_root debugfs -R 'cat /etc/a71-install' "$PART" 2>/dev/null || true)
    T1=$(printf '%s\n' "$TRACE" | grep -v '^date=')
    T2=$(printf '%s\n' "$TRACE2" | grep -v '^date=')
    check "trace /etc/a71-install stable" 0 "$([ "$T1" = "$T2" ] && echo 0 || echo 1)"
fi
run_root umount "$MNT" 2>/dev/null || true
run_root losetup -d "$LOOP" 2>/dev/null || true

printf '\nOption --no-expand\n'
TARGET2="$TMP/target2.img"
fresh_target "$TARGET2"
LOOP2=$(attach "$TARGET2") || { echo "losetup a echoue" >&2; exit 1; }
PART2="${LOOP2}p1"
install "$LOOP2" --no-expand --hostname e2e --root-password-file "$PASSFILE" \
    >"$TMP/install3.log" 2>&1
check "no-expand code 0" 0 "$?"
check "partition non etendue" 16384 "$(run_root blockdev --getsz "$PART2" 2>/dev/null || echo 0)"
run_root losetup -d "$LOOP2" 2>/dev/null || true

printf '\nEntrees invalides (aucune ecriture)\n'
TARGET3="$TMP/target3.img"
fresh_target "$TARGET3"
LOOP3=$(attach "$TARGET3") || { echo "losetup a echoue" >&2; exit 1; }
BEFORE=$(sha256sum "$TARGET3" | awk '{print $1}')
install "$LOOP3" --dry-run --hostname 'bad name' --root-password-file "$PASSFILE" >/dev/null 2>&1
check "hostname invalide code 2" 2 "$?"
install "$LOOP3" --dry-run --timezone '../etc' --root-password-file "$PASSFILE" >/dev/null 2>&1
check "timezone invalide code 2" 2 "$?"
install "$LOOP3" --dry-run --root-password-file "$TMP/absent" >/dev/null 2>&1
check "fichier mot de passe absent code 6" 6 "$?"
install "$LOOP3" --yes >/dev/null 2>&1
check "mot de passe absent code 6" 6 "$?"
AFTER=$(sha256sum "$TARGET3" | awk '{print $1}')
check "aucune ecriture sur la cible" "$BEFORE" "$AFTER"
run_root losetup -d "$LOOP3" 2>/dev/null || true

printf '\nImage sans hash / hash faux\n'
NOSHA="$TMP/nosha.img"
cp "$SRC" "$NOSHA"
TARGET4="$TMP/target4.img"
fresh_target "$TARGET4"
LOOP4=$(attach "$TARGET4") || { echo "losetup a echoue" >&2; exit 1; }
run_root_env A71_DG_TEST_MODE=1 A71_INSTALL_PROG=install.sh \
    "$ROOT/install.sh" sd "$LOOP4" --image "$NOSHA" --yes \
    --hostname e2e --root-password-file "$PASSFILE" >"$TMP/install4.log" 2>&1
check "image sans .sha256 acceptee" 0 "$?"
run_root losetup -d "$LOOP4" 2>/dev/null || true

BADSHA="$TMP/badsha.img"
cp "$SRC" "$BADSHA"
printf '%064d\n' 0 >"$BADSHA.sha256"
TARGET5="$TMP/target5.img"
fresh_target "$TARGET5"
LOOP5=$(attach "$TARGET5") || { echo "losetup a echoue" >&2; exit 1; }
run_root_env A71_DG_TEST_MODE=1 A71_INSTALL_PROG=install.sh \
    "$ROOT/install.sh" sd "$LOOP5" --image "$BADSHA" --yes \
    --hostname e2e --root-password-file "$PASSFILE" >/dev/null 2>&1
check "hash d'image faux code 4" 4 "$?"
run_root losetup -d "$LOOP5" 2>/dev/null || true

printf '\nGarde-fous sur peripherique loop\n'
TARGET6="$TMP/target6.img"
fresh_target "$TARGET6"
LOOP6=$(attach "$TARGET6") || { echo "losetup a echoue" >&2; exit 1; }
PART6="${LOOP6}p1"
install "$LOOP6" --hostname e2e --root-password-file "$PASSFILE" >/dev/null 2>&1
MNT="$TMP/mnt"
mkdir -p "$MNT"
if run_root mount "$PART6" "$MNT" 2>/dev/null; then
    install "$LOOP6" --hostname e2e --root-password-file "$PASSFILE" >/dev/null 2>&1
    check "partition montee refusee" 1 "$?"
    run_root umount "$MNT"
    MNT=""
else
    skip "partition montee (mount impossible)"
fi
run_root_env A71_INSTALL_PROG=install.sh \
    "$ROOT/install.sh" sd "$LOOP6" --image "$SRC" --yes \
    --hostname e2e --root-password-file "$PASSFILE" >/dev/null 2>&1
check "loop non amovible refuse sans mode test" 1 "$?"
run_root losetup -d "$LOOP6" 2>/dev/null || true

printf '\nFlash U-Boot (heimdall bouchonne)\n'
UBOOT="$ROOT/out/uboot/sdboot/boot-uboot-sdboot.img"
if [ -f "$UBOOT" ] && python3 "$ROOT/scripts/check-uboot-image.py" --image "$UBOOT" --variant sdboot >/dev/null 2>&1; then
    mkdir -p "$TMP/bin"
    cat >"$TMP/bin/heimdall" <<'EOF'
#!/bin/sh
printf 'heimdall %s\n' "$*" >>"${A71_E2E_HEIMDALL_LOG:-/dev/null}"
exit 0
EOF
    cat >"$TMP/bin/lsusb" <<'EOF'
#!/bin/sh
printf 'Bus 001 Device 002: ID 04e8:685d Samsung Download\n'
EOF
    chmod 755 "$TMP/bin/heimdall" "$TMP/bin/lsusb"
    BACKUP="$TMP/boot-backup.img"
    truncate -s 67108864 "$BACKUP"
    LOG="$TMP/heimdall.log"
    : >"$LOG"

    run_root_env PATH="$TMP/bin:$PATH" A71_E2E_HEIMDALL_LOG="$LOG" \
        A71_HEIMDALL="$TMP/bin/heimdall" A71_INSTALL_PROG=install.sh \
        "$ROOT/install.sh" flash --image "$UBOOT" --boot-backup "$BACKUP" --yes \
        >"$TMP/flash1.log" 2>&1
    check "flash avec sauvegarde code 0" 0 "$?"
    check "heimdall appele une fois" 1 "$(grep -c '^heimdall flash --BOOT' "$LOG" 2>/dev/null || true)"

    : >"$LOG"
    run_root_env PATH="$TMP/bin:$PATH" A71_E2E_HEIMDALL_LOG="$LOG" \
        A71_HEIMDALL="$TMP/bin/heimdall" A71_INSTALL_PROG=install.sh \
        "$ROOT/install.sh" flash --image "$UBOOT" --yes \
        </dev/null >"$TMP/flash2.log" 2>&1
    check "flash sans sauvegarde code 7" 7 "$?"
    check "heimdall non appele sans sauvegarde" 0 "$(grep -c '^heimdall ' "$LOG" 2>/dev/null || true)"

    : >"$LOG"
    run_root_env PATH="$TMP/bin:$PATH" A71_E2E_HEIMDALL_LOG="$LOG" \
        A71_HEIMDALL="$TMP/bin/heimdall" A71_INSTALL_PROG=install.sh \
        "$ROOT/install.sh" flash --image "$TMP/absent.img" --boot-backup "$BACKUP" --yes \
        >/dev/null 2>&1
    check "image U-Boot absente code 3" 3 "$?"
    check "heimdall non appele si image absente" 0 "$(grep -c '^heimdall ' "$LOG" 2>/dev/null || true)"
else
    skip "flash (image U-Boot construite absente)"
fi

printf '\n---------------------------------------------\n'
printf 'Resultat e2e installateur : %d reussite(s), %d echec(s), %d ignore(s)\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
