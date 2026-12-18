#!/usr/bin/env bash
# collect-sd-hardware.sh - collecte en LECTURE SEULE des informations carte SD
# depuis le Linux A71 qui fonctionne déjà.
#
# À exécuter SUR le téléphone, en root :
#   sh /root/collect-sd-hardware.sh [--output /tmp/sd-hardware.txt]
#
# Aucune écriture sur la carte, aucun module chargé/déchargé, aucun accès
# direct aux registres du contrôleur (le pilote Linux en est propriétaire).
# Le but est de documenter les valeurs réelles avant d'écrire un chargeur
# bare-metal : horloges, régulateurs, bus, card-detect, noms de nœuds.
set -Eeuo pipefail

OUT=""
if [ "${1:-}" = "--output" ]; then
    OUT=${2:?--output attend un fichier}
    mkdir -p "$(dirname "$OUT")"
    exec > >(tee "$OUT")
fi

say() { printf '\n===== %s =====\n' "$*"; }
run() {
    printf '\n$ %s\n' "$*"
    "$@" 2>&1 || printf '[commande en erreur : %s]\n' "$*"
}
read_file() {
    [ -f "$1" ] || return 0
    printf '%s: ' "$1"
    tr -d '\n' <"$1" 2>/dev/null || true
    printf '\n'
}

say "système"
run uname -a
read_file /etc/alpine-release
read_file /proc/cmdline
read_file /proc/device-tree/model

say "partitions et carte"
run lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT
run sh -c 'cat /proc/partitions'

say "hôtes MMC"
run sh -c 'ls -l /sys/class/mmc_host'
for host in /sys/class/mmc_host/mmc*; do
    [ -e "$host" ] || continue
    printf '\n--- %s ---\n' "$host"
    read_file "$host/device/type"
    for card in "$host"/mmc*:*/; do
        [ -d "$card" ] || continue
        printf '\n  carte %s\n' "$card"
        for f in type name cid csd scr date fwrev hwrev serial oemid manfid; do
            read_file "$card/$f"
        done
        read_file "$card/bus_width"
        read_file "$card/clock"
    done
done

say "IOS MMC (debugfs)"
mount -t debugfs none /sys/kernel/debug 2>/dev/null || true
for ios in /sys/kernel/debug/mmc*/ios; do
    [ -f "$ios" ] || continue
    printf '\n--- %s ---\n' "$ios"
    cat "$ios" 2>/dev/null || true
done

say "horloges SDCC"
if [ -r /sys/kernel/debug/clk/clk_summary ]; then
    grep -iE 'sdcc|sdhc|mmc' /sys/kernel/debug/clk/clk_summary || true
fi
for clk in /sys/kernel/debug/clk/*sdcc* /sys/kernel/debug/clk/*sdhc*; do
    [ -d "$clk" ] || continue
    printf '%s: ' "$clk"
    cat "$clk/clk_rate" 2>/dev/null || printf 'inconnu\n'
done

say "régulateurs"
for reg in /sys/class/regulator/regulator.*; do
    [ -d "$reg" ] || continue
    name=$(cat "$reg/name" 2>/dev/null || true)
    case "$name" in
        *l6c* | *l9c* | *sd* | *vmmc* | *vqmmc*)
            printf '%s\n' "$reg"
            read_file "$reg/name"
            read_file "$reg/state"
            read_file "$reg/microvolts"
            read_file "$reg/num_users"
            ;;
    esac
done

say "GPIO / card-detect"
if [ -r /sys/kernel/debug/gpio ]; then
    grep -iE 'gpio-69|sdc2|cd' /sys/kernel/debug/gpio || true
fi
run sh -c 'ls -l /sys/class/gpio 2>/dev/null || true'

say "dmesg MMC/SDHCI"
run sh -c "dmesg | grep -iE 'mmc|sdhci|sdcc|card' | tail -120"

say "device tree carte SD"
run sh -c "find /sys/firmware/devicetree/base -maxdepth 3 -iname '*sdhc*' -o -iname '*mmc*' 2>/dev/null | head -40"

say "fin"
echo "Collecte terminée. Aucun accès direct aux registres, aucune écriture carte."
