#!/usr/bin/env bash
# shellcheck shell=bash
#
# run-tests.sh - tests hermetiques des garde-fous d'ecriture (2026-12).
#
# Aucun peripherique bloc n'est ouvert : lsblk/findmnt sont bouchonnes et la
# cible est un fichier temporaire (A71_DG_TEST_MODE=1). Les commandes
# destructives (mkfs, wipefs, mount, dd) sont des bouchons qui n'ecrivent rien.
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
cat >"$BIN/lsblk" <<'EOF'
#!/bin/sh
[ "${STUB_LSBLK_FAIL:-0}" = 1 ] && exit 1
case " $* " in
  *" -P "*)
    printf 'NAME="%s" RM="%s" RO="%s" TYPE="disk" SIZE="31000000000" MODEL="TestCard" TRAN="usb"\n' \
      "${STUB_NAME:-sdz}" "${STUB_RM:-1}" "${STUB_RO:-0}" ;;
  *" -o NAME,PKNAME "*)
    printf '%s\n' "${STUB_NAME:-sdz}" ;;
  *" -o NAME "*)
    printf '%s\n%s1\n' "${STUB_NAME:-sdz}" "${STUB_NAME:-sdz}" ;;
  *" -o TARGET "*)
    printf '%s\n' "${STUB_ROOT_SRC:-}" ;;
  *) printf '%s\n' "${STUB_NAME:-sdz}" ;;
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
for name in mkfs.ext4 wipefs mount umount dd; do
    cat >"$BIN/$name" <<EOF
#!/bin/sh
printf '%s %s\n' "$name" "\$*" >>"\${A71_STUB_LOG:-/dev/null}"
exit 0
EOF
done
chmod 755 "$BIN"/*

FAKE="$TMP/fake-sdz"
truncate -s 1M "$FAKE"

GOOD_TAR="$TMP/good.tar.gz"
mkdir -p "$TMP/good/etc"
printf 'root:x:0:0:root:/root:/bin/sh\n' >"$TMP/good/etc/passwd"
printf 'root:*:0:0:::::\n' >"$TMP/good/etc/shadow"
printf 'root:x:0:\n' >"$TMP/good/etc/group"
tar -czf "$GOOD_TAR" -C "$TMP/good" .
BAD_TAR="$TMP/bad.tar.gz"
mkdir -p "$TMP/bad/etc"
printf 'no passwd\n' >"$TMP/bad/etc/hosts"
tar -czf "$BAD_TAR" -C "$TMP/bad" .

LOG="$TMP/stub.log"
run_install() {
    : >"$LOG"
    env PATH="$BIN:/usr/bin:/bin" A71_DG_TEST_MODE=1 A71_STUB_LOG="$LOG" \
        A71_ROOTFS="$GOOD_TAR" "$ROOT/scripts/a71-install.sh" "$@" >"$TMP/out" 2>"$TMP/err"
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

printf '\nGarde-fous disque\n'
check "aide a71-install" 0 "$(env PATH="$BIN:/usr/bin:/bin" "$ROOT/scripts/a71-install.sh" --help >/dev/null 2>&1; echo $?)"
if grep -q -- '--dry-run' "$ROOT/scripts/a71-install.sh"; then
    check "option --dry-run documentee" 0 0
else
    check "option --dry-run documentee" 0 1
fi

check "dry-run carte valide" 0 "$(run_install --dry-run sd "$FAKE")"
check "dry-run: aucune commande destructive" 0 "$(grep -cE '^(mkfs.ext4|wipefs|mount|dd) ' "$LOG" || true)"
check "dry-run: message explicite" 1 "$([ "$(grep -c 'dry-run' "$TMP/err" || true)" -ge 1 ] && echo 1 || echo 0)"

check "carte non amovible refusee" 1 "$(STUB_RM=0 run_install --dry-run sd "$FAKE")"
check "carte RO refusee" 1 "$(STUB_RO=1 run_install --dry-run sd "$FAKE")"
check "partition montee refusee" 1 "$(STUB_CHILD_MOUNT=/mnt run_install --dry-run sd "$FAKE")"
check "disque systeme refuse" 1 "$(STUB_ROOT_SRC=/dev/sdz1 STUB_NAME=sdz run_install --dry-run sd "$FAKE")"
check "archive sans etc/passwd refusee" 1 "$(env PATH="$BIN:/usr/bin:/bin" A71_DG_TEST_MODE=1 A71_ROOTFS="$BAD_TAR" "$ROOT/scripts/a71-install.sh" --dry-run sd "$FAKE" >/dev/null 2>&1; echo $?)"

check "make-sd-ext4 dry-run" 0 "$(run_make --dry-run "$FAKE" "$GOOD_TAR")"
check "make-sd-ext4: aucune ecriture" 0 "$(grep -cE '^(mkfs.ext4|wipefs|mount|dd) ' "$LOG" || true)"

printf '\nConfiguration a71-setup\n'
OUT="$TMP/custom.tar.gz"
env PATH="$BIN:/usr/bin:/bin" A71_DG_TEST_MODE=1 A71_BASE="$GOOD_TAR" A71_OUT="$OUT" \
    "$ROOT/scripts/a71-setup.sh" --defaults --no-install >"$TMP/setup.out" 2>"$TMP/setup.err"
check "a71-setup --defaults --no-install" 0 "$?"
check "archive a71-setup produite" 1 "$([ -f "$OUT" ] && echo 1 || echo 0)"
check "trace /etc/a71-install presente" 1 "$(tar -tzf "$OUT" 2>/dev/null | grep -c 'etc/a71-install$')"
env PATH="$BIN:/usr/bin:/bin" A71_BASE="$GOOD_TAR" A71_OUT="$TMP/refuse.tar.gz" \
    "$ROOT/scripts/a71-setup.sh" --defaults >/dev/null 2>&1
check "--defaults sans cible refuse" 1 "$?"
env PATH="$BIN:/usr/bin:/bin" A71_BASE="$GOOD_TAR" \
    "$ROOT/scripts/a71-setup.sh" --option-inconnue >/dev/null 2>&1
check "option inconnue refusee" 1 "$?"

printf '\nDetection de blobs\n'
check "depot sans blob" 0 "$("$ROOT/scripts/check-no-blobs.sh" >/dev/null 2>&1; echo $?)"
mkdir -p "$TMP/blobs"
printf 'firmware' >"$TMP/blobs/a615_zap.mbn"
printf 'firmware' >"$TMP/blobs/image.mdt"
check "blob .mbn refuse" 1 "$("$ROOT/scripts/check-no-blobs.sh" --path "$TMP/blobs" >/dev/null 2>&1; echo $?)"
rm -f "$TMP/blobs/a615_zap.mbn"
check "blob .mdt refuse" 1 "$("$ROOT/scripts/check-no-blobs.sh" --path "$TMP/blobs" >/dev/null 2>&1; echo $?)"

printf '\nFormat de boot A71BOOT (prototype M0)\n'
"$ROOT/tests/disk-bootloader/run-tests.sh" >/dev/null 2>&1
check "packer A71BOOT et verification" 0 "$?"
if command -v make >/dev/null 2>&1 && command -v cc >/dev/null 2>&1; then
    make -C "$ROOT/bootloader/host" clean test >/dev/null 2>&1
    check "lecteur A71BOOT en C (SHA-256, bornes)" 0 "$?"
else
    printf '  (ignore) make/cc absents\n'
fi

printf '\n---------------------------------------------\n'
printf 'Resultat garde-fous : %d reussite(s), %d echec(s)\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
