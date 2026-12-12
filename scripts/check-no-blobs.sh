#!/usr/bin/env bash
# check-no-blobs.sh - echoue si un fichier suivi ressemble a un firmware/blob
# Samsung ou Qualcomm.
#
# Usage :
#   ./scripts/check-no-blobs.sh [--path DIR]
#
# Par defaut, seuls les fichiers suivis par Git sont inspectes (pas les
# artefacts de build ignores). Avec --path, tous les fichiers du repertoire
# sont inspectes, sauf .git.
#
# Ne confond pas un DTB Android (artifacts/android.dtb) avec un firmware : le
# DTB est signale separement comme avertissement, sans faire echouer le
# controle (voir docs/AUDIT.md, constat C1).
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

check_name() {
    local rel=$1 lower
    lower=$(printf '%s' "$rel" | tr '[:upper:]' '[:lower:]')
    case "$lower" in
        *.mbn | *.mbz | *.mdt | *.b00 | *.b01 | *.b02 | *.b03 | *.b04 | \
        *.sbl1 | *.tz | *.rpm | *.hyp | *.pit | *.tar.md5 | \
        *a615_zap* | ap_*.tar* | bl_*.tar* | cp_*.tar* | csc_*.tar* | \
        *_firmwareinfo_*)
            printf 'BLOB REFUSE : %s\n' "$rel" >&2
            fail=1
            ;;
    esac
    case "$lower" in
        artifacts/android.dtb | android/dtb)
            printf 'AVERTISSEMENT : %s est un DTB Android derive (voir audit C1)\n' "$rel" >&2
            ;;
    esac
}

if [ -n "$SCAN" ]; then
    while IFS= read -r -d '' f; do
        rel=${f#"$SCAN"/}
        check_name "$rel"
        checked=$((checked + 1))
    done < <(find "$SCAN" -path "$SCAN/.git" -prune -o -type f -print0)
else
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
        { echo "check-no-blobs: hors depot git (utilise --path DIR)" >&2; exit 2; }
    while IFS= read -r -d '' rel; do
        check_name "$rel"
        checked=$((checked + 1))
    done < <(git ls-files -z)
fi

if [ "$fail" -ne 0 ]; then
    echo "check-no-blobs: ECHEC - blob(s) Samsung/Qualcomm detecte(s)" >&2
    exit 1
fi
echo "check-no-blobs: OK ($checked fichier(s) inspecte(s), aucun firmware versionne)"
