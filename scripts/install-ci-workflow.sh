#!/usr/bin/env bash
# install-ci-workflow.sh - installe le workflow GitHub Actions depuis ci/.
#
# Le jeton de developpement n'avait pas la permission 'workflows' : le fichier
# est donc versionne dans ci/github-actions.yml, hors du chemin protege. Un
# mainteneur autorise lance ce script puis commit le fichier obtenu.
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/ci/github-actions.yml"
DST="$ROOT/.github/workflows/ci.yml"

[ -f "$SRC" ] || { echo "install-ci-workflow: source absente : $SRC" >&2; exit 1; }
mkdir -p "$(dirname "$DST")"
cp "$SRC" "$DST"
echo "workflow installe : $DST"
echo "commite ce fichier avec un jeton disposant de la permission 'workflows'."
