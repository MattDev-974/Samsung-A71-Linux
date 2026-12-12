#!/usr/bin/env bash
# a71-setup.sh - fabrique une image *prête à l'emploi* pour le Galaxy A71.
#
# Le rootfs de base contient déjà Alpine + OpenRC + apk + SSH + le réseau USB.
# L'assistant ne fait que de la configuration (fichiers), puis installe sur la
# carte SD. Après le flash du noyau, le téléphone est utilisable directement.
#
#   ./scripts/a71-setup.sh            assistant interactif
#   ./scripts/a71-setup.sh --defaults  tout par défaut (clé SSH de l'utilisateur)
#   ./scripts/a71-setup.sh --flash     installe puis flashe le noyau
#
# Options :
#   --target DEV   carte SD à utiliser (obligatoire avec --defaults)
#   --dry-run      affiche les opérations, n'écrit sur aucun périphérique
#   --no-install   construit seulement l'archive, sans installer
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib/disk-guard.sh
. "$ROOT/scripts/lib/disk-guard.sh"

BASE=${A71_BASE:-$ROOT/out/a71-base.tar.gz}
[ -f "$BASE" ] || BASE=$ROOT/dist/a71-base.tar.gz
OUT=${A71_OUT:-$ROOT/out/a71-custom-rootfs.tar.gz}
FLASH=0
DEFAULTS=0
NO_INSTALL=${A71_NO_INSTALL:-0}
TARGET_KIND=${A71_TARGET_KIND:-sd}
TARGET_DEV=${A71_TARGET_DEV:-}

usage() {
    cat <<'EOF'
a71-setup.sh - configuration et installation du rootfs Galaxy A71

Usage :
  ./scripts/a71-setup.sh [options]

Options :
  --defaults      répondre par défaut (nécessite --target ou A71_TARGET_DEV)
  --target DEV    carte SD cible (ex. /dev/sde)
  --flash         flasher le noyau après installation
  --dry-run       aucune écriture : valide la cible et affiche les commandes
  --no-install    construire seulement l'archive rootfs
  -h, --help      cette aide

Variables : A71_BASE, A71_OUT, A71_NO_INSTALL, A71_TARGET_DEV,
            A71_TARGET_KIND (sd|userdata), A71_DRY_RUN.
EOF
}

msg()  { printf '\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
err()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

STAGE=""
cleanup() {
    local rc=$?
    trap - EXIT
    [ -z "$STAGE" ] || rm -rf "$STAGE"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---------------------------------------------------------------- options
while [ "$#" -gt 0 ]; do
    case "$1" in
        --flash) FLASH=1 ;;
        --defaults) DEFAULTS=1 ;;
        --no-install) NO_INSTALL=1 ;;
        --dry-run) A71_DRY_RUN=1; export A71_DRY_RUN ;;
        --target)
            [ "$#" -ge 2 ] || die "--target attend un périphérique (ex. /dev/sde)"
            TARGET_DEV=$2
            shift
            ;;
        -h | --help) usage; exit 0 ;;
        *) die "option inconnue : $1 (voir --help)" ;;
    esac
    shift
done

a71_dg_require_tools tar sed awk mktemp
[ -f "$BASE" ] || die "rootfs de base manquant : $BASE (lance scripts/build-base.sh)"

# Liste les disques amovibles et fait choisir par numéro.
pick_disk() {
    local -a disks=()
    local d sz model n i
    while :; do
        disks=()
        while IFS= read -r d; do
            [ -n "$d" ] && [ -b "$d" ] && disks+=("$d")
        done < <(lsblk -dpno NAME,RM 2>/dev/null | awk '$2 == 1 {print $1}')
        n=${#disks[@]}
        for i in "${!disks[@]}"; do
            d=${disks[$i]}
            sz=$(lsblk -dno SIZE "$d" 2>/dev/null || true)
            model=$(lsblk -dno MODEL "$d" 2>/dev/null || true)
            printf '  %d) %s  %s %s\n' "$((i + 1))" "$d" "$sz" "$model" >&2
        done
        if [ "$n" -eq 0 ]; then
            warn "aucun disque amovible avec une carte insérée"
            printf 'Chemin du périphérique (ex. /dev/sde), vide pour annuler : ' >&2
            read -r d || die "annulé"
            [ -n "$d" ] || die "annulé"
            if [ -b "$d" ]; then
                printf '%s\n' "$d"
                return 0
            fi
            warn "$d n'est pas un périphérique bloc"
            continue
        fi
        printf 'Numéro de la carte (1-%d) : ' "$n" >&2
        read -r i || die "annulé"
        if [[ "$i" =~ ^[0-9]+$ ]] && [ "$i" -ge 1 ] && [ "$i" -le "$n" ]; then
            printf '%s\n' "${disks[$((i - 1))]}"
            return 0
        fi
        warn "choix invalide (la carte a peut-être été retirée)"
    done
}

ask() {
    local v
    printf '%s [%s] : ' "$1" "$2" >&2
    read -r v || v=""
    [ -n "$v" ] && printf '%s\n' "$v" || printf '%s\n' "$2"
}

valid_hostname() { [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]; }
valid_username() { [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && [ "$1" != root ]; }
valid_timezone() {
    [[ "$1" =~ ^[A-Za-z0-9_+/-]+$ ]] && [[ "$1" != *".."* ]] && [[ "$1" != /* ]]
}

# ------------------------------------------------------------------ défauts
HOSTNAME=a71
TIMEZONE=UTC
SSH_SERVER=openssh           # openssh | none
SSH_AUTH=key                 # key | password | both
ROOT_LOGIN=prohibit-password # yes | prohibit-password | no
KEYFILE=$HOME/.ssh/id_ed25519.pub
ROOTPASS=
USERNAME=
USERPASS=
PACKAGES=""

if [ "$DEFAULTS" != 1 ]; then
    msg "=== Installation du système (image prête à l'emploi) ==="
    HOSTNAME=$(ask "Nom d'hôte" "$HOSTNAME")
    valid_hostname "$HOSTNAME" || die "nom d'hôte invalide : '$HOSTNAME' (lettres, chiffres, '-')"

    echo "Fuseau horaire — exemples : Indian/Reunion, Europe/Paris, UTC"
    TIMEZONE=$(ask "Fuseau" "$TIMEZONE")
    valid_timezone "$TIMEZONE" || die "fuseau invalide : '$TIMEZONE'"

    echo "Serveur SSH :"
    echo "  1) OpenSSH (recommandé)"
    echo "  2) aucun (pas d'accès réseau à distance)"
    S=$(ask "choix" "1"); [ "$S" = "2" ] && SSH_SERVER=none || SSH_SERVER=openssh

    if [ "$SSH_SERVER" = "openssh" ]; then
        echo "Authentification SSH :"
        echo "  1) clé publique seulement (recommandé)"
        echo "  2) mot de passe seulement"
        echo "  3) clé + mot de passe"
        A=$(ask "choix" "1")
        case "$A" in 1) SSH_AUTH=key ;; 2) SSH_AUTH=password ;; 3) SSH_AUTH=both ;; *) SSH_AUTH=key ;; esac

        if [ "$SSH_AUTH" != "password" ]; then
            KEYFILE=$(ask "Clé publique à autoriser" "$KEYFILE")
            [ -f "$KEYFILE" ] || die "clé introuvable : $KEYFILE"
        fi

        echo "Connexion root :"
        echo "  1) par clé uniquement (prohibit-password, recommandé)"
        echo "  2) autorisée avec mot de passe (yes)"
        echo "  3) interdite (no)"
        R=$(ask "choix" "1")
        case "$R" in 1) ROOT_LOGIN=prohibit-password ;; 2) ROOT_LOGIN=yes ;; 3) ROOT_LOGIN=no ;; *) ROOT_LOGIN=prohibit-password ;; esac
    fi

    if [ "$SSH_AUTH" != "key" ] || [ "$ROOT_LOGIN" = "yes" ]; then
        printf 'Mot de passe root (vide = aucun) : ' >&2
        read -rs ROOTPASS || ROOTPASS=""
        printf '\n' >&2
    fi

    printf 'Utilisateur normal à créer (nom, vide = aucun) : ' >&2
    read -r USERNAME || USERNAME=""
    if [ -n "$USERNAME" ]; then
        valid_username "$USERNAME" ||
            die "nom d'utilisateur invalide : '$USERNAME' (minuscules, chiffres, '_', '-')"
        printf 'Mot de passe de %s : ' "$USERNAME" >&2
        read -rs USERPASS || USERPASS=""
        printf '\n' >&2
    fi

    PACKAGES=$(ask "Paquets supplémentaires (installés au 1er démarrage, espace)" "")

    echo "Cible :"
    echo "  1) carte SD (formatée en ext4, tout est effacé)"
    echo "  2) USERDATA du téléphone (écrase Android, via SSH)"
    T=$(ask "choix" "1")
    if [ "$T" = "2" ]; then
        TARGET_KIND=userdata
    else
        TARGET_KIND=sd
        if [ -z "$TARGET_DEV" ]; then
            echo "Cartes / disques amovibles détectés :"
            TARGET_DEV=$(pick_disk)
        fi
    fi
fi

if [ "$TARGET_KIND" = "sd" ] && [ "$NO_INSTALL" != 1 ]; then
    [ -n "$TARGET_DEV" ] ||
        die "aucune carte cible : utilise --target /dev/sdX (obligatoire avec --defaults)"
    a71_dg_guard_disk "$TARGET_DEV"
    a71_dg_summary "$TARGET_DEV"
fi

# ------------------------------------------------------- génération rootfs
msg ">> préparation de l'image"
STAGE=$(mktemp -d)
if ! tar -tzf "$BASE" 2>/dev/null | grep -qE '^\.?/?etc/passwd$'; then
    die "archive de base inattendue (etc/passwd absent) : $BASE"
fi
if tar -tzf "$BASE" 2>/dev/null | grep -qE '(^/|(^|/)\.\./)'; then
    die "archive de base refusée : chemin absolu ou '..' dans $BASE"
fi
tar -xzf "$BASE" -C "$STAGE"

# --- identité
printf '%s\n' "$HOSTNAME" >"$STAGE/etc/hostname"
printf '127.0.0.1\tlocalhost %s\n::1\t\tlocalhost %s\n' "$HOSTNAME" "$HOSTNAME" >"$STAGE/etc/hosts"

# --- fuseau horaire (tzdata est présent dans la base)
printf '%s\n' "$TIMEZONE" >"$STAGE/etc/timezone"
if [ -f "$STAGE/usr/share/zoneinfo/$TIMEZONE" ]; then
    ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$STAGE/etc/localtime"
    msg "   fuseau : $TIMEZONE"
else
    warn "   fuseau inconnu : $TIMEZONE (UTC conservé)"
fi

# --- mot de passe root
if [ -n "$ROOTPASS" ]; then
    command -v openssl >/dev/null 2>&1 || die "openssl requis pour hacher le mot de passe"
    hash=$(printf '%s\n' "$ROOTPASS" | openssl passwd -6 -stdin) || die "échec du hachage du mot de passe"
    awk -v h="$hash" 'BEGIN{FS=OFS=":"} $1=="root"{$2=h} {print}' \
        "$STAGE/etc/shadow" >"$STAGE/etc/shadow.new"
    mv "$STAGE/etc/shadow.new" "$STAGE/etc/shadow"
    msg "   mot de passe root défini"
else
    sed -i 's|^root:[^:]*:|root:*:|' "$STAGE/etc/shadow"
fi

# --- utilisateur normal
if [ -n "$USERNAME" ]; then
    printf '%s:x:1000:1000:%s:/home/%s:/bin/ash\n' "$USERNAME" "$USERNAME" "$USERNAME" >>"$STAGE/etc/passwd"
    printf '%s:x:1000:\n' "$USERNAME" >>"$STAGE/etc/group"
    if [ -n "$USERPASS" ]; then
        command -v openssl >/dev/null 2>&1 || die "openssl requis pour hacher le mot de passe"
        hash=$(printf '%s\n' "$USERPASS" | openssl passwd -6 -stdin) || die "échec du hachage du mot de passe"
        printf '%s:%s:0:0:99999:7:::\n' "$USERNAME" "$hash" >>"$STAGE/etc/shadow"
    else
        printf '%s:!:0:0:99999:7:::\n' "$USERNAME" >>"$STAGE/etc/shadow"
    fi
    # groupe wheel (administrateurs)
    if grep -q '^wheel:' "$STAGE/etc/group"; then
        awk -F: -v u="$USERNAME" 'BEGIN{OFS=":"} $1=="wheel"{$4=$4 (($4=="")?"":",") u} {print}' \
            "$STAGE/etc/group" >"$STAGE/etc/group.new"
        mv "$STAGE/etc/group.new" "$STAGE/etc/group"
    else
        printf 'wheel:x:10:%s\n' "$USERNAME" >>"$STAGE/etc/group"
    fi
    mkdir -p "$STAGE/home/$USERNAME/.ssh"
    chmod 700 "$STAGE/home/$USERNAME/.ssh"
    mkdir -p "$STAGE/etc/sudoers.d"
    printf '%s ALL=(ALL) ALL\n' "$USERNAME" >"$STAGE/etc/sudoers.d/10-$USERNAME"
    chmod 440 "$STAGE/etc/sudoers.d/10-$USERNAME"
    if [ "$SSH_AUTH" != "password" ] && [ -f "$KEYFILE" ]; then
        cat "$KEYFILE" >"$STAGE/home/$USERNAME/.ssh/authorized_keys"
        chmod 600 "$STAGE/home/$USERNAME/.ssh/authorized_keys"
    fi
    msg "   utilisateur : $USERNAME (sudo)"
fi

# --- SSH
mkdir -p "$STAGE/etc/ssh/sshd_config.d"
case "$SSH_AUTH" in key) PW=no ;; password) PW=yes ;; both) PW=yes ;; *) PW=no ;; esac
{
    echo "# généré par a71-setup.sh"
    echo "PermitRootLogin $ROOT_LOGIN"
    echo "PasswordAuthentication $PW"
    echo "PubkeyAuthentication yes"
    echo "PermitEmptyPasswords no"
    echo "UseDNS no"
    echo "X11Forwarding no"
    echo "StrictModes no"
    echo "SetEnv LANG=C.UTF-8 LC_ALL=C.UTF-8"
} >"$STAGE/etc/ssh/sshd_config.d/10-a71.conf"

mkdir -p "$STAGE/root/.ssh"
chmod 700 "$STAGE/root/.ssh"
if [ "$SSH_AUTH" != "password" ] && [ -f "$KEYFILE" ]; then
    cat "$KEYFILE" >"$STAGE/root/.ssh/authorized_keys"
    chmod 600 "$STAGE/root/.ssh/authorized_keys"
fi

if [ "$SSH_SERVER" = "none" ]; then
    rm -f "$STAGE/etc/runlevels/default/sshd" 2>/dev/null || true
    msg "   SSH désactivé"
fi

# --- paquets supplémentaires (premier démarrage, si réseau disponible)
if [ -n "$PACKAGES" ]; then
    if [ "$SSH_SERVER" = "none" ]; then
        warn "aucun serveur SSH : les paquets ne pourront être installés qu'avec le réseau USB"
    fi
    printf '%s\n' "$PACKAGES" >"$STAGE/etc/a71-packages"
    cat >"$STAGE/etc/a71-firstboot.sh" <<'EOF'
#!/bin/sh
if [ -f /etc/a71-packages ]; then
    apk update >/dev/null 2>&1
    # shellcheck disable=SC2046 # liste de paquets volontairement separee
    apk add --no-cache $(cat /etc/a71-packages) >/dev/null 2>&1
fi
rm -f /etc/a71-firstboot /etc/a71-firstboot.sh
EOF
    chmod +x "$STAGE/etc/a71-firstboot.sh"
    ln -sf /etc/a71-firstboot.sh "$STAGE/etc/a71-firstboot"
fi

# --- trace
printf 'mode=image\nhostname=%s\ntimezone=%s\nssh=%s\nauth=%s\nroot_login=%s\nuser=%s\ndate=%s\n' \
    "$HOSTNAME" "$TIMEZONE" "$SSH_SERVER" "$SSH_AUTH" "$ROOT_LOGIN" "$USERNAME" "$(date -Is)" \
    >"$STAGE/etc/a71-install"

msg ">> création de l'archive"
mkdir -p "$(dirname "$OUT")"
tar -czf "$OUT" -C "$STAGE" --owner=0 --group=0 .
rm -rf "$STAGE"
STAGE=""
ls -lh "$OUT"

# ------------------------------------------------------------- installation
if [ "$NO_INSTALL" = "1" ]; then
    msg ">> image prête : $OUT (installation ignorée)"
    exit 0
fi

install_args=("$TARGET_KIND")
[ -n "$TARGET_DEV" ] && install_args+=("$TARGET_DEV")
[ "$A71_DRY_RUN" = 1 ] && install_args=(--dry-run "${install_args[@]}")

if [ "$(id -u)" = 0 ]; then
    A71_ROOTFS="$OUT" "$ROOT/scripts/a71-install.sh" "${install_args[@]}"
elif [ "$A71_DRY_RUN" = 1 ]; then
    A71_ROOTFS="$OUT" "$ROOT/scripts/a71-install.sh" "${install_args[@]}"
else
    sudo env A71_ROOTFS="$OUT" "$ROOT/scripts/a71-install.sh" "${install_args[@]}"
fi

if [ "$FLASH" = 1 ]; then
    msg ">> flash du noyau"
    flash_args=(boot)
    [ "$A71_DRY_RUN" = 1 ] && flash_args=(--dry-run boot)
    if [ "$(id -u)" = 0 ] || [ "$A71_DRY_RUN" = 1 ]; then
        "$ROOT/scripts/a71-install.sh" "${flash_args[@]}"
    else
        sudo "$ROOT/scripts/a71-install.sh" "${flash_args[@]}"
    fi
fi

msg ">> terminé"
echo "   carte prête, noyau flashé (ou : ./scripts/a71-install.sh boot)"
echo "   démarre le téléphone puis : ssh root@172.16.42.1"
