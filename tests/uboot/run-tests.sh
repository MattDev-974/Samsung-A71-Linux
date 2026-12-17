#!/usr/bin/env bash
# run-tests.sh - tests hors appareil du validateur d'image U-Boot A71.
#
# Aucun telephone, aucun peripherique bloc, aucun flash. Les images
# synthetiques servent a verifier que le validateur refuse les cas dangereux ;
# les cas positifs n'utilisent que des images deja construites dans out/uboot.

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHECK="$ROOT/scripts/check-uboot-image.py"
MKBOOT="$ROOT/scripts/mkbootimg.py"
MKCPIO="$ROOT/scripts/mkcpio.py"
ANDROID_DTB="$ROOT/artifacts/android.dtb"
TMP=$(mktemp -d) || { echo "temporaire impossible" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT INT TERM

PASS=0
FAIL=0
SKIP=0

ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$*"; }
ko() { FAIL=$((FAIL + 1)); printf '  ECHEC %s\n' "$*"; }
skip() { SKIP=$((SKIP + 1)); printf '  skip  %s\n' "$*"; }
section() { printf '\n%s\n' "$*"; }

[ -f "$ANDROID_DTB" ] || { echo "artifacts/android.dtb absent" >&2; exit 1; }

mkdir -p "$TMP/empty"
python3 "$MKCPIO" create --root "$TMP/empty" --output "$TMP/empty.cpio" --epoch 0 >/dev/null
gzip -9n -c "$TMP/empty.cpio" >"$TMP/empty.cpio.gz"

make_image() {
    local kernel=$1 dtb=$2 out=$3
    shift 3
    python3 "$MKBOOT" --kernel "$kernel" --ramdisk "$TMP/empty.cpio.gz" \
        --dtb "$dtb" --output "$out" --header-version 2 \
        --cmdline "console=tty0" --name a71 \
        --kernel-addr 0x8000 --ramdisk-addr 0x1000000 \
        --tags-addr 0x100 --dtb-addr 0x1f00000 --page-size 4096 "$@" >/dev/null
}

# Noyau factice : U-Boot + un DTB valide, mais pas celui d'U-Boot A71.
printf 'U-Boot 2026.01 factice\n' >"$TMP/fake-kernel"
cat "$ANDROID_DTB" >>"$TMP/fake-kernel"

expect_fail() {
    local desc=$1 pattern=$2
    shift 2
    local out rc
    out=$("$@" 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ]; then
        ko "$desc (attendu en echec, obtenu rc=0)"
    elif ! printf '%s' "$out" | grep -Fq -- "$pattern"; then
        ko "$desc (message sans '$pattern')"
        printf '%s\n' "$out" | sed 's/^/        /'
    else
        ok "$desc"
    fi
}

section "1. Entrees invalides"
expect_fail "image absente" "fichier absent" \
    python3 "$CHECK" --image "$TMP/absent.img"
expect_fail "option inconnue refusee" "unrecognized arguments" \
    python3 "$CHECK" --image "$TMP/absent.img" --bogus

section "2. En-tete Android"
make_image "$TMP/fake-kernel" "$ANDROID_DTB" "$TMP/good-embedded-dtb.img"
python3 "$MKBOOT" --kernel "$TMP/fake-kernel" --ramdisk "$TMP/empty.cpio.gz" \
    --dtb "$ANDROID_DTB" --output "$TMP/bad-cmdline.img" --header-version 2 \
    --cmdline "console=ttyMSM0" --name a71 --kernel-addr 0x8000 \
    --ramdisk-addr 0x1000000 --tags-addr 0x100 --dtb-addr 0x1f00000 \
    --page-size 4096 >/dev/null
expect_fail "mauvais cmdline (image)" "ne commence pas par console=tty0" \
    python3 "$CHECK" --image "$TMP/bad-cmdline.img"
python3 "$MKBOOT" --kernel "$TMP/fake-kernel" --ramdisk "$TMP/empty.cpio.gz" \
    --dtb "$ANDROID_DTB" --output "$TMP/bad-name.img" --header-version 2 \
    --cmdline "console=tty0" --name autre --kernel-addr 0x8000 \
    --ramdisk-addr 0x1000000 --tags-addr 0x100 --dtb-addr 0x1f00000 \
    --page-size 4096 >/dev/null
expect_fail "mauvais name" "name 'autre'" \
    python3 "$CHECK" --image "$TMP/bad-name.img"
python3 "$MKBOOT" --kernel "$TMP/fake-kernel" --ramdisk "$TMP/empty.cpio.gz" \
    --dtb "$ANDROID_DTB" --output "$TMP/bad-hv.img" --header-version 0 \
    --cmdline "console=tty0" --name a71 --kernel-addr 0x8000 \
    --ramdisk-addr 0x1000000 --tags-addr 0x100 --dtb-addr 0x1f00000 \
    --page-size 4096 >/dev/null 2>&1
expect_fail "header v0 refuse" "header_version" \
    python3 "$CHECK" --image "$TMP/bad-hv.img"
expect_fail "partition trop petite" "> partition" \
    python3 "$CHECK" --image "$TMP/good-embedded-dtb.img" --boot-partition-size 4096
expect_fail "SHA-256 errone" "SHA-256" \
    python3 "$CHECK" --image "$TMP/good-embedded-dtb.img" --expect-sha256 0000

section "3. Contenu U-Boot"
printf 'U-Boot 2026.01 factice\n' >"$TMP/no-dtb-kernel"
make_image "$TMP/no-dtb-kernel" "$ANDROID_DTB" "$TMP/no-dtb.img"
expect_fail "DTB U-Boot absent" "DTB U-Boot embarque absent" \
    python3 "$CHECK" --image "$TMP/no-dtb.img"
make_image "$TMP/fake-kernel" "$ANDROID_DTB" "$TMP/android-dtb-kernel.img"
expect_fail "DTB embarque non A71 headless" "compatible samsung,a715f absent" \
    python3 "$CHECK" --image "$TMP/android-dtb-kernel.img"

if [ -f "$ROOT/build/uboot-build/u-boot.dtb" ]; then
    make_image "$TMP/fake-kernel" "$ROOT/build/uboot-build/u-boot.dtb" "$TMP/bad-dtb-section.img"
    expect_fail "DTB Android remplace par un DTB U-Boot" "section dtb !=" \
        python3 "$CHECK" --image "$TMP/bad-dtb-section.img"
else
    skip "DTB Android remplace (build U-Boot absent)"
fi

# Pour tester l'absence d'environnement headless, il faut un DTB de variante
# debug/safe ; on l'extrait de l'image safe si elle existe.
SAFE_IMG="$ROOT/out/uboot/safe/boot-uboot-safe-UNTESTED.img"
if [ -f "$SAFE_IMG" ]; then
    python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(); ks=struct.unpack_from("<I",d,8)[0]; k=d[4096:4096+ks]; i=k.rfind(b"\xd0\x0d\xfe\xed"); t=struct.unpack_from(">I",k,i+4)[0]; open(sys.argv[2],"wb").write(k[i:i+t])' \
        "$SAFE_IMG" "$TMP/safe.dtb"
    printf 'U-Boot 2026.01 factice\n' >"$TMP/no-env-safe-kernel"
    cat "$TMP/safe.dtb" >>"$TMP/no-env-safe-kernel"
    make_image "$TMP/no-env-safe-kernel" "$ANDROID_DTB" "$TMP/no-env-safe.img"
    expect_fail "environnement headless absent" "environnement headless absent" \
        python3 "$CHECK" --image "$TMP/no-env-safe.img"
else
    skip "environnement headless absent (image safe absente)"
fi

section "4. Images construites (si presentes)"
for variant in base debug safe sdboot; do
    img="$ROOT/out/uboot/$variant/boot-uboot-$variant-UNTESTED.img"
    if [ -f "$img" ]; then
        if python3 "$CHECK" --image "$img" --variant "$variant" >/dev/null 2>&1; then
            ok "image $variant valide"
        else
            ko "image $variant refusee"
            python3 "$CHECK" --image "$img" --variant "$variant" >&2 || true
        fi
    else
        skip "image $variant absente"
    fi
done

printf '\n---------------------------------------------\n'
printf 'Resultat validateur U-Boot : %d reussite(s), %d echec(s), %d ignore(s)\n' \
    "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
