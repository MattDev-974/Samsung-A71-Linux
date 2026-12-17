# Flash et rollback

Le build normal ne flashe **jamais**. Le seul flash supporté est U-Boot sur
`BOOT` :

```bash
# 1. sauvegarder BOOT (obligatoire en pratique, voir plus bas)
# 2. flasher
sudo ./install.sh flash --boot-backup ~/boot-backup.img
```

`install.sh flash` :

- valide l'image avec `scripts/check-uboot-image.py` (contrat `sboot`) ;
- refuse toute image invalide avant d'appeler Heimdall ;
- exige une sauvegarde `BOOT` existante (`--boot-backup`), sinon demande de
  taper `SANS-SAUVEGARDE` en plus de `FLASH` ;
- n'écrit que `BOOT` : jamais `RECOVERY`, `DTBO`, `VBMETA`, `SUPER` ou
  `USERDATA`.

Cible unique :

```text
heimdall flash --BOOT IMAGE
```

Le binaire utilisé est `build/tools/heimdall/bin/heimdall` (compilé par
`./build.sh --only heimdall`), sinon le `heimdall` du système avec un
avertissement.

## Image U-Boot

- image : `out/uboot/sdboot/boot-uboot-sdboot.img` ;
- statut : `out/uboot/sdboot/STATUS.txt` (validée appareil le 2026-12-17) ;
- procédure détaillée : [`UBOOT-FIRST-FLASH.md`](UBOOT-FIRST-FLASH.md) ;
- logs après démarrage : `fastboot oem console` puis `scripts/uboot-diag.sh`.

Historique : le rollback Android de l'ancien chemin utilisait l'image
`boot-ipv6-HISTORICAL.img` (`04dfd202…`, PIT `0aec58fc…`), conservée via le
tag `v0.1-uniloader`. Ne pas s'en servir comme sauvegarde de ce dépôt.

Ne pas flasher `BOOT` sans sauvegarde.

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
