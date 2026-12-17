#!/usr/bin/env bash
# check-no-blobs.sh - echoue si un fichier suivi est un binaire ou un blob.
#
# Usage :
#   ./scripts/check-no-blobs.sh [--path DIR]
#
# Par defaut, seuls les fichiers suivis par Git sont inspectes. Avec --path,
# tous les fichiers du repertoire sont inspectes, sauf .git.
#
# Liste blanche : uniquement artifacts/android.dtb, exige dans l'en-tete
# boot.img par sboot jusqu'au test T-J (docs/A-TESTER.md). Tout autre
# executable, .ko, .dtb, .img, archive, .apk ou fichier binaire echoue.

set -Eeuo pipefail

SCAN=""
if [ "${1:-}" = "--path" ]; then
    SCAN=${2:?--path attend un repertoire}
    [ -d "$SCAN" ] || { echo "check-no-blobs: repertoire absent : $SCAN" >&2; exit 2; }
elif [ "$#" -gt 0 ]; then
    echo "usage: $0 [--path DIR]" >&2
    exit 2
fi

fail=0
checked=0

is_whitelisted() {
    case "$1" in
        artifacts/android.dtb) return 0 ;;
    esac
    return 1
}

check_file() {
    local rel=$1 lower mime
    lower=$(printf '%s' "$rel" | tr '[:upper:]' '[:lower:]')

    case "$lower" in
        *.mbn | *.mbz | *.mdt | *.b00 | *.b01 | *.b02 | *.b03 | *.b04 | \
        *.sbl1 | *.tz | *.rpm | *.hyp | *.pit | *.tar.md5 | \
        *a615_zap* | ap_*.tar* | bl_*.tar* | cp_*.tar* | csc_*.tar* | \
        *_firmwareinfo_*)
            printf 'BLOB REFUSE : %s\n' "$rel" >&2
            fail=1
            return
            ;;
    esac

    case "$lower" in
        *.ko | *.dtb | *.img | *.gz | *.xz | *.zst | *.apk | *.bin | \
        *.elf | *.o | *.a | *.so | *.exe | *.dll)
            if is_whitelisted "$rel"; then
                printf 'EXCEPTION : %s (DTB Android exige par sboot, T-J en attente)\n' "$rel" >&2
            else
                printf 'BINAIRE REFUSE (extension) : %s\n' "$rel" >&2
                fail=1
            fi
            return
            ;;
    esac

    [ -f "$rel" ] || return
    mime=$(file -b --mime-type "$rel" 2>/dev/null || true)
    case "$mime" in
        application/x-executable | application/x-sharedlib | \
        application/x-pie-executable | application/octet-stream | \
        application/x-archive | application/x-object | \
        application/gzip | application/x-gzip | application/x-xz | \
        application/zstd | application/x-7z-compressed)
            if is_whitelisted "$rel"; then
                printf 'EXCEPTION : %s (DTB Android exige par sboot, T-J en attente)\n' "$rel" >&2
            else
                printf 'BINAIRE REFUSE (%s) : %s\n' "$mime" "$rel" >&2
                fail=1
            fi
            ;;
    esac
}

if [ -n "$SCAN" ]; then
    while IFS= read -r -d '' f; do
        rel=${f#"$SCAN"/}
        check_file "$rel"
        checked=$((checked + 1))
    done < <(find "$SCAN" -path "$SCAN/.git" -prune -o -type f -print0)
else
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
        { echo "check-no-blobs: hors depot git (utilise --path DIR)" >&2; exit 2; }
    while IFS= read -r -d '' rel; do
        check_file "$rel"
        checked=$((checked + 1))
    done < <(git ls-files -z)
fi

if [ "$fail" -ne 0 ]; then
    echo "check-no-blobs: ECHEC - binaire(s) ou blob(s) versionne(s)" >&2
    exit 1
fi
echo "check-no-blobs: OK ($checked fichier(s) inspecte(s), aucun binaire versionne hors artifacts/android.dtb)"
