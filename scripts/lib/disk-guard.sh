#!/bin/sh
# shellcheck shell=sh
#
# disk-guard.sh - garde-fous communs avant toute ecriture sur un peripherique.
#
# Ce fichier est une BIBLIOTHEQUE POSIX sh : il ne s'execute pas seul et ne
# modifie pas les options du shell appelant.
#
# Contrat :
#   * refuser un peripherique qui n'est pas un disque amovible (RM=1) ;
#   * refuser le disque qui porte le systeme hote ;
#   * refuser toute partition montee, utilisee en swap ou comme holder ;
#   * afficher modele, taille et transport avant confirmation ;
#   * exiger la saisie exacte du chemin du peripherique ;
#   * en mode A71_DRY_RUN=1, ne rien ecrire.
#
# A71_DG_TEST_MODE=1 est un crochet de test interne : il autorise un fichier
# regulier a la place d'un peripherique bloc. Il ne desactive AUCUN autre
# controle et n'est jamais positionne par les scripts en usage reel.

A71_DRY_RUN=${A71_DRY_RUN:-0}
A71_DG_TEST_MODE=${A71_DG_TEST_MODE:-0}

a71_dg_err() { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }
a71_dg_warn() { printf '\033[1;33m%s\033[0m\n' "$*" >&2; }
a71_dg_info() { printf '\033[1;36m%s\033[0m\n' "$*"; }
a71_dg_die() { a71_dg_err "$*"; exit 1; }

a71_dg_require_tools() {
    _dg_missing=
    for _dg_tool in "$@"; do
        command -v "$_dg_tool" >/dev/null 2>&1 || _dg_missing="$_dg_missing $_dg_tool"
    done
    [ -z "$_dg_missing" ] ||
        a71_dg_die "outil(s) requis absent(s) :$_dg_missing (installe-les puis relance)"
}

# Valeur d'un champ lsblk pour un peripherique (cle entre guillemets).
a71_dg_field() {
    # -b : SIZE en octets (la garde compare une valeur numerique).
    lsblk -bdn -P -o "$2" "$1" 2>/dev/null |
        sed -n -e "s/^$2=\"\([^\"]*\)\".*/\1/p" \
            -e "s/.* $2=\"\([^\"]*\)\".*/\1/p" || true
}

a71_dg_name() { a71_dg_field "$1" NAME; }

# Affiche un resume lisible de la cible.
a71_dg_summary() {
    _dg_dev=$1
    _dg_line=$(lsblk -dn -o NAME,RM,TRAN,SIZE,MODEL,TYPE "$_dg_dev" 2>/dev/null) ||
        a71_dg_die "lsblk ne reconnait pas $_dg_dev"
    printf 'Cible        : %s\n' "$_dg_line" >&2
    printf 'Modele       : %s\n' "$(a71_dg_field "$_dg_dev" MODEL)" >&2
    _dg_size=$(lsblk -bdn -o SIZE "$_dg_dev" 2>/dev/null | tr -d ' ' || true)
    if [ -n "$_dg_size" ] && command -v numfmt >/dev/null 2>&1; then
        _dg_size=$(numfmt --to=iec --suffix=B "$_dg_size" 2>/dev/null || printf '%s' "$_dg_size")
    fi
    printf 'Taille       : %s\n' "$_dg_size" >&2
    printf 'Transport    : %s\n' "$(a71_dg_field "$_dg_dev" TRAN)" >&2
}

# Garde principale. En cas de succes, la cible peut etre ecrite.
a71_dg_guard_disk() {
    _dg_dev=$1

    [ -n "$_dg_dev" ] || a71_dg_die "aucun peripherique indique"
    [ ! -L "$_dg_dev" ] || a71_dg_die "$_dg_dev est un lien symbolique : refuse"

    case "$_dg_dev" in
        /dev/sd* | /dev/mmcblk* | /dev/nvme*n* | /dev/vd*) ;;
        *)
            if [ "$A71_DG_TEST_MODE" != 1 ]; then
                a71_dg_die "chemin refuse : $_dg_dev (attendu /dev/sdX, /dev/mmcblkX, ...)"
            fi
            ;;
    esac

    if [ "$A71_DG_TEST_MODE" = 1 ]; then
        [ -e "$_dg_dev" ] || a71_dg_die "cible de test absente : $_dg_dev"
    else
        [ -b "$_dg_dev" ] || a71_dg_die "$_dg_dev n'est pas un peripherique bloc"
    fi

    _dg_type=$(a71_dg_field "$_dg_dev" TYPE)
    _dg_rm=""
    if [ "$A71_DG_TEST_MODE" = 1 ] && [ "$_dg_type" = loop ]; then
        # Tests e2e sur losetup : un loop n'est ni TYPE=disk ni RM=1.
        _dg_type=disk
        _dg_rm=1
    fi
    [ "$_dg_type" = disk ] ||
        a71_dg_die "$_dg_dev n'est pas un disque complet (TYPE=${_dg_type:-inconnu}) : cible le disque, pas une partition"

    _dg_rm=${_dg_rm:-$(a71_dg_field "$_dg_dev" RM)}
    [ "$_dg_rm" = 1 ] ||
        a71_dg_die "$_dg_dev n'est pas amovible (RM=${_dg_rm:-inconnu}).
Branche la carte via un lecteur USB, ou verifie le peripherique avec :
  lsblk -o NAME,RM,TRAN,SIZE,MODEL"

    _dg_ro=$(a71_dg_field "$_dg_dev" RO)
    [ "$_dg_ro" = 0 ] || a71_dg_die "$_dg_dev est en lecture seule (RO=$_dg_ro)"

    _dg_size=$(a71_dg_field "$_dg_dev" SIZE)
    case "$_dg_size" in
        '' | *[!0-9]*) a71_dg_die "taille de $_dg_dev illisible" ;;
    esac
    [ "$_dg_size" -gt 0 ] || a71_dg_die "taille de $_dg_dev nulle"

    # Refus du disque systeme : la racine et /boot ne doivent pas etre sur la cible.
    _dg_root_src=$(findmnt -n -o SOURCE / 2>/dev/null || true)
    # btrfs : "/dev/nvme0n1p2[/@]" -> "/dev/nvme0n1p2"
    _dg_root_src=${_dg_root_src%%\[*}
    if [ -n "$_dg_root_src" ]; then
        _dg_root_dev=$(readlink -f "$_dg_root_src" 2>/dev/null || printf '%s' "$_dg_root_src")
        if [ "$_dg_root_dev" = "$_dg_dev" ]; then
            a71_dg_die "$_dg_dev porte le systeme hote : refuse"
        fi
        _dg_root_disk=$(lsblk -no PKNAME "$_dg_root_dev" 2>/dev/null | head -n 1 || true)
        if [ -n "$_dg_root_disk" ] && [ "$_dg_root_disk" = "$(a71_dg_name "$_dg_dev")" ]; then
            a71_dg_die "$_dg_dev porte le systeme hote : refuse"
        fi
    fi
    _dg_boot_src=$(findmnt -n -o SOURCE /boot 2>/dev/null || true)
    _dg_boot_src=${_dg_boot_src%%\[*}
    if [ -n "$_dg_boot_src" ]; then
        _dg_boot_dev=$(readlink -f "$_dg_boot_src" 2>/dev/null || printf '%s' "$_dg_boot_src")
        _dg_boot_disk=$(lsblk -no PKNAME "$_dg_boot_dev" 2>/dev/null | head -n 1 || true)
        if [ "$_dg_boot_dev" = "$_dg_dev" ] || { [ -n "$_dg_boot_disk" ] && [ "$_dg_boot_disk" = "$(a71_dg_name "$_dg_dev")" ]; }; then
            a71_dg_die "$_dg_dev porte /boot : refuse"
        fi
    fi

    # Refus de toute partition montee (y compris la cible elle-meme).
    lsblk -ln -o NAME "$_dg_dev" 2>/dev/null |
        while IFS= read -r _dg_child; do
            [ -n "$_dg_child" ] || continue
            _dg_mp=$(findmnt -rn -S "/dev/$_dg_child" -o TARGET 2>/dev/null | head -n 1 || true)
            [ -z "$_dg_mp" ] ||
                a71_dg_die "/dev/$_dg_child est monte sur $_dg_mp : demonte-le d'abord (umount $_dg_mp)"
        done || exit 1

    # Refus du swap.
    if [ -r /proc/swaps ]; then
        _dg_name=$(a71_dg_name "$_dg_dev" || true)
        while read -r _dg_swap _dg_rest; do
            case "$_dg_swap" in
                /dev/"$_dg_name" | /dev/"$_dg_name"*) a71_dg_die "$_dg_swap est utilise comme swap : refuse" ;;
            esac
        done < /proc/swaps
    fi

    return 0
}

# Confirmation forte : l'utilisateur doit taper exactement le chemin.
a71_dg_confirm() {
    _dg_dev=$1
    printf '\nATTENTION : %s sera entierement efface.\n' "$_dg_dev" >&2
    printf 'Pour confirmer, tape exactement %s puis Entree : ' "$_dg_dev" >&2
    IFS= read -r _dg_answer || a71_dg_die "confirmation impossible (entree standard fermee)"
    [ "$_dg_answer" = "$_dg_dev" ] ||
        a71_dg_die "confirmation refusee (saisie differente de $_dg_dev)"
    return 0
}

# Affiche une commande planifiee sans l'executer.
a71_dg_echo() {
    if [ "$A71_DRY_RUN" = 1 ]; then
        printf '[dry-run] %s\n' "$*" >&2
    else
        printf '[cmd] %s\n' "$*" >&2
    fi
}
