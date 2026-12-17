# Flash et rollback

Le build normal ne flashe jamais. Utiliser :

```sh
./install.sh --print-flash-command IMAGE
```

Le mode `--flash-local-boot` vérifie image privée, hash, recovery, PIT,
Heimdall, Download mode, BOOT, taille <= 67108864 et confirmation humaine.
Il n’exécute pas de flash en I2.

Cible unique :

```text
sudo heimdall flash --BOOT IMAGE
```

Jamais RECOVERY, DTBO, VBMETA, SUPER ou USERDATA. Fastboot n’est pas utilisé.

Rollback validé :

```text
boot-ipv6-HISTORICAL.img
04dfd20221f4d27cba545c1034720b672d5afd7c8069126bd200cb53ca63526e
PIT 0aec58fc7b6caf742ed952852e1d0c00bc2e751a18aa89a8eaafb6b42dc5e151
```

Aucun flash n’a été exécuté en I2.

## Image U-Boot candidate (`feature/disk-bootloader`)

Le candidat U-Boot utilise la même cible (`--BOOT`) mais a sa propre
procédure, car le premier contact doit se faire sans écran et avec une
sauce de logs USB :

- procédure détaillée : [`UBOOT-FIRST-FLASH.md`](UBOOT-FIRST-FLASH.md) ;
- image recommandée : variante `debug` ;
- validation obligatoire avant flash :
  `python3 scripts/check-uboot-image.py --image IMG --variant debug` ;
- logs après démarrage : `fastboot oem console` puis `scripts/uboot-diag.sh` ;
- rollback : la sauvegarde de `BOOT` réalisée avant le flash, sinon
  `dist/boot.img` (`04dfd202…`).

Ne pas flasher le candidat U-Boot sans sauvegarde de la partition `BOOT`.

## Sauvegarde de `BOOT` avant tout flash (obligatoire en pratique)

Heimdall **ne sait pas lire** une partition : il ne peut que flasher. La
sauvegarde se fait donc depuis un système qui tourne déjà sur le téléphone
(Android avec root, TWRP, ou le Linux installé sur la SD).

### Depuis Android root / LineageOS avec `su`

```sh
adb shell 'su -c "dd if=/dev/block/by-name/boot of=/sdcard/boot-backup.img bs=1M"'
adb pull /sdcard/boot-backup.img
sha256sum boot-backup.img
stat -c '%s' boot-backup.img    # doit valoir 67108864
```

### Depuis TWRP

```sh
adb shell 'dd if=/dev/block/bootdevice/by-name/boot of=/tmp/boot-backup.img bs=1M'
adb pull /tmp/boot-backup.img
```

### Depuis le Linux de la carte SD

```sh
sudo dd if=/dev/disk/by-partlabel/BOOT of=/root/boot-backup.img bs=1M status=progress
sha256sum /root/boot-backup.img
```

### Règles

- Copier la sauvegarde **hors du téléphone** (PC, disque externe) et noter son
  SHA-256 dans `docs/BASELINE-2026-12-17.md`.
- Vérifier que la taille est exactement 67 108 864 octets (64 Mio).
- Ne jamais flasher `BOOT` sans cette sauvegarde, sauf acte explicite
  (`SANS-SAUVEGARDE` demandé par `install.sh flash`).
- Le nom exact de la partition peut varier (`boot`, `BOOT`, `bootdevice`) :
  le vérifier avec `ls -l /dev/block/by-name/` (Android) ou
  `ls -l /dev/disk/by-partlabel/` (Linux).

### Rollback Android

```sh
sudo heimdall flash --BOOT boot-backup.img
```

Puis redémarrer : Android doit démarrer normalement. Si le téléphone retombe
en Download mode, vérifier le hash et la taille de la sauvegarde avant de
réessayer ; ne jamais enchaîner plusieurs flashes sans image connue bonne.

Aucun hash de sauvegarde n'est fourni à ce jour ; il sera ajouté à la
baseline dès que la manipulation aura été faite.
