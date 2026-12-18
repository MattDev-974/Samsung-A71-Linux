#!/usr/bin/env bash
# build-base.sh - construit le rootfs de base aarch64 de façon reproductible.
#
# Aucun privilège root, aucun émulateur : les paquets Alpine sont installés
# avec apk.static pour l'architecture étrangère (scripts post-install sautés),
# puis les étapes que ces scripts feraient sont rejouées explicitement ici.
#
#   ./scripts/build-base.sh [sortie.tar.gz]
#
# Résultat par défaut : out/a71-base.tar.gz
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# Versions figees (release Alpine + paquets exacts + SHA-256 des outils).
# shellcheck source=configs/alpine-tools.lock
. "$ROOT/configs/alpine-tools.lock"
PKG_LOCK="$ROOT/configs/alpine-packages.lock"
MIRROR=${MIRROR:-https://dl-cdn.alpinelinux.org/alpine}
ARCH=aarch64
OUT=${1:-$ROOT/out/a71-base.tar.gz}
if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    cat <<'EOF'
build-base.sh - rootfs Alpine aarch64 reproductible

Usage : ./scripts/build-base.sh [sortie.tar.gz]

Sortie par defaut : out/a71-base.tar.gz
Versions figees : configs/alpine-tools.lock et configs/alpine-packages.lock.
Mise a jour volontaire : A71_ALLOW_FLOATING=1 ./scripts/build-base.sh /tmp/base.tar.gz
EOF
    exit 0
fi
case "${1:-}" in
    -*) OUT="" ;;
esac
[ -n "$OUT" ] || { printf 'build-base: option inconnue : %s\n' "$1" >&2; exit 2; }

say() { printf '\033[1;36m>> %s\033[0m\n' "$*"; }
die() { printf 'build-base: %s\n' "$*" >&2; exit 1; }

# apk.static est execute sur l'hote : choisir le binaire de la bonne
# architecture (x86_64 en CI classique, aarch64 dans un conteneur arm64).
HOST_ARCH=$(uname -m)
case "$HOST_ARCH" in
    x86_64 | amd64) HOST_ARCH=x86_64 ;;
    aarch64 | arm64) HOST_ARCH=aarch64 ;;
    *) HOST_ARCH="" ;;
esac
[ -n "$HOST_ARCH" ] || die "architecture hote non supportee : $(uname -m) (x86_64 ou aarch64)"
case "$HOST_ARCH" in
    x86_64)
        APK_TOOLS_SHA=$ALPINE_APK_TOOLS_SHA256_x86_64
        KEYS_SHA=$ALPINE_KEYS_SHA256_x86_64
        ;;
    aarch64)
        APK_TOOLS_SHA=$ALPINE_APK_TOOLS_SHA256_aarch64
        KEYS_SHA=$ALPINE_KEYS_SHA256_aarch64
        ;;
esac
TOOLS="$ROOT/build/tools/$ALPINE_SERIES/$HOST_ARCH"
R="$ROOT/build/base-$ARCH"
KEYS="$TOOLS/alpine-keys"
APK="$TOOLS/apk.static"

# Telecharge dans un fichier temporaire, verifie le SHA-256, puis renomme.
download_verified() {
    local url=$1 expected=$2 dest=$3 part="$3.part.$$" got
    say "téléchargement $(basename "$dest")"
    curl --fail --show-error --location --silent --output "$part" "$url" ||
        die "téléchargement impossible : $url"
    got=$(sha256sum "$part" | awk '{print $1}')
    if [ "$got" != "$expected" ]; then
        rm -f "$part"
        die "SHA-256 invalide pour $url (attendu $expected, obtenu $got)"
    fi
    mv "$part" "$dest"
}

for _tool in curl tar gzip awk sed find; do
    command -v "$_tool" >/dev/null 2>&1 || die "outil requis absent : $_tool"
done

# Les .apk Alpine portent un en-tete pax APK-TOOLS.checksum.SHA1 que GNU tar
# signale comme mot-cle inconnu. Le filtre ne masque que ce message.
TAR_WARN=()
if tar --version 2>/dev/null | grep -q 'GNU tar'; then
    TAR_WARN=(--warning=no-unknown-keyword)
fi

mkdir -p "$TOOLS" "$(dirname "$OUT")" "$KEYS"
TMP_OUT="$OUT.tmp.$$"
TMP_TAR="$OUT.tmp.$$.tar"
BBS_FILE="$R/bin/bbsuid"
BBS_ORIG=""
restore_bbsuid() {
    if [ -n "$BBS_ORIG" ] && [ -e "$BBS_FILE" ]; then
        chmod "$BBS_ORIG" "$BBS_FILE" 2>/dev/null || true
        BBS_ORIG=""
    fi
}
cleanup() {
    restore_bbsuid
    rm -f "$TMP_OUT" "$TMP_TAR" "$TOOLS"/*.part.* 2>/dev/null || true
}
trap cleanup EXIT

# --- apk.static (hôte $HOST_ARCH) + clés --------------------------------------
if [ ! -x "$APK" ]; then
    download_verified \
        "$MIRROR/$ALPINE_SERIES/main/$HOST_ARCH/apk-tools-static-$ALPINE_APK_TOOLS_VERSION.apk" \
        "$APK_TOOLS_SHA" "$TOOLS/apk-tools-static.apk"
    tar "${TAR_WARN[@]}" -xzf "$TOOLS/apk-tools-static.apk" -C "$TOOLS"
    cp "$TOOLS/sbin/apk.static" "$APK"; chmod +x "$APK"
fi
if [ -z "$(ls -A "$KEYS" 2>/dev/null || true)" ]; then
    download_verified \
        "$MIRROR/$ALPINE_SERIES/main/$HOST_ARCH/alpine-keys-$ALPINE_KEYS_VERSION.apk" \
        "$KEYS_SHA" "$TOOLS/alpine-keys.apk"
    mkdir -p "$TOOLS/akeys"
    tar "${TAR_WARN[@]}" -xzf "$TOOLS/alpine-keys.apk" -C "$TOOLS/akeys"
    cp "$TOOLS"/akeys/etc/apk/keys/*.pub "$KEYS"/
fi

# --- paquets ---------------------------------------------------------------
say "installation des paquets $ARCH dans $R"
rm -rf "$R"; mkdir -p "$R"
if [ "${A71_ALLOW_FLOATING:-0}" = "1" ]; then
    say "ATTENTION : A71_ALLOW_FLOATING=1, versions non figees"
    PKG_ARRAY=(alpine-base openrc openssh chrony tzdata nano htop curl btop
        ca-certificates dnsmasq musl-locales ncurses-terminfo e2fsprogs
        util-linux e2fsprogs-extra)
else
    [ -f "$PKG_LOCK" ] || die "verrou de paquets absent : $PKG_LOCK"
    mapfile -t PKG_ARRAY < <(sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$PKG_LOCK")
    [ "${#PKG_ARRAY[@]}" -gt 0 ] || die "verrou de paquets vide : $PKG_LOCK"
fi
"$APK" --root "$R" --arch "$ARCH" --initdb --allow-untrusted -U --no-scripts --no-chown \
    --keys-dir "$KEYS" \
    --repository "$MIRROR/$ALPINE_SERIES/main" \
    --repository "$MIRROR/$ALPINE_SERIES/community" \
    add "${PKG_ARRAY[@]}" 2>&1 | tail -3

INSTALLED_VERSION=$(cat "$R/etc/alpine-release" 2>/dev/null || true)
if [ "$INSTALLED_VERSION" != "$ALPINE_VERSION" ]; then
    if [ "${A71_ALLOW_FLOATING:-0}" = "1" ]; then
        say "ATTENTION : Alpine installé $INSTALLED_VERSION (attendu $ALPINE_VERSION)"
    else
        die "Alpine installé $INSTALLED_VERSION, attendu $ALPINE_VERSION : mettre à jour configs/alpine-packages.lock"
    fi
fi

# --- rejeu des scripts post-install ---------------------------------------
say "post-installation (utilisateurs, runlevels, dépôts)"
mkdir -p "$R/dev" "$R/proc" "$R/sys" "$R/run" "$R/tmp" "$R/var/log" "$R/var/empty" "$R/mnt/sd"
chmod 1777 "$R/tmp"

# utilisateur sshd (privilege separation)
grep -q '^sshd:' "$R/etc/passwd" || \
    echo 'sshd:x:74:74:privsep:/var/empty:/sbin/nologin' >> "$R/etc/passwd"
grep -q '^sshd:' "$R/etc/group" || echo 'sshd:x:74:' >> "$R/etc/group"

# utilisateur chrony (créé par le script post-install du paquet, sauté ici)
grep -q '^chrony:' "$R/etc/passwd" || \
    echo 'chrony:x:101:101:chrony:/var/lib/chrony:/sbin/nologin' >> "$R/etc/passwd"
grep -q '^chrony:' "$R/etc/group" || echo 'chrony:101:' >> "$R/etc/group"
mkdir -p "$R/var/lib/chrony"

# dépôts + clés dans l'image
mkdir -p "$R/etc/apk/keys"
cp "$KEYS"/*.pub "$R/etc/apk/keys"/ 2>/dev/null || true
cat > "$R/etc/apk/repositories" <<EOF
$MIRROR/$ALPINE_SERIES/main
$MIRROR/$ALPINE_SERIES/community
EOF

# runlevels OpenRC
for d in sysinit boot default shutdown; do mkdir -p "$R/etc/runlevels/$d"; done
link() { ln -sf "/etc/init.d/$2" "$R/etc/runlevels/$1/$2"; }
for s in devfs dmesg hwdrivers; do link sysinit "$s"; done
for s in bootmisc hostname modules sysctl swap syslog; do link boot "$s"; done
for s in sshd chronyd crond local a71-usb a71-net a71-route a71-clock a71-console; do link default "$s"; done

# liens busybox (créés par le script post-install du paquet, sauté ici)
say "création des liens busybox"
while IFS="$(printf '\t')" read -r name target; do
    [ -n "$name" ] || continue
    rel=${name#./}
    mkdir -p "$R/$(dirname "$rel")"
    ln -sf "$target" "$R/$rel"
done < "$ROOT/scripts/data/busybox-links.txt"

# --- surcouche A71 --------------------------------------------------------
say "surcouche A71"
cp -a "$ROOT/base/." "$R/"

# OpenRC ignore silencieusement les scripts non executables : forcer les modes
chmod 0755 "$R"/etc/init.d/* 2>/dev/null || true
chmod 0755 "$R"/etc/local.d/*.start 2>/dev/null || true
chmod 0755 "$R"/init "$R"/usr/local/sbin/* "$R"/usr/local/bin/* "$R"/sbin/a71-system 2>/dev/null || true

# ntp par IP + makestep chrony
[ -f "$R/etc/chrony/chrony.conf" ] && {
    grep -q '^makestep' "$R/etc/chrony/chrony.conf" || echo 'makestep 1.0 3' >> "$R/etc/chrony/chrony.conf"
}

# locale
grep -q 'LANG=C.UTF-8' "$R/etc/profile" 2>/dev/null || \
    printf '\nexport LANG=C.UTF-8\nexport LC_ALL=C.UTF-8\n' >> "$R/etc/profile"

# certificats (CAfile attendu par OpenSSL)
mkdir -p "$R/etc/ssl/certs"
[ -e "$R/etc/ssl/cert.pem" ] || ln -sf certs/ca-certificates.crt "$R/etc/ssl/cert.pem"

# mot de passe root verrouillé par défaut (clé SSH / console via la config)
sed -i 's|^root:[^:]*:|root:*:|' "$R/etc/shadow"

# sshd par défaut : clé uniquement, locale UTF-8
cat > "$R/etc/ssh/sshd_config.d/10-a71.conf" <<'EOF'
PermitRootLogin prohibit-password
PasswordAuthentication no
PubkeyAuthentication yes
PermitEmptyPasswords no
UseDNS no
X11Forwarding no
StrictModes no
SetEnv LANG=C.UTF-8 LC_ALL=C.UTF-8
EOF

# modules au démarrage
grep -qx 'rtc-pm8xxx' "$R/etc/modules" 2>/dev/null || echo 'rtc-pm8xxx' >> "$R/etc/modules"

# modes critiques : ils ne dependent pas de l'umask de l'hote
for _spec in "root:700" "tmp:1777" "etc/shadow:640"; do
    _path=${_spec%:*}
    _want=${_spec#*:}
    _got=$(stat -c '%a' "$R/$_path" 2>/dev/null || echo absent)
    [ "$_got" = "$_want" ] || die "mode de /$_path : $_got (attendu $_want)"
done

# version de l'image
cat > "$R/etc/a71-version" <<EOF
image=a71-base
alpine=$ALPINE_VERSION
arch=$ARCH
built=${SOURCE_DATE_EPOCH:-1767225600}
EOF

# --- archive reproductible ------------------------------------------------
say "création de l'archive $OUT"
# bbsuid est en 04111 : illisible par son proprietaire non-root. On ajoute
# temporairement u+r pour que tar puisse lire le contenu, puis on force le
# mode exact 04111 dans l'archive (tar --mode) et on restaure le mode local.
if [ -e "$BBS_FILE" ]; then
    BBS_ORIG=$(stat -c '%a' "$BBS_FILE")
    chmod u+r "$BBS_FILE"
    tar --numeric-owner --owner=0 --group=0 --sort=name --mtime='2026-01-01 00:00:00Z' \
        --exclude=./bin/bbsuid -cf "$TMP_TAR" -C "$R" .
    tar --numeric-owner --owner=0 --group=0 --mode=04111 -rf "$TMP_TAR" -C "$R" ./bin/bbsuid
    restore_bbsuid
    gzip -9n <"$TMP_TAR" >"$TMP_OUT"
    rm -f "$TMP_TAR"
else
    tar --numeric-owner --owner=0 --group=0 --sort=name --mtime='2026-01-01 00:00:00Z' \
        -czf "$TMP_OUT" -C "$R" .
fi
if [ -e "$R/bin/bbsuid" ]; then
    _bbs_mode=$(tar -tvzf "$TMP_OUT" ./bin/bbsuid 2>/dev/null | awk '{print $1}')
    [ "$_bbs_mode" = "---s--x--x" ] ||
        die "mode archive de bin/bbsuid : ${_bbs_mode:-absent} (attendu 04111)"
fi
mv "$TMP_OUT" "$OUT"
ls -lh "$OUT"
say "base prête : $OUT"
