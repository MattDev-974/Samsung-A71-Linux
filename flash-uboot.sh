#!/usr/bin/env bash
# flash-uboot.sh - flashe U-Boot sdboot sur la partition BOOT du telephone.
#
# Script dedie : ne compile rien et ne configure aucune carte SD.
# L'implementation et les garde-fous restent dans scripts/internal/flash-uboot.sh.
#
#   sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
#   sudo ./flash-uboot.sh --image out/uboot/sdboot/boot-uboot-sdboot.img
#   ./flash-uboot.sh --help
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
export A71_INSTALL_PROG=flash-uboot.sh
exec "$ROOT/scripts/internal/flash-uboot.sh" "$@"
