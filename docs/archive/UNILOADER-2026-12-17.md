# Archive : voie uniLoader (avant U-Boot)

**Date d'archivage :** 2026-12-17
**Tag Git :** `archive/uniloader-2026-12-17`
**Commit archivé :** `d599476` (`origin/main` avant le passage U-Boot)

Cette archive conserve la documentation et le point de départ de la voie
historique :

- `boot.img` Android v2 dont la section `kernel` est **uniLoader** ;
- noyau mainline 6.18 + DTB A71 + initramfs a71 embarqués dans uniLoader ;
- rootfs Alpine ext4 sur la carte SD (`/dev/mmcblk2p1` historiquement) ;
- réseau USB ECM/RNDIS, SSH, NTP, services `a71-usb` / `a71-net` /
  `a71-route` / `a71-clock`.

La voie **U-Boot** (branche `feature/disk-bootloader`, future `main`) remplace
uniLoader comme chargeur :

- `BOOT` contient U-Boot, pas uniLoader ;
- U-Boot charge le noyau / DTB / initramfs depuis la carte SD ;
- `scripts/build-kernel.sh` et `scripts/build-uboot.sh` reconstruisent les
  deux composants depuis les sources épinglées ;
- les documents historiques restent dans `docs/` ; le tag permet de
  retrouver l'état exact de l'ancienne voie.

Le `dist/boot.img` historique reste le secours connu
(`04dfd20221f4d27cba545c1034720b672d5afd7c8069126bd200cb53ca63526e`), à ne pas
supprimer.
