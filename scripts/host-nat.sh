#!/usr/bin/env bash
# host-nat.sh - share the PC's internet connection with the phone over USB.
#
# Run this on the PC (root) once the phone is booted and the USB network
# interface shows up (usually usb0, sometimes enp0s20u1):
#
#   sudo ./scripts/host-nat.sh usb0
#   ./scripts/host-nat.sh --dry-run usb0
#
# The phone gets 172.16.42.1, the PC 172.16.42.100-150 via DHCP.  With NAT the
# phone can reach the internet even if its Wi-Fi driver is not usable.
set -Eeuo pipefail

DRY_RUN=0
if [ "${1:-}" = "--dry-run" ]; then
    DRY_RUN=1
    shift
fi
case "${1:-}" in
    -h | --help)
        echo "usage: $0 [--dry-run] <usb-interface>"
        exit 0
        ;;
esac
IFACE=${1:?usage: host-nat.sh [--dry-run] <usb-interface>}

die() { echo "host-nat: $*" >&2; exit 1; }
run() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '[dry-run] %s\n' "$*"
    else
        "$@"
    fi
}

for tool in ip sysctl iptables; do
    command -v "$tool" >/dev/null 2>&1 || die "outil requis absent : $tool"
done
if [ "$DRY_RUN" != 1 ] && [ "$(id -u)" != 0 ]; then
    die "root requis pour modifier iptables (relance avec sudo)"
fi

UPLINK=$(ip route show default | awk '{print $5; exit}')
[ -n "$UPLINK" ] || die "aucune route par défaut sur l'hôte"
[ "$UPLINK" != "$IFACE" ] || die "l'interface $IFACE ne peut pas être son propre uplink"

echo ">> NAT: $IFACE -> $UPLINK"
run sysctl -q -w net.ipv4.ip_forward=1

if iptables -t nat -C POSTROUTING -s 172.16.42.0/24 -o "$UPLINK" -j MASQUERADE 2>/dev/null; then
    [ "$DRY_RUN" = 1 ] && echo "[dry-run] règle NAT déjà présente"
else
    run iptables -t nat -A POSTROUTING -s 172.16.42.0/24 -o "$UPLINK" -j MASQUERADE
fi
if iptables -C FORWARD -i "$IFACE" -o "$UPLINK" -j ACCEPT 2>/dev/null; then
    [ "$DRY_RUN" = 1 ] && echo "[dry-run] règle FORWARD déjà présente"
else
    run iptables -A FORWARD -i "$IFACE" -o "$UPLINK" -j ACCEPT
    run iptables -A FORWARD -i "$UPLINK" -o "$IFACE" -m state --state RELATED,ESTABLISHED -j ACCEPT
fi

echo ">> done. On the phone:"
echo "     ssh root@172.16.42.1"
echo "     ping 1.1.1.1"
