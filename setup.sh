#!/usr/bin/env bash
# setup.sh - assistant d'installation A71 (flux setup-alpine + specifics A71).
#
# Utilise les artefacts produits par build.sh (out/a71-build.json). Ne compile
# rien : lance ./build.sh all avant.
#
#   sudo ./setup.sh
#   ./setup.sh --plan
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
exec python3 "$ROOT/scripts/internal/setup-wizard.py" "$@"
